import 'dart:async';
import 'dart:collection';
import 'dart:isolate';

/// Handles one request inside a worker isolate. Must be a top-level or
/// static function so it can be sent to the worker. It may block (such as
/// a synchronous FFI call); that blocks only its worker.
typedef PoolHandler = Object? Function(Object? request);

/// Runs in a worker isolate when the pool closes, to release per-isolate
/// resources such as native handles. Must be top-level or static.
typedef PoolCleanup = void Function();

/// A small pool of worker isolates that each run one blocking request at a
/// time, so blocking native calls never stall the calling isolate (the UI).
///
/// Workers start lazily, up to [size], and live until [close]. Requests and
/// results must be sendable between isolates of the same group (numbers,
/// strings, records and lists of those).
final class IsolatePool {
  /// Creates a pool of at most [size] workers running [handler].
  IsolatePool(
    this._handler, {
    required this.size,
    this._cleanup,
    this.debugName = 'adr_netscan worker',
  }) {
    RangeError.checkValueInInterval(size, 1, 256, 'size');
  }

  final PoolHandler _handler;
  final PoolCleanup? _cleanup;

  /// The largest number of worker isolates.
  final int size;

  /// Name given to worker isolates, for debugging.
  final String debugName;

  final List<_Worker> _workers = [];
  final Queue<_Job> _queue = Queue();
  bool _closed = false;
  int _starting = 0;

  /// How many workers have been started and not yet exited.
  int get workerCount => _workers.length;

  /// Runs [request] on a worker and returns the handler's result.
  ///
  /// Errors thrown by the handler come back as an [IsolatePoolException]
  /// holding the error text.
  Future<Object?> run(Object? request) {
    if (_closed) {
      return Future.error(StateError('IsolatePool is closed.'));
    }
    final job = _Job(request);
    _queue.add(job);
    _pump();
    return job.completer.future;
  }

  void _pump() {
    while (_queue.isNotEmpty) {
      final idle = _workers.where((w) => w.isIdle).firstOrNull;
      if (idle == null) {
        if (_workers.length + _starting < size && _starting < _queue.length) {
          unawaited(_spawn());
        }
        return;
      }
      idle.start(_queue.removeFirst());
    }
  }

  Future<void> _spawn() async {
    _starting++;
    final inbox = RawReceivePort();
    final worker = _Worker(inbox, onDone: _pump, onExit: _onWorkerExit);
    try {
      worker.isolate = await Isolate.spawn(
        _workerMain,
        (inbox.sendPort, _handler, _cleanup),
        onExit: inbox.sendPort,
        onError: inbox.sendPort,
        debugName: debugName,
      );
    } on Object catch (error) {
      _starting--;
      inbox.close();
      // Nothing can run; fail the queued jobs rather than hang.
      if (_workers.isEmpty) {
        while (_queue.isNotEmpty) {
          _queue.removeFirst().completer.completeError(
            IsolatePoolException('Could not start a worker: $error'),
          );
        }
      }
      return;
    }
    await worker.ready.future;
    _starting--;
    if (worker._exited) return;
    if (_closed) {
      worker.shutdown();
      return;
    }
    _workers.add(worker);
    _pump();
  }

  void _onWorkerExit(_Worker worker) {
    _workers.remove(worker);
    if (!_closed) _pump();
  }

  /// Stops every worker. Queued requests fail with a [StateError]; a
  /// request already running finishes in its worker, but its result is
  /// discarded.
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    while (_queue.isNotEmpty) {
      _queue.removeFirst().completer.completeError(
        StateError('IsolatePool is closed.'),
      );
    }
    for (final worker in List.of(_workers)) {
      worker.shutdown();
    }
    _workers.clear();
  }
}

/// A handler in a worker isolate threw.
final class IsolatePoolException implements Exception {
  /// Creates the exception.
  IsolatePoolException(this.message);

  /// The error text from the worker.
  final String message;

  @override
  String toString() => 'IsolatePoolException: $message';
}

final class _Job {
  _Job(this.request);
  final Object? request;
  final Completer<Object?> completer = Completer();
}

final class _Worker {
  _Worker(this.inbox, {required this.onDone, required this.onExit}) {
    inbox.handler = _onMessage;
  }

  final RawReceivePort inbox;
  final void Function() onDone;
  final void Function(_Worker) onExit;
  final Completer<void> ready = Completer();
  Isolate? isolate;
  SendPort? _send;
  _Job? _current;
  bool _exited = false;

  bool get isIdle => _send != null && _current == null && !_exited;

  void start(_Job job) {
    _current = job;
    _send!.send(job.request);
  }

  void _onMessage(Object? message) {
    switch (message) {
      case SendPort port:
        _send = port;
        if (!ready.isCompleted) ready.complete();
      case (bool ok, Object? value):
        final job = _current;
        _current = null;
        if (job != null && !job.completer.isCompleted) {
          if (ok) {
            job.completer.complete(value);
          } else {
            job.completer.completeError(IsolatePoolException('$value'));
          }
        }
        onDone();
      case [Object? error, Object? _]:
        // An uncaught error in the worker; onExit follows.
        _fail('Worker failed: $error');
      case null:
        // onExit.
        _exited = true;
        _fail('Worker stopped.');
        if (!ready.isCompleted) ready.complete();
        inbox.close();
        onExit(this);
    }
  }

  void _fail(String text) {
    final job = _current;
    _current = null;
    if (job != null && !job.completer.isCompleted) {
      job.completer.completeError(IsolatePoolException(text));
    }
  }

  void shutdown() {
    if (_exited) return;
    final send = _send;
    if (send != null) {
      send.send(const _Shutdown());
    } else {
      isolate?.kill(priority: Isolate.immediate);
    }
  }
}

final class _Shutdown {
  const _Shutdown();
}

void _workerMain((SendPort, PoolHandler, PoolCleanup?) args) {
  final (reply, handler, cleanup) = args;
  final port = RawReceivePort();
  port.handler = (Object? message) {
    if (message is _Shutdown) {
      try {
        cleanup?.call();
      } finally {
        port.close();
      }
      return;
    }
    try {
      reply.send((true, handler(message)));
    } on Object catch (error) {
      reply.send((false, error.toString()));
    }
  };
  reply.send(port.sendPort);
}
