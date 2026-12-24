import 'dart:async';
import 'dart:convert';

import 'package:adr_core/adr_core.dart';
import 'package:adr_netscan/adr_netscan.dart';
import 'package:adr_sources/adr_sources.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../../../state/setup_state.dart';
import '../../../widgets/announcer.dart';
import '../../../widgets/heading.dart';
import '../../../widgets/status_chip.dart';
import '../../../widgets/time_text.dart';
import '../wizard_common.dart';
import 'csv_mapping.dart';

/// Asks the commander for a schedule file and returns its path, or null
/// when they cancel.
typedef ScheduleFilePicker = Future<String?> Function();

/// The form for one data source, built from the adapter's documented
/// options.
///
/// Secret fields are obscured. Their text goes straight to
/// [SetupState.saveSource] or [SetupState.testSource], which hand it to
/// secure storage or hold it in memory for the test; the configuration
/// never holds it. The fields are cleared after saving.
class SourceForm extends StatefulWidget {
  /// Creates the form for a new source of [kind], or for [existing].
  const SourceForm({
    super.key,
    required this.kind,
    required this.id,
    this.existing,
    required this.onSaved,
    required this.onCancel,
    this.pickFile,
    this.readFile,
  });

  /// The kind of source.
  final SourceKind kind;

  /// The source ID: the existing one, or a new unique one.
  final String id;

  /// The source being edited, or null for a new one.
  final SourceConfig? existing;

  /// Called with the saved source.
  final ValueChanged<SourceConfig> onSaved;

  /// Called when the commander cancels.
  final VoidCallback onCancel;

  /// Chooses a schedule file; null hides the "Choose file" button.
  final ScheduleFilePicker? pickFile;

  /// Reads a schedule file for the preview (tests replace it).
  final FileBytesReader? readFile;

  @override
  State<SourceForm> createState() => SourceFormState();
}

/// The state of [SourceForm].
class SourceFormState extends State<SourceForm> {
  final Map<String, TextEditingController> _text = {};
  final Map<String, FocusNode> _focus = {};
  final Map<String, String?> _errors = {};
  bool _enabled = true;
  bool _includeControllers = true;
  bool _lookupModels = true;
  bool _clientNamesAreHostnames = false;
  bool _loadRoomDetails = false;
  bool _reportOnline = false;
  bool _includeSwitches = false;
  bool _useCategories = true;
  NetdiscoAuthMode _authMode = NetdiscoAuthMode.apiKey;
  String _signInPath = AstraApi.defaultSignInPath;
  String? _baselineId;
  String _format = '';
  bool? _hasSavedSecret;
  bool _testing = false;
  bool _saving = false;
  bool _gveRejected = false;
  SourceHealth? _lastTest;
  // What the last test in this form used: the source as built, whether a
  // secret was typed for it, and [_secretEdits] at the time. Saving keeps
  // that test's result only when none of it changed since. The secret
  // itself is never kept outside its text field.
  SourceConfig? _testedConfig;
  bool _testedTypedSecret = false;
  int _testedSecretEdits = -1;
  // Counts edits to the secret fields.
  int _secretEdits = 0;
  String? _saveError;
  int _tlsChecks = 0;
  bool _dirty = false;
  // The text of each field when the form opened. A field counts as changed
  // only when its text differs, so moving focus through the form (which
  // changes the selection, not the text) does not block leaving the step.
  final Map<String, String> _initialText = {};
  CsvMappingController? _csv;

  SourceKind get _kind => widget.kind;

  bool get _usesAddress =>
      _kind == SourceKind.gve ||
      _kind == SourceKind.avsm ||
      _kind == SourceKind.netdisco ||
      _kind == SourceKind.astra;

  bool get _usesSecret => _usesAddress;

  /// Whether anything was typed or changed since the form opened.
  bool get dirty =>
      _dirty ||
      _text.entries.any((e) => e.value.text != (_initialText[e.key] ?? ''));

  /// Whether a GVE sign-in was rejected and the user name, password and
  /// address are unchanged since, so the source must not be tested again.
  bool get signInRejected => _gveRejected;

  TextEditingController _c(String key) =>
      _text.putIfAbsent(key, TextEditingController.new);

  FocusNode _f(String key) => _focus.putIfAbsent(key, FocusNode.new);

  // A new file or column choice replaces the last save's mapping message;
  // the panel lists the current problems itself.
  void _mappingChanged() {
    _dirty = true;
    if (_errors['mapping'] != null && mounted) {
      setState(() => _errors.remove('mapping'));
    }
  }

