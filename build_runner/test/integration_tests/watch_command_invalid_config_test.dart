// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

@Tags(['integration3'])
library;

import 'package:build_runner/src/logging/build_log.dart';
import 'package:test/test.dart';

import '../common/common.dart';

void main() async {
  test('watch command with invalid build.yaml', () async {
    final pubspecs = await Pubspecs.load();
    final tester = BuildRunnerTester(pubspecs);

    tester.writeFixturePackage(FixturePackages.copyBuilder());
    tester.writePackage(
      name: 'root_pkg',
      dependencies: ['build_runner'],
      pathDependencies: ['builder_pkg'],
      files: {'web/a.txt': 'a'},
    );

    final watch = await tester.start(
      'root_pkg',
      'dart run build_runner watch --force-jit',
    );
    await watch.expect(BuildLog.successPattern);

    // An invalid `build.yaml` fails the build.
    tester.write('root_pkg/build.yaml', 'targets: [1]');
    await watch.expect('Failed to parse `build.yaml` for root_pkg');
    await watch.expect(BuildLog.failurePattern);

    // Other changes still fail while `build.yaml` is invalid.
    tester.write('root_pkg/web/a.txt', 'b');
    await watch.expect('Failed to parse `build.yaml` for root_pkg');
    await watch.expect(BuildLog.failurePattern);
    expect(tester.read('root_pkg/web/a.txt.copy'), 'a');

    // Watch continues, and builds again once `build.yaml` is fixed.
    tester.write('root_pkg/build.yaml', '# fixed');
    await watch.expect(BuildLog.successPattern);
    expect(tester.read('root_pkg/web/a.txt.copy'), 'b');
    tester.write('root_pkg/web/a.txt', 'updated');
    await watch.expect(BuildLog.successPattern);
    expect(tester.read('root_pkg/web/a.txt.copy'), 'updated');

    // The same for an invalid build config override.
    tester.write('root_pkg/root_pkg.build.yaml', 'targets: [1]');
    await watch.expect('Failed to parse build config override for root_pkg');
    await watch.expect(BuildLog.failurePattern);
    tester.delete('root_pkg/root_pkg.build.yaml');
    await watch.expect(BuildLog.successPattern);
  });
}
