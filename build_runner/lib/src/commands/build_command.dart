// Copyright (c) 2025, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:async';

import 'package:build/build.dart';
import 'package:build/experiments.dart';
import 'package:io/io.dart';

import '../bootstrap/build_process_state.dart';
import '../bootstrap/processes.dart';
import '../build/build_result.dart';
import '../build/build_series.dart';
import '../build_plan/build_options.dart';
import '../build_plan/build_plan.dart';
import '../build_plan/build_spec.dart';
import '../build_plan/builder_factories.dart';
import '../build_plan/testing_overrides.dart';
import '../logging/build_log.dart';
import 'build_runner_command.dart';
import 'build_server_output.dart';

class BuildCommand implements BuildRunnerCommand {
  final BuilderFactories builderFactories;
  final BuildOptions buildOptions;
  final bool server;
  final TestingOverrides testingOverrides;

  BuildCommand({
    required this.builderFactories,
    required this.buildOptions,
    this.server = false,
    this.testingOverrides = const TestingOverrides(),
  });

  @override
  Future<int> run() =>
      withEnabledExperiments(_run, buildOptions.enableExperiments.asList());

  Future<int> _run() async {
    final result = await build();
    if (result.status == BuildStatus.success) {
      return ExitCode.success.code;
    } else {
      return result.failureType?.exitCode ?? 1;
    }
  }

  void _writeResult(BuildResult result) {
    // For `buildScriptChanged` the parent process runs the command again.
    if (!server || result.failureType == FailureType.buildScriptChanged) return;
    BuildServerOutput.result(
      success: result.status == BuildStatus.success,
      errors: result.errors,
      outputs: result.outputs.map((id) => id.uri),
    );
  }

  Future<BuildResult> build() async {
    buildLog.configuration = buildLog.configuration.rebuild((b) {
      b.mode = BuildLogMode.build;
      b.verbose = buildOptions.verbose;
      b.verboseDurations = buildOptions.verboseDurations;
      b.onLog = server ? BuildServerOutput.log : testingOverrides.onLog;
    });

    final buildSpec = await BuildSpec.load(
      builderFactories: builderFactories,
      buildOptions: buildOptions,
      testingOverrides: testingOverrides,
    );
    final buildPlan = await BuildPlan.load(buildSpec);
    if (buildSpec.restartIsNeeded) {
      return BuildResult.buildScriptChanged();
    }

    final buildSeries = BuildSeries(buildPlan);
    var result = await _buildOnce(buildSeries, {}, recentlyBootstrapped: true);
    if (server) result = await _buildOnRequest(buildSeries, result);
    await buildSeries.close();
    return result;
  }

  /// Builds again for each line of input from the parent process.
  ///
  /// Returns the last result when there is no more input, builders need to be
  /// recompiled or another `build_runner` process requests the lock.
  Future<BuildResult> _buildOnRequest(
    BuildSeries buildSeries,
    BuildResult result,
  ) async {
    final lockRequested = Completer<bool>();
    buildProcessState.setLockRequestCallback(() {
      if (!lockRequested.isCompleted) lockRequested.complete(false);
    });
    final requests = StreamIterator(ChildProcess.inputLines);
    while (true) {
      _writeResult(result);
      if (!await Future.any([requests.moveNext(), lockRequested.future])) {
        return result;
      }
      final changes = await buildSeries.checkForChanges();
      result = await _buildOnce(buildSeries, {
        for (final change in changes) AssetId.parse(change.path),
      }, recentlyBootstrapped: false);
      if (result.failureType == FailureType.buildScriptChanged) return result;
    }
  }

  Future<BuildResult> _buildOnce(
    BuildSeries buildSeries,
    Set<AssetId> updates, {
    required bool recentlyBootstrapped,
  }) async {
    var result = await buildSeries.run(
      updates,
      recentlyBootstrapped: recentlyBootstrapped,
    );

    // Build once more, now with `part` directives added or removed. Once is
    // enough because the first build edits every library it finds. If the
    // rerun still finds a library to edit, for example because it changed
    // during the first build, it edits it and fails; the next build succeeds.
    final editedLibraries = {
      ...result.librariesMissingPartDirective.keys,
      ...result.librariesWithUnusedPartDirective.keys,
    };
    if (editedLibraries.isNotEmpty && buildOptions.outputStrategy != .verify) {
      result = await buildSeries.run(
        editedLibraries,
        recentlyBootstrapped: false,
      );
    }
    return result;
  }
}
