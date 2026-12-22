// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

@Tags(['integration3'])
library;

import 'package:test/test.dart';

import '../common/common.dart';

void main() async {
  test('build command --keep-running', () async {
    final pubspecs = await Pubspecs.load();
    final tester = BuildRunnerTester(pubspecs);

    tester.writeFixturePackage(FixturePackages.copyBuilder());
    tester.writePackage(
      name: 'root_pkg',
      dependencies: ['build_runner'],
      pathDependencies: ['builder_pkg'],
      files: {'web/a.txt': 'a'},
    );

    const command = 'dart run build_runner build --force-jit --keep-running';
    Future<String> build({int expectExitCode = 0}) =>
        tester.run('root_pkg', command, expectExitCode: expectExitCode);

    // Reads the port, which is different if there is a new process.
    String? server() =>
        tester.read('root_pkg/.dart_tool/build/lock/server.json');

    addTearDown(() => tester.run('root_pkg', 'dart run build_runner stop'));

    // First build starts the process.
    expect(await build(), contains('wrote 1 output'));
    final firstServer = server();
    expect(firstServer, isNotNull);

    // The next builds use it.
    expect(await build(), contains('Nothing changed'));
    tester.write('root_pkg/web/a.txt', 'updated');
    tester.write('root_pkg/web/b.txt', 'b');
    expect(await build(), contains('wrote 2 outputs'));
    expect(tester.read('root_pkg/web/a.txt.copy'), 'updated');
    tester.delete('root_pkg/web/b.txt');
    await build();
    expect(tester.read('root_pkg/web/b.txt.copy'), null);

    expect(server(), firstServer);

    // A changed builder is recompiled. Failure is reported again if nothing
    // changed.
    tester.update(
      'builder_pkg/lib/builder.dart',
      (s) => s.replaceFirst(
        'Future<void> build(BuildStep buildStep) async {',
        'Future<void> build(BuildStep buildStep) async { throw "failed";',
      ),
    );
    expect(await build(expectExitCode: 1), contains('E '));
    expect(await build(expectExitCode: 1), contains('E '));
    expect(server(), firstServer);

    // Different options need a different process.
    tester.writeFixturePackage(FixturePackages.copyBuilder());
    await tester.run('root_pkg', '$command --release');
    final secondServer = server();
    expect(secondServer, isNot(firstServer));

    // It exits for other commands.
    tester.write('root_pkg/web/a.txt', 'plain build');
    await tester.run('root_pkg', 'dart run build_runner build --force-jit');
    expect(tester.read('root_pkg/web/a.txt.copy'), 'plain build');
    expect(server(), null);

    // It exits on `stop`.
    await build();
    expect(server(), isNotNull);
    await tester.run('root_pkg', 'dart run build_runner stop');
    expect(server(), null);

    // It exits if builders don't compile, and the next build recovers.
    tester.write('builder_pkg/lib/builder.dart', 'syntax error');
    expect(await build(expectExitCode: 1), contains('E '));
    tester.writeFixturePackage(FixturePackages.copyBuilder());
    await build();
  });
}
