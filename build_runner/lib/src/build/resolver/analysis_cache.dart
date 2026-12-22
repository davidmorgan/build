// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:io';
import 'dart:typed_data';

// ignore: implementation_imports
import 'package:analyzer/src/dart/analysis/byte_store.dart';
// ignore: implementation_imports
import 'package:analyzer/src/dart/analysis/single_file_byte_store.dart';
import 'package:convert/convert.dart';
import 'package:crypto/crypto.dart';
import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;

/// Analyzer results kept on disk between builds.
///
/// The analyzer looks up results by a hash of the sources that they depend on,
/// but that leaves out the SDK summary and the version of the analyzer. So,
/// each combination of those has its own directory.
class AnalysisCache {
  static const _memoryBytes = 256 * 1024 * 1024;

  static AnalysisCache? _instance;

  final String _path;
  final SingleFileByteStore _store;
  final ByteStore byteStore;

  AnalysisCache._(this._path, this._store)
    : byteStore = MemoryCachingByteStore(_store, _memoryBytes);

  /// Opens the cache for the SDK summary [sdkSummaryBytes] at [sdkSummaryPath].
  ///
  /// Returns `null` if it can't be opened. Then, builds work but are slower.
  ///
  /// There can be only one open store per file in a process, so returns the
  /// same instance if called again for the same summary.
  static AnalysisCache? open({
    required String sdkSummaryPath,
    required Uint8List sdkSummaryBytes,
  }) {
    final cachePath = p.join(p.dirname(sdkSummaryPath), 'analysis');
    try {
      final path = p.join(
        cachePath,
        _key(sdkSummaryPath: sdkSummaryPath, sdkSummaryBytes: sdkSummaryBytes),
      );
      if (_instance?._path == path) return _instance;
      _instance?._store.close();
      _instance = null;

      _deleteOthers(cachePath, keep: path);
      Directory(path).createSync(recursive: true);
      return _instance = AnalysisCache._(
        path,
        SingleFileByteStore.inDirectory(
          path,
          // 256 MiB, as 1 KiB pages. The file is sparse.
          filePageCountLog2: 18,
          tableSlotCountLog2: 16,
          bufferPoolCapacityLog2: 12,
          maxPendingValueBytes: 16 * 1024 * 1024,
          maxPendingEntryCount: 4096,
        ),
      );
    } on FileSystemException {
      return null;
    }
  }

  /// Deletes results for other SDKs, which are not needed again soon.
  static void _deleteOthers(String cachePath, {required String keep}) {
    final directory = Directory(cachePath);
    if (!directory.existsSync()) return;
    for (final entity in directory.listSync()) {
      if (entity.path == keep) continue;
      try {
        entity.deleteSync(recursive: true);
      } on FileSystemException {
        // Might be in use. It only wastes space, so leave it.
      }
    }
  }

  static String _key({
    required String sdkSummaryPath,
    required Uint8List sdkSummaryBytes,
  }) {
    final result = AccumulatorSink<Digest>();
    md5.startChunkedConversion(result)
      ..add(sdkSummaryBytes)
      // Has the versions of the SDK, `analyzer` and `build_runner`.
      ..add(File('$sdkSummaryPath.deps').readAsBytesSync())
      ..close();
    return '${result.events.single}';
  }

  @visibleForTesting
  static void close() {
    _instance?._store.close();
    _instance = null;
  }

  /// Writes results from the build that just finished.
  static void flush() => _instance?._store.flush();
}
