import 'dart:io';

import 'package:av_disaster_response/data/app_paths.dart';
import 'package:av_disaster_response/ui/map/map_tiles.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the tile cache folder is the one the maps write to', () {
    // deleteAllLocalData removes AppPaths.tileCacheDirectory; the maps
    // cache under MapTiles.cacheFolderName. They must be the same folder.
    expect(AppPaths.tileCacheFolderName, MapTiles.cacheFolderName);
    final paths = AppPaths(Directory('root'));
    expect(
      paths.tileCacheDirectory.path,
      '${paths.root.path}${Platform.pathSeparator}${MapTiles.cacheFolderName}',
    );
  });
}
