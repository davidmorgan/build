// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:convert';
import 'dart:io';

import 'package:logging/logging.dart';

/// Output from `--server` to its client: one JSON object per line.
///
/// Each has an `event` of `log` or `result`. The last is always a `result`.
class BuildServerOutput {
  static final List<String> _errors = [];

  static void log(LogRecord record) {
    if (record.level >= Level.SEVERE) _errors.add(record.message);
    _write({
      'event': 'log',
      'level': record.level.name,
      'message': record.message,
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
    _errors.clear();
  }

  /// Where output is written.
  static void Function(String) write = stdout.write;

  static void _write(Map<String, Object?> event) {
    write('${json.encode(event)}\n');
  }
}
