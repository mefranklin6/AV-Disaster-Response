import '../server/mock_source.dart';
import 'astra.dart';
import 'avsm.dart';
import 'gve.dart';
import 'netdisco.dart';

/// Every mock source the server host mounts, in display order.
///
/// Adapter authors edit only their own source file; this list stays as is.
/// A future source (for example XiO Cloud) adds one line here.
List<MockSource> allMockSources() => const [
  GveMockSource(),
  AvsmMockSource(),
  NetdiscoMockSource(),
  AstraMockSource(),
];
