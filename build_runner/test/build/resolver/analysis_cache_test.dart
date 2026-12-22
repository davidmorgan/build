// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:io';
import 'dart:typed_data';

import 'package:build_runner/src/build/resolver/analysis_cache.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  late Directory directory;
  late String summaryPath;
  final summary = Uint8List.fromList([1, 2, 3]);
  final value = Uint8List.fromList([4, 5, 6]);

  setUp(() {
    directory = Directory.systemTemp.createTempSync('analysis_cache_test');
    summaryPath = p.join(directory.path, 'sdk.sum');
    File('$summaryPath.deps').writeAsStringSync('analyzer 1');
  });

  tearDown(() {
    AnalysisCache.close();
    directory.deleteSync(recursive: true);
  });

  AnalysisCache open([Uint8List? otherSummary]) => AnalysisCache.open(
    sdkSummaryPath: summaryPath,
    sdkSummaryBytes: otherSummary ?? summary,
  )!;

  test('keeps flushed values', () {
    open().byteStore.putGet('key', value);
    AnalysisCache.flush();
    AnalysisCache.close();
    expect(open().byteStore.get('key'), value);
  });

  test('returns the same instance for the same SDK', () {
    expect(open(), same(open()));
  });

  test('does not use values from another SDK', () {
    open().byteStore.putGet('key', value);
    AnalysisCache.close();
    expect(open(Uint8List.fromList([7])).byteStore.get('key'), null);
  });

  test('does not use values from another analyzer version', () {
    open().byteStore.putGet('key', value);
    AnalysisCache.close();
    File('$summaryPath.deps').writeAsStringSync('analyzer 2');
    expect(open().byteStore.get('key'), null);
  });

  test('deletes values from another SDK', () {
    open().byteStore.putGet('key', value);
    AnalysisCache.close();
    open(Uint8List.fromList([7]));
    expect(
      Directory(p.join(directory.path, 'analysis')).listSync(),
      hasLength(1),
    );
  });

  test('recovers from a corrupt file', () {
    open().byteStore.putGet('key', value);
    AnalysisCache.close();
    final file = directory
        .listSync(recursive: true)
        .whereType<File>()
        .singleWhere((f) => !f.path.endsWith('.deps'));
    file.writeAsStringSync('corrupt');
    expect(open().byteStore.get('key'), null);
    open().byteStore.putGet('key', value);
    AnalysisCache.flush();
    AnalysisCache.close();
    expect(open().byteStore.get('key'), value);
  });
}
