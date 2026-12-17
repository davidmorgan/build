// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

@Tags(['integration3'])
library;

import 'package:build_runner/src/logging/build_log.dart';
import 'package:test/test.dart';

import '../common/common.dart';

void main() async {
  test('watch command with pubspec change before pub get', () async {
    final pubspecs = await Pubspecs.load();
    final tester = BuildRunnerTester(pubspecs);

    tester.writeFixturePackage(
      FixturePackages.copyBuilder(applyToAllPackages: true, buildToCache: true),
    );
    tester.writePackage(
      name: 'root_pkg',
      dependencies: ['build_runner'],
      pathDependencies: ['builder_pkg'],
      files: {'web/a.txt': 'a'},
    );
    tester.writePackage(name: 'other_pkg', files: {'lib/b.txt': 'b'});

    const otherOutput =
        'root_pkg/.dart_tool/build/generated/other_pkg/lib/b.txt.copy';

    final watch = await tester.start(
      'root_pkg',
      'dart run build_runner watch --force-jit',
    );
    await watch.expect(BuildLog.successPattern);

    // Add a dependency without running `pub get`.
    tester.update(
      'root_pkg/pubspec.yaml',
      (pubspec) => pubspec.replaceFirst(
        'dependencies:\n',
        'dependencies:\n  other_pkg:\n    path: ../other_pkg\n',
      ),
    );

    // A change that reloads the package graph still builds.
    tester.write('root_pkg/build.yaml', '# new file, nothing here');
    await watch.expect(BuildLog.successPattern);

    expect(tester.read(otherOutput), null);

    // Running `pub get` restarts the build with the new dependency.
    await tester.run('root_pkg', 'dart pub get --offline');
    await watch.expect(BuildLog.successPattern);
    expect(tester.read(otherOutput), 'b');
  });
}