  @override
  void initState() {
    super.initState();
    final s = widget.existing;
    final o = s?.options ?? const <String, Object?>{};
    _c('label').text = s?.label ?? _defaultLabel();
    _enabled = s?.enabled ?? true;
    _c('address').text = s?.baseUrl?.toString() ?? '';
    final ca = o[TlsTrust.caPemOption];
    _c('ca').text = ca is String ? ca : '';
    _c('pins').text = optionList(o[TlsTrust.pinnedSha256Option]).join('\n');
    switch (_kind) {
      case SourceKind.gve:
        final user = o[GveOptions.usernameOption];
        _c('username').text = user is String ? user : '';
        _c('deviceTypes').text = optionList(o[GveOptions.deviceTypesOption])
            .join(', ');
        _c('ignoreRooms').text = optionList(o[GveOptions.ignoreRoomsOption])
            .join('\n');
        _includeControllers = o[GveOptions.includeControllersOption] != false;
        _lookupModels = o[GveOptions.lookupModelsOption] != false;
      case SourceKind.avsm:
        _clientNamesAreHostnames =
            o[AvsmSource.clientNamesAreHostnamesOption] == true;
        _loadRoomDetails = o[AvsmSource.loadRoomDetailsOption] == true;
        final stale = o[AvsmSource.staleAfterSecondsOption];
        _c('stale').text = stale is num ? '${stale.round()}' : '';
      case SourceKind.netdisco:
        _authMode = o[NetdiscoOptions.authModeOption] == 'login'
            ? NetdiscoAuthMode.login
            : NetdiscoAuthMode.apiKey;
        _c('subnets').text = optionList(o[NetdiscoOptions.subnetsOption])
            .join('\n');
        _c('vlans').text = optionList(o[NetdiscoOptions.vlansOption])
            .join(', ');
        final tenant = o[NetdiscoOptions.tenantOption];
        _c('tenant').text = tenant is String ? tenant : '';
        _reportOnline = o[NetdiscoOptions.reportOnlineOption] == true;
        _includeSwitches = o[NetdiscoOptions.includeSwitchesOption] == true;
      case SourceKind.astra:
        final user = o['username'];
        _c('username').text = user is String ? user : '';
        final path = o['signInPath'];
        if (path == AstraApi.legacySignInPath) _signInPath = path as String;
        _c('activity').text = optionList(o['activityTypeCodes']).isEmpty
            ? AstraApi.defaultActivityTypeCodes.join(', ')
            : optionList(o['activityTypeCodes']).join(', ');
        _c('eventStates').text = optionList(o['eventStates']).join(', ');
      case SourceKind.ping:
        final baseline = o[PingSourceSettings.baselineIdOption];
        _baselineId = baseline is String ? baseline : null;
        String text(String key) => switch (o[key]) {
          final num n => '$n',
          final String t => t,
          _ => '',
        };
        _c('gateway').text = text(PingSourceSettings.gatewayIpOption);
        _c('missThreshold').text = text(PingSourceSettings.missThresholdOption);
        _c('concurrency').text = text(PingSourceSettings.concurrencyOption);
        _c('pps').text = text(PingSourceSettings.packetsPerSecondOption);
        _c('timeoutMs').text = text(PingSourceSettings.timeoutMsOption);
      case SourceKind.scheduleFile:
        final path = o[ScheduleFileOptions.path];
        _c('path').text = path is String ? path : '';
        final format = o[ScheduleFileOptions.format];
        _format = format is String && (format == 'csv' || format == 'ics')
            ? format
            : '';
        _useCategories = o[ScheduleFileOptions.useCategories] != false;
        ColumnMapping? mapping;
        final stored = o[ScheduleFileOptions.csvMapping];
        try {
          if (stored != null) {
            mapping = ColumnMapping.fromJson(
              stored is String ? jsonDecode(stored) : stored,
            );
          }
        } on FormatException {
          mapping = null;
        }
        final preset = o[ScheduleFileOptions.csvPreset];
        _csv = CsvMappingController(
          mapping: mapping,
          presetId: preset is String ? preset : null,
          readBytes: widget.readFile,
        )..addListener(_mappingChanged);
      default:
        break;
    }
    _dirty = false;
    _initialText.addAll({for (final e in _text.entries) e.key: e.value.text});
    // A rejected GVE sign-in stays rejected until the sign-in details
    // change, even across closing and reopening the form.
    _gveRejected =
        _kind == SourceKind.gve &&
        context.read<SetupState>().testResults[widget.id]?.status ==
            SourceStatus.authFailed;
    if (s != null && s.secretRef != null) {
      unawaited(
        context.read<SetupState>().hasSecret(s.id).then((saved) {
          if (mounted) setState(() => _hasSavedSecret = saved);
        }),
      );
    }
  }

  String _defaultLabel() {
    final taken = {
      for (final s in context.read<SetupState>().config.sources) s.label,
    };
    var label = _kind.label;
    for (var n = 2; taken.contains(label); n++) {
      label = '${_kind.label} $n';
    }
    return label;
  }

  @override
  void dispose() {
    for (final c in _text.values) {
      c.dispose();
    }
    for (final f in _focus.values) {
      f.dispose();
    }
    _csv?.dispose();
    super.dispose();
  }

  // ------------------------------------------------------------ building

  String get _secretNoun => switch (_kind) {
    SourceKind.avsm => 'API token',
    SourceKind.netdisco when _authMode == NetdiscoAuthMode.apiKey => 'API key',
    _ => 'password',
  };

