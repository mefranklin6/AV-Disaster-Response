import 'package:av_disaster_response/data/memory_store.dart';

import 'store_contract.dart';

void main() {
  runStoreContract('MemoryLocalStore', () async => MemoryLocalStore());
}
