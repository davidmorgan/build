// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:convert';
import 'dart:io';

import 'package:logging/logging.dart';

/// Output for `--json`: one JSON object per line on stdout.
///
/// The first has an `event` of `start` and the last of `result`. Between them
/// are any number of `log` and `progress`.
///
/// Tools must ignore events and fields they don't know. [formatVersion] changes
/// only if that isn't enough for existing tools to keep working.
class JsonOutput {
  static const formatVersion = 1;

  static bool _enabled = false;

  /// Whether output is JSON.
  static bool get enabled => _enabled;

  static final List<String> _errors = [];

  /// Turns on JSON output.
  ///
  /// Pass [isOuterProcess] in the process that starts first, which writes
  /// `start`.
  static void enable({required bool isOuterProcess}) {
    _enabled = true;
    if (isOuterProcess) {
      _write({'event': 'start', 'formatVersion': formatVersion});
    }
  }

  /// Writes that builders are compiling, which is slow.
  static void compiling() =>
      _write({'event': 'progress', 'activity': 'compile'});

  /// Writes that [builder] has finished [done] of [total] inputs.
  ///
  /// The total is zero if it isn't known in advance.
  static void building({
    required String builder,
    required int done,
    required int total,
  }) => _write({
    'event': 'progress',
    'activity': 'build',
    'builder': builder,
    'done': done,
    'total': total,
  });

  static void log(LogRecord record) {
    if (record.level >= Level.SEVERE) _errors.add(record.message);
    _write({
      'event': 'log',
      'level': record.level.name,
      'message': record.message,
      if (record.error != null) 'error': '${record.error}',
      if (record.stackTrace != null) 'stackTrace': '${record.stackTrace}',
    });
  }

  /// Writes a `result`.
  ///
  /// If [errors] is omitted then it's all errors passed to [log].
  static void result({
    required bool success,
    Iterable<String>? errors,
    Iterable<Uri> outputs = const [],
  }) {
    _write({
      'event': 'result',
      'success': success,
      'errors': [...errors ?? _errors],
      'outputs': [for (final output in outputs) '$output'],
    });
  }

  static void _write(Map<String, Object?> event) {
    stdout.writeln(json.encode(event));
  }
}