  /// The source as typed, without its secret, or null with [_errors] set.
  SourceConfig? _build() {
    final errors = <String, String?>{};
    final label = _c('label').text.trim();
    if (label.isEmpty) errors['label'] = 'Enter a name for this source.';

    Uri? baseUrl;
    if (_usesAddress) {
      final problem = checkServerAddress(_c('address').text);
      if (problem != null) {
        errors['address'] = problem;
      } else {
        baseUrl = Uri.parse(_c('address').text.trim());
      }
    }

    final options = <String, Object?>{...?widget.existing?.options};
    void put(String key, Object? value) {
      if (value == null ||
          (value is String && value.isEmpty) ||
          (value is List && value.isEmpty)) {
        options.remove(key);
      } else {
        options[key] = value;
      }
    }

    if (_usesAddress) {
      final ca = _c('ca').text.trim();
      if (ca.isNotEmpty && !ca.contains('-----BEGIN CERTIFICATE-----')) {
        errors['ca'] =
            'Paste the certificate as PEM text that begins with '
            '-----BEGIN CERTIFICATE-----.';
      }
      put(TlsTrust.caPemOption, ca);
      final pins = <String>[];
      final lines = splitLines(_c('pins').text);
      for (var i = 0; i < lines.length; i++) {
        final pin = TlsTrust.normalizeFingerprint(lines[i]);
        if (pin == null) {
          errors['pins'] ??=
              'Line ${i + 1} is not a SHA-256 fingerprint. Use 64 '
              'hexadecimal digits; colons and spaces are allowed.';
        } else {
          pins.add(pin);
        }
      }
      put(TlsTrust.pinnedSha256Option, pins);
    }

    switch (_kind) {
      case SourceKind.gve:
        final user = _c('username').text.trim();
        if (user.isEmpty) errors['username'] = 'Enter the GVE user name.';
        put(GveOptions.usernameOption, user);
        put(GveOptions.deviceTypesOption, splitList(_c('deviceTypes').text));
        put(GveOptions.ignoreRoomsOption, splitList(_c('ignoreRooms').text));
        options[GveOptions.includeControllersOption] = _includeControllers;
        options[GveOptions.lookupModelsOption] = _lookupModels;
      case SourceKind.avsm:
        options[AvsmSource.clientNamesAreHostnamesOption] =
            _clientNamesAreHostnames;
        options[AvsmSource.loadRoomDetailsOption] = _loadRoomDetails;
        final stale = _c('stale').text.trim();
        final seconds = int.tryParse(stale);
        if (stale.isNotEmpty && (seconds == null || seconds < 10)) {
          errors['stale'] = 'Enter a whole number of seconds, 10 or more.';
        }
        put(AvsmSource.staleAfterSecondsOption, seconds);
      case SourceKind.netdisco:
        options[NetdiscoOptions.authModeOption] = _authMode.name;
        final subnets = <String>[];
        for (final line in splitList(_c('subnets').text)) {
          final cidr = Ipv4Cidr.tryParse(line);
          if (cidr == null) {
            errors['subnets'] ??=
                '"$line" is not an IPv4 subnet such as 10.40.11.0/24.';
          } else if (cidr.prefixLength < NetdiscoOptions.minPrefixLength) {
            errors['subnets'] ??=
                '$line is larger than a /${NetdiscoOptions.minPrefixLength}. '
                'Use smaller subnets.';
          } else {
            subnets.add(cidr.toString());
          }
        }
        put(NetdiscoOptions.subnetsOption, subnets);
        final vlans = <int>[];
        for (final v in splitList(_c('vlans').text)) {
          final n = int.tryParse(v);
          if (n == null || n < 1 || n > 4094) {
            errors['vlans'] ??= '"$v" is not a VLAN number from 1 to 4094.';
          } else {
            vlans.add(n);
          }
        }
        put(NetdiscoOptions.vlansOption, vlans);
        final tenant = _c('tenant').text.trim();
        if (tenant.isNotEmpty &&
            !RegExp(r'^[A-Za-z0-9_\-]+$').hasMatch(tenant)) {
          errors['tenant'] =
              'Use only letters, digits, hyphens and underscores.';
        }
        put(NetdiscoOptions.tenantOption, tenant);
        options[NetdiscoOptions.reportOnlineOption] = _reportOnline;
        options[NetdiscoOptions.includeSwitchesOption] = _includeSwitches;
      case SourceKind.astra:
        final user = _c('username').text.trim();
        if (user.isEmpty) errors['username'] = 'Enter the Astra user name.';
        put('username', user);
        put(
          'signInPath',
          _signInPath == AstraApi.defaultSignInPath ? null : _signInPath,
        );
        final codes = <int>[];
        for (final v in splitList(_c('activity').text)) {
          final n = int.tryParse(v);
          if (n == null || n < 0) {
            errors['activity'] ??= '"$v" is not an activity type number.';
          } else {
            codes.add(n);
          }
        }
        put('activityTypeCodes', codes);
        put('eventStates', splitList(_c('eventStates').text));
      case SourceKind.ping:
        put(PingSourceSettings.baselineIdOption, _baselineId);
        final gateway = _c('gateway').text.trim();
        if (gateway.isNotEmpty && Ipv4.normalize(gateway) == null) {
          errors['gateway'] = 'Enter an IPv4 address such as 10.40.0.1.';
        }
        put(PingSourceSettings.gatewayIpOption, Ipv4.normalize(gateway));
        void number(String field, String key, num min, num max) {
          final t = _c(field).text.trim();
          if (t.isEmpty) {
            options.remove(key);
            return;
          }
          final n = num.tryParse(t);
          if (n == null || n < min || n > max) {
            errors[field] = 'Enter a number from $min to $max.';
          } else {
            options[key] = n;
          }
        }

        number('missThreshold', PingSourceSettings.missThresholdOption, 1, 20);
        number('concurrency', PingSourceSettings.concurrencyOption, 1, 256);
        number('pps', PingSourceSettings.packetsPerSecondOption, 0, 1000);
        number('timeoutMs', PingSourceSettings.timeoutMsOption, 50, 10000);
      case SourceKind.scheduleFile:
        final path = _c('path').text.trim();
        if (path.isEmpty) errors['path'] = 'Enter or choose the file.';
        put(ScheduleFileOptions.path, path);
        put(ScheduleFileOptions.format, _format);
        final isIcs = _effectiveFormat == ScheduleFileFormat.ics;
        if (isIcs) {
          options[ScheduleFileOptions.useCategories] = _useCategories;
        } else {
          final csv = _csv!;
          final mapping = csv.mapping;
          if (mapping != null && mapping.problems.isEmpty) {
            options[ScheduleFileOptions.csvMapping] = mapping.toJson();
          } else if (mapping == null && csv.presetId != null) {
            options.remove(ScheduleFileOptions.csvMapping);
          } else if (path.isNotEmpty) {
            errors['mapping'] = csv.problems.isEmpty
                ? "Read the file's columns and choose the start and end "
                      'columns.'
                : csv.problems.first;
          }
          put(ScheduleFileOptions.csvPreset, csv.presetId);
        }
      default:
        break;
    }

    setState(() {
      _errors
        ..clear()
        ..addAll(errors);
      if (errors.containsKey('ca') || errors.containsKey('pins')) {
        _tlsChecks++;
      }
    });
    if (errors.isNotEmpty) {
      _focusFirstError(errors.keys);
      return null;
    }
    return SourceConfig(
      id: widget.id,
      kind: _kind,
      label: label,
      enabled: _enabled,
      baseUrl: baseUrl,
      options: options,
      secretRef: widget.existing?.secretRef,
    );
  }

