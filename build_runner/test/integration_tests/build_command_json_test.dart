// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

@Tags(['integration3'])
library;

import 'dart:convert';

import 'package:test/test.dart';

import '../common/common.dart';

void main() async {
  test('build command --json', () async {
    final pubspecs = await Pubspecs.load();
    final tester = BuildRunnerTester(pubspecs);

    tester.writeFixturePackage(FixturePackages.copyBuilder());
    tester.writePackage(
      name: 'root_pkg',
      dependencies: ['build_runner'],
      pathDependencies: ['builder_pkg'],
      files: {'web/a.txt': 'a'},
    );

    // Every line is JSON, including from compiling builders.
    var events = _parse(
      await tester.run(
        'root_pkg',
        'dart run build_runner build --force-jit --json',
      ),
    );
    expect(events.first, {'event': 'start', 'formatVersion': 1});
    expect(events.where((e) => e['event'] == 'progress'), [
      {'event': 'progress', 'activity': 'compile'},
      for (final done in [0, 1])
        {
          'event': 'progress',
          'activity': 'build',
          'builder': 'builder_pkg:test_builder',
          'done': done,
          'total': 1,
        },
    ]);
    expect(events.where((e) => e['event'] == 'result'), [
      {
        'event': 'result',
        'success': true,
        'errors': <String>[],
        'outputs': ['asset:root_pkg/web/a.txt.copy'],
      },
    ]);
    expect(events.last['event'], 'result');

    // Invalid options.
    events = _parse(
      await tester.run(
        'root_pkg',
        'dart run build_runner build --force-jit --force-aot --json',
        expectExitCode: 64,
      ),
    );
    expect(events.last['event'], 'result');
    expect(events.last['success'], isFalse);
    expect(events.last['errors'], isNotEmpty);

    // Builder failure.
    tester.update(
      'builder_pkg/lib/builder.dart',
      (s) => s.replaceFirst(
        'Future<void> build(BuildStep buildStep) async {',
        'Future<void> build(BuildStep buildStep) async { throw "failed";',
      ),
    );
    tester.write('root_pkg/web/a.txt', 'changed');
    events = _parse(
      await tester.run(
        'root_pkg',
        'dart run build_runner build --force-jit --json',
        expectExitCode: 1,
      ),
    );
    expect(events.last['success'], isFalse);
    expect(events.last['errors'], isNotEmpty);

    // Builders don't compile.
    tester.write('builder_pkg/lib/builder.dart', 'syntax error');
    events = _parse(
      await tester.run(
        'root_pkg',
        'dart run build_runner build --force-jit --json',
        expectExitCode: 78,
      ),
    );
    expect(events.last['event'], 'result');
    expect(events.last['success'], isFalse);
    expect(events.last['errors'], isNotEmpty);
  });
}

List<Map<String, Object?>> _parse(String output) => [
  for (final line in const LineSplitter().convert(output))
    // Added by `tester.run`.
    if (!line.startsWith('===')) json.decode(line) as Map<String, Object?>,
];