  ScheduleFileFormat get _effectiveFormat => switch (_format) {
    'csv' => ScheduleFileFormat.csv,
    'ics' => ScheduleFileFormat.ics,
    _ => scheduleFileFormatFor(_c('path').text.trim()),
  };

  void _focusFirstError(Iterable<String> keys) {
    const order = [
      'label',
      'address',
      'username',
      'secretUser',
      'secret',
      'deviceTypes',
      'stale',
      'subnets',
      'vlans',
      'tenant',
      'activity',
      'gateway',
      'missThreshold',
      'concurrency',
      'pps',
      'timeoutMs',
      'path',
      'ca',
      'pins',
    ];
    for (final key in order) {
      if (keys.contains(key)) {
        // After the next frame, so a field in the certificate settings,
        // expanded to show its error, is there to take focus.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _f(key).requestFocus();
        });
        return;
      }
    }
  }

  /// Whether the saved secret would be sent with [config].
  bool _savedApplies(SourceConfig? config) =>
      _hasSavedSecret == true &&
      config != null &&
      context.read<SetupState>().savedSecretApplies(config);

  SourceConfig? _addressOnly() {
    final existing = widget.existing;
    if (existing == null) return null;
    final uri = Uri.tryParse(_c('address').text.trim());
    if (uri == null) return null;
    return existing.copyWith(baseUrl: uri);
  }

  /// The typed secret, or null when none was typed. Sets an error when one
  /// is needed.
  ({bool ok, String? secret}) _secret(SourceConfig config) {
    if (!_usesSecret) return (ok: true, secret: null);
    final keep = _savedApplies(config);
    if (_kind == SourceKind.netdisco && _authMode == NetdiscoAuthMode.login) {
      final user = _c('secretUser').text.trim();
      final pass = _c('secret').text;
      if (user.isEmpty && pass.isEmpty && keep) return (ok: true, secret: null);
      final errors = <String, String?>{
        if (user.isEmpty) 'secretUser': 'Enter the NetDisco user name.',
        if (user.contains(':'))
          'secretUser': 'A NetDisco user name cannot contain ":".',
        if (pass.isEmpty) 'secret': 'Enter the password.',
      };
      if (errors.isNotEmpty) {
        setState(() => _errors.addAll(errors));
        _focusFirstError(errors.keys);
        return (ok: false, secret: null);
      }
      return (
        ok: true,
        secret: jsonEncode({'username': user, 'password': pass}),
      );
    }
    final typed = _c('secret').text;
    // Passwords are kept exactly as typed; tokens and keys never hold
    // spaces, so stray spaces from copying are dropped.
    final isPassword = _secretNoun == 'password';
    if (typed.trim().isNotEmpty) {
      return (ok: true, secret: isPassword ? typed : typed.trim());
    }
    if (keep) return (ok: true, secret: null);
    setState(() => _errors['secret'] = 'Enter the $_secretNoun.');
    _f('secret').requestFocus();
    return (ok: false, secret: null);
  }

  void _clearSecrets() {
    for (final key in ['secret', 'secretUser']) {
      _text[key]?.clear();
    }
    _secretEdits++;
  }

  /// Whether [secret] for [config] is exactly what this form last tested.
  bool _sameAsTested(SourceConfig config, String? secret) {
    final tested = _testedConfig;
    return tested != null &&
        secret != null &&
        _testedTypedSecret &&
        _testedSecretEdits == _secretEdits &&
        !SetupState.signInChanged(tested, config);
  }

  // ------------------------------------------------------------- actions

  Future<void> _test() async {
    final config = _build();
    if (config == null) return;
    final secret = _secret(config);
    if (!secret.ok) return;
    setState(() {
      _testing = true;
      _lastTest = null;
    });
    _testedConfig = config;
    _testedTypedSecret = secret.secret != null;
    _testedSecretEdits = _secretEdits;
    final setup = context.read<SetupState>();
    SourceHealth health;
    try {
      health = await setup.testSource(config, secret: secret.secret);
    } on Object {
      // No result was recorded, so the last one in [SetupState] belongs to
      // an earlier try. Saving must not keep it as this secret's result.
      _testedConfig = null;
      health = SourceHealth(
        sourceId: config.id,
        status: SourceStatus.misconfigured,
        message: 'The test did not complete.',
      );
    }
    if (!mounted) return;
    setState(() {
      _testing = false;
      _lastTest = health;
      // A rejected GVE sign-in is never retried until the sign-in details
      // change, so repeated tests cannot lock the account.
      _gveRejected =
          _kind == SourceKind.gve && health.status == SourceStatus.authFailed;
    });
    final spec = testResultSpec(health.status);
    Announcer.announceNow(
      context,
      '${config.label}: ${spec.label}. ${testResultSentence(health)}',
    );
  }

  Future<void> _save() async {
    final config = _build();
    if (config == null) return;
    final secret = _secret(config);
    if (!secret.ok) return;
    setState(() {
      _saving = true;
      _saveError = null;
    });
    final setup = context.read<SetupState>();
    try {
      await setup.saveSource(
        config,
        secret: secret.secret,
        secretTested: _sameAsTested(config, secret.secret),
      );
    } on Object {
      // The error itself is not shown: it could quote what was typed.
      if (!mounted) return;
      const message =
          'The source could not be saved. Nothing was changed. Try again.';
      setState(() {
        _saving = false;
        _saveError = message;
      });
      Announcer.announceNow(context, message);
      return;
    }
    if (!mounted) return;
    _clearSecrets();
    setState(() => _saving = false);
    _dirty = false;
    _initialText
      ..clear()
      ..addAll({for (final e in _text.entries) e.key: e.value.text});
    widget.onSaved(config);
  }

  Future<void> _chooseFile() async {
    final path = await widget.pickFile?.call();
    if (path == null || !mounted) return;
    setState(() => _c('path').text = path);
    if (_effectiveFormat == ScheduleFileFormat.csv) await _readColumns(path);
  }

  Future<void> _readColumns(String path) async {
    final csv = _csv;
    if (csv == null) return;
    await csv.load(path);
    if (!mounted) return;
    // The panel shows the result; say it too (WCAG 4.1.3).
    Announcer.announceNow(
      context,
      csv.readError ??
          'Read the file: ${plural(csv.headers.length, 'column')}.',
    );
  }

  // ---------------------------------------------------------------- view

  void _signInChanged() {
    if (_gveRejected) setState(() => _gveRejected = false);
  }

  Widget _field(
    String key,
    String label, {
    String? helper,
    String? hint,
    bool obscure = false,
    int maxLines = 1,
    int? minLines,
    TextInputType? keyboard,
    ValueChanged<String>? onChanged,
  }) {
    return TextField(
      controller: _c(key),
      focusNode: _f(key),
      obscureText: obscure,
      autocorrect: !obscure,
      enableSuggestions: !obscure,
      maxLines: obscure ? 1 : maxLines,
      minLines: obscure ? null : minLines,
      keyboardType: keyboard ?? (maxLines > 1 ? TextInputType.multiline : null),
      decoration: InputDecoration(
        labelText: label,
        helperText: helper,
        hintText: hint,
        errorText: _errors[key],
      ),
      onChanged: (v) {
        if (_errors[key] != null) setState(() => _errors.remove(key));
        if (key == 'secret' || key == 'secretUser') _secretEdits++;
        onChanged?.call(v);
      },
    );
  }

  String? _secretHelper() {
    if (widget.existing == null || _hasSavedSecret != true) return null;
    final applies = _savedApplies(_addressOnly());
    return applies
        ? 'Saved. Leave blank to keep the saved $_secretNoun.'
        : 'The address changed, so enter the $_secretNoun again.';
  }

  @override
  Widget build(BuildContext context) {
    final kind = _kind;
    final test = _lastTest;
    final busy = _testing || _saving;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Heading(
              widget.existing == null
                  ? 'Add ${kind.label}'
                  : 'Edit ${widget.existing!.label}',
              level: 3,
            ),
            StatusChip.spec(testingStatusSpec(kind)),
          ],
        ),
        smallGap,
        Text(kindDescription(kind)),
        gap,
        _field('label', 'Name shown in the app (required)'),
        smallGap,
        SwitchListTile(
          value: _enabled,
          onChanged: (v) => setState(() {
            _enabled = v;
            _dirty = true;
          }),
          title: const Text('Read this source'),
          subtitle: Text(_enabled ? 'On' : 'Off: the source is not read.'),
        ),
        if (_usesAddress) ...[
          smallGap,
          _field(
            'address',
            'Server address (required)',
            hint: switch (kind) {
              SourceKind.astra => 'https://schedule.tallowmere.example/Astra/',
              _ => 'https://server.tallowmere.example',
            },
            helper: 'Use https://.',
            keyboard: TextInputType.url,
            // Rebuilds the password helper too: a new address needs the
            // secret entered again.
            onChanged: (_) => setState(() => _gveRejected = false),
          ),
        ],
        ..._kindFields(context),
        if (_usesAddress) ...[gap, _tlsFields()],
        gap,
        if (kind == SourceKind.gve)
          const WizardNote(
            icon: Icons.lock_clock_outlined,
            text:
                'The test signs in once and never retries on its own, so a '
                'wrong password cannot lock the account.',
          ),
        if (_gveRejected) ...[
          smallGap,
          WizardNote(
            icon: Icons.lock_outline,
            tone: Tone.alert,
            text:
                'GVE rejected the sign-in. Change the user name or password '
                'before testing again.',
          ),
        ],
        smallGap,
        ButtonRow(
          children: [
            OutlinedButton.icon(
              onPressed: busy || _gveRejected ? null : _test,
              icon: const Icon(Icons.network_check),
              label: Text(_testing ? 'Testing connection' : 'Test connection'),
            ),
            FilledButton.icon(
              onPressed: busy ? null : _save,
              icon: const Icon(Icons.save_outlined),
              label: const Text('Save source'),
            ),
            TextButton(
              onPressed: busy ? null : widget.onCancel,
              child: const Text('Cancel'),
            ),
          ],
        ),
        if (_saveError case final error?) ...[
          smallGap,
          Text(
            error,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ],
        if (test != null) ...[
          smallGap,
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const Text('Test result:'),
              StatusChip.spec(testResultSpec(test.status)),
            ],
          ),
          smallGap,
          Text(testResultSentence(test)),
        ],
      ],
    );
  }

  Widget _tlsFields() {
    final hasError = _errors['ca'] != null || _errors['pins'] != null;
    return ExpansionTile(
      // A new key each time a check finds an error here opens the
      // section, so the error is never hidden in a collapsed section.
      key: ValueKey('tls-$_tlsChecks'),
      tilePadding: EdgeInsets.zero,
      title: const Text('Certificate settings (optional)'),
      subtitle: const Text(
        'For a server with a campus certificate authority or a '
        'self-signed certificate. Certificates are always checked.',
      ),
      initiallyExpanded:
          hasError || _c('ca').text.isNotEmpty || _c('pins').text.isNotEmpty,
      childrenPadding: const EdgeInsets.only(bottom: 8),
      children: [
        _field(
          'ca',
          'Campus certificate authority (PEM)',
          helper: 'Paste the PEM text. It is public, not a secret.',
          maxLines: 8,
          minLines: 3,
        ),
        smallGap,
        _field(
          'pins',
          'Pinned certificate fingerprints (SHA-256), one per line',
          helper:
              'Accepted only when normal checks fail, such as for a '
              'self-signed certificate.',
          maxLines: 4,
          minLines: 2,
        ),
      ],
    );
  }

  List<Widget> _kindFields(BuildContext context) {
    final helper = _secretHelper();
    switch (_kind) {
      case SourceKind.gve:
        return [
          smallGap,
          _field(
            'username',
            'GVE user name (required)',
            helper: 'Use a read-only service account.',
            onChanged: (_) => _signInChanged(),
          ),
          smallGap,
          _field(
            'secret',
            'GVE password',
            obscure: true,
            helper:
                helper ?? 'Saved in Windows secure storage for your account.',
            onChanged: (_) => _signInChanged(),
          ),
          smallGap,
          _field(
            'deviceTypes',
            'Device types to include',
            helper:
                'GVE device types separated by commas, such as '
                'Video_Projector. Leave blank to include every type.',
          ),
          smallGap,
          _field(
            'ignoreRooms',
            'Rooms to leave out',
            helper: 'GVE room names, one per line or separated by commas.',
            maxLines: 4,
            minLines: 2,
          ),
          SwitchListTile(
            value: _includeControllers,
            onChanged: (v) => setState(() {
              _includeControllers = v;
              _dirty = true;
            }),
            title: const Text('Report controllers as devices'),
          ),
          SwitchListTile(
            value: _lookupModels,
            onChanged: (v) => setState(() {
              _lookupModels = v;
              _dirty = true;
            }),
            title: const Text('Look up device models'),
            subtitle: const Text(
              'Turn off if the server does not offer model lookups.',
            ),
          ),
        ];
      case SourceKind.avsm:
        return [
          smallGap,
          _field(
            'secret',
            'API token',
            obscure: true,
            helper:
                helper ?? 'Saved in Windows secure storage for your account.',
          ),
          SwitchListTile(
            value: _clientNamesAreHostnames,
            onChanged: (v) => setState(() {
              _clientNamesAreHostnames = v;
              _dirty = true;
            }),
            title: const Text('Client names are control processor hostnames'),
          ),
          SwitchListTile(
            value: _loadRoomDetails,
            onChanged: (v) => setState(() {
              _loadRoomDetails = v;
              _dirty = true;
            }),
            title: const Text('Read every room\'s device detail on each poll'),
            subtitle: const Text(
              'One request per room, spaced out. For small installations.',
            ),
          ),
          smallGap,
          _field(
            'stale',
            'Seconds without fresh status before readings count as unknown',
            helper: 'Leave blank for 180 seconds.',
            keyboard: TextInputType.number,
          ),
        ];
      case SourceKind.netdisco:
        return [
          smallGap,
          Text('Sign-in', style: Theme.of(context).textTheme.titleSmall),
          RadioGroup<NetdiscoAuthMode>(
            groupValue: _authMode,
            onChanged: (m) => setState(() {
              _authMode = m ?? _authMode;
              _errors
                ..remove('secret')
                ..remove('secretUser');
              _clearSecrets();
              _dirty = true;
            }),
            child: const Column(
              children: [
                RadioListTile<NetdiscoAuthMode>(
                  value: NetdiscoAuthMode.apiKey,
                  title: Text('API key from the NetDisco admin'),
                ),
                RadioListTile<NetdiscoAuthMode>(
                  value: NetdiscoAuthMode.login,
                  title: Text('User name and password'),
                  subtitle: Text(
                    'The app signs in for each session and signs out after.',
                  ),
                ),
              ],
            ),
          ),
          if (_authMode == NetdiscoAuthMode.apiKey)
            _field(
              'secret',
              'API key',
              obscure: true,
              helper:
                  helper ?? 'Saved in Windows secure storage for your account.',
            )
          else ...[
            _field(
              'secretUser',
              'NetDisco user name',
              helper: helper ?? 'Saved with the password.',
            ),
            smallGap,
            _field(
              'secret',
              'NetDisco password',
              obscure: true,
              helper: 'Saved in Windows secure storage for your account.',
            ),
          ],
          smallGap,
          _field(
            'subnets',
            'Subnets to read',
            helper:
                'One per line, such as 10.40.11.0/24, no larger than a /16.',
            maxLines: 5,
            minLines: 2,
          ),
          smallGap,
          _field(
            'vlans',
            'VLANs to read',
            helper: 'Numbers separated by commas. Optional.',
          ),
          smallGap,
          _field('tenant', 'Tenant', helper: 'Only for multi-tenant servers.'),
          SwitchListTile(
            value: _reportOnline,
            onChanged: (v) => setState(() {
              _reportOnline = v;
              _dirty = true;
            }),
            title: const Text('Report recently seen devices as online'),
          ),
          SwitchListTile(
            value: _includeSwitches,
            onChanged: (v) => setState(() {
              _includeSwitches = v;
              _dirty = true;
            }),
            title: const Text('Include network switches as devices'),
          ),
        ];
      case SourceKind.astra:
        return [
          smallGap,
          _field(
            'username',
            'Astra user name (required)',
            helper: 'Use a read-only account.',
          ),
          smallGap,
          _field(
            'secret',
            'Astra password',
            obscure: true,
            helper:
                helper ?? 'Saved in Windows secure storage for your account.',
          ),
          smallGap,
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: DropdownButtonFormField<String>(
              initialValue: _signInPath,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Sign-in method'),
              items: const [
                DropdownMenuItem(
                  value: AstraApi.defaultSignInPath,
                  child: Text('Standard (~api/logon)'),
                ),
                DropdownMenuItem(
                  value: AstraApi.legacySignInPath,
                  child: Text('Older servers (Logon.ashx)'),
                ),
              ],
              onChanged: (v) => setState(() {
                _signInPath = v ?? AstraApi.defaultSignInPath;
                _dirty = true;
              }),
            ),
          ),
          smallGap,
          _field(
            'activity',
            'Activity types to read',
            helper: 'Numbers separated by commas. 1 and 2 are the default.',
          ),
          smallGap,
          _field(
            'eventStates',
            'Event states to keep',
            helper:
                'Such as Scheduled, separated by commas. Leave blank to keep '
                'all.',
          ),
        ];
      case SourceKind.ping:
        final baselines = context.read<SetupState>().config.baselines;
        return [
          smallGap,
          const WizardNote(
            icon: Icons.warning_amber,
            tone: Tone.attention,
            title: 'Network team sign-off',
            text:
                'Pinging many hosts can look like a scan to an intrusion '
                'detection system. Get sign-off from your network and '
                'security teams first.',
          ),
          smallGap,
          if (baselines.isEmpty)
            const Text(
              'No network baseline yet. Create one on the Network screen; '
              'this source pings the devices in it.',
            )
          else
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: DropdownButtonFormField<String>(
                initialValue: _baselineId ?? '',
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Baseline to ping',
                ),
                items: [
                  const DropdownMenuItem(
                    value: '',
                    child: Text('The first saved baseline'),
                  ),
                  for (final b in baselines)
                    DropdownMenuItem(value: b.id, child: Text(b.label ?? b.id)),
                ],
                onChanged: (v) => setState(() {
                  _baselineId = v == null || v.isEmpty ? null : v;
                  _dirty = true;
                }),
              ),
            ),
          smallGap,
          _field(
            'gateway',
            'Gateway address to check first',
            helper:
                'Optional. When it does not answer, hosts read as Unknown, '
                'not Offline.',
          ),
          smallGap,
          _field(
            'missThreshold',
            'Missed polls before a host reads Offline',
            helper: 'Leave blank for 2.',
            keyboard: TextInputType.number,
          ),
          smallGap,
          _field(
            'concurrency',
            'Pings in flight at once',
            helper: 'Leave blank for 32.',
            keyboard: TextInputType.number,
          ),
          smallGap,
          _field(
            'pps',
            'Pings per second',
            helper: 'Leave blank for 50.',
            keyboard: TextInputType.number,
          ),
          smallGap,
          _field(
            'timeoutMs',
            'Ping timeout in milliseconds',
            helper: 'Leave blank for the default.',
            keyboard: TextInputType.number,
          ),
        ];
      case SourceKind.scheduleFile:
        final csv = _csv!;
        final isCsv = _effectiveFormat == ScheduleFileFormat.csv;
        return [
          smallGap,
          const WizardNote(
            icon: Icons.person_off_outlined,
            text:
                'Only the room, start, end, event type and headcount are '
                'kept. Names of instructors and organizers are dropped.',
          ),
          smallGap,
          _field(
            'path',
            'Schedule file (required)',
            hint: r'C:\Schedules\today.csv',
            helper: 'A CSV or ICS file on this PC or a shared drive.',
            onChanged: (_) => setState(() {}),
          ),
          smallGap,
          ButtonRow(
            children: [
              if (widget.pickFile != null)
                OutlinedButton.icon(
                  onPressed: _chooseFile,
                  icon: const Icon(Icons.folder_open_outlined),
                  label: const Text('Choose file'),
                ),
              if (isCsv)
                OutlinedButton.icon(
                  onPressed: csv.reading || _c('path').text.trim().isEmpty
                      ? null
                      : () => _readColumns(_c('path').text.trim()),
                  icon: const Icon(Icons.table_view_outlined),
                  label: const Text('Read columns'),
                ),
            ],
          ),
          smallGap,
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: DropdownButtonFormField<String>(
              initialValue: _format,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'File type'),
              items: const [
                DropdownMenuItem(value: '', child: Text('From the file name')),
                DropdownMenuItem(value: 'csv', child: Text('CSV')),
                DropdownMenuItem(value: 'ics', child: Text('iCalendar (ICS)')),
              ],
              onChanged: (v) => setState(() {
                _format = v ?? '';
                _dirty = true;
              }),
            ),
          ),
          gap,
          if (isCsv) ...[
            CsvMappingPanel(controller: csv, sourceId: widget.id),
            if (_errors['mapping'] case final error?) ...[
              smallGap,
              Text(
                error,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
          ] else ...[
            const Text(
              'ICS files are read for LOCATION, DTSTART and DTEND. Other '
              'fields are dropped.',
            ),
            SwitchListTile(
              value: _useCategories,
              onChanged: (v) => setState(() {
                _useCategories = v;
                _dirty = true;
              }),
              title: const Text('Use CATEGORIES as the event type'),
            ),
          ],
        ];
      default:
        return const [
          smallGap,
          Text('This version of the app cannot read this kind of source.'),
        ];
    }
  }
}
