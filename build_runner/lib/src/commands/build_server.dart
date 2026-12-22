// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:io/io.dart';
import 'package:path/path.dart' as p;

import '../bootstrap/processes.dart';
import '../build_plan/build_paths.dart';
import '../build_runner_command_line.dart';
import '../exceptions.dart';
import 'build_server_output.dart';

/// How to connect to the [BuildServer] for a package or workspace, if any.
class _ServerInfo {
  final int port;
  final String token;

  /// Identifies what the server builds and with which version.
  final String key;

  /// The arguments of the build that started it, without `--keep-running`.
  ///
  /// For tools that want to know if a build with other arguments replaces it.
  final List<String> arguments;

  _ServerInfo({
    required this.port,
    required this.token,
    required this.key,
    required this.arguments,
  });

  static File _file(BuildPaths buildPaths) => File(
    p.join(buildPaths.outputRootPath, '.dart_tool/build/lock/server.json'),
  );

  static _ServerInfo? read(BuildPaths buildPaths) {
    try {
      final values =
          json.decode(_file(buildPaths).readAsStringSync())
              as Map<String, Object?>;
      return _ServerInfo(
        port: values['port'] as int,
        token: values['token'] as String,
        key: values['key'] as String,
        arguments: (values['arguments'] as List).cast(),
      );
    } catch (_) {
      return null;
    }
  }

  void write(BuildPaths buildPaths) => _file(buildPaths)
    ..createSync(recursive: true)
    ..writeAsStringSync(
      json.encode({
        'port': port,
        'token': token,
        'key': key,
        'arguments': arguments,
      }),
    );

  static void delete(BuildPaths buildPaths) {
    try {
      _file(buildPaths).deleteSync();
    } on FileSystemException {
      // Already gone.
    }
  }

  static Future<String> keyFor(List<String> arguments) async => json.encode([
    '${await Isolate.resolvePackageUri(Uri.parse('package:build_runner/'))}',
    Platform.version,
    ...arguments,
  ]);
}

/// A `build --keep-running` process, which builds when a [BuildClient] asks.
///
/// It holds the build process lock, so it exits when any other `build_runner`
/// command wants to run.
class BuildServer {
  static const idleTimeout = Duration(minutes: 30);
  static const readyMessage = 'build server ready';

  final BuildPaths buildPaths;
  final Future<int> Function() _runBuilds;

  final StreamController<String> _requests = StreamController();
  final StreamController<String> _output = StreamController(sync: true);
  final StreamController<String> _errorOutput = StreamController(sync: true);
  Future<int>? _exitCode;
  Socket? _client;
  Completer<void>? _result;
  Timer? _idleTimer;

  /// [_runBuilds] builds once, then again for each request until there are no
  /// more.
  BuildServer(this.buildPaths, this._runBuilds);

  /// Serves until [idleTimeout] or [_runBuilds] completes.
  Future<int> run(List<String> arguments) async {
    _output.stream.transform(const LineSplitter()).listen(_onLine);
    BuildServerOutput.write = _output.add;
    ParentProcess.output = _output.add;
    // There is nobody to read stderr once the process that started this one
    // exits.
    _errorOutput.stream.transform(const LineSplitter()).listen(_onErrorLine);
    ParentProcess.errorOutput = _errorOutput.add;
    ParentProcess.forwardInput(_requests.stream);

    final random = Random.secure();
    final token = [for (var i = 0; i != 4; ++i) random.nextInt(1 << 32)].join();
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    _ServerInfo(
      port: server.port,
      token: token,
      key: await _ServerInfo.keyFor(arguments),
      arguments: [
        for (final argument in arguments)
          if (argument != '--$serverOption') argument,
      ],
    ).write(buildPaths);

    final done = Completer<int>();
    var queue = Future<void>.value();
    server.listen((socket) {
      // The client might go away.
      socket.done.ignore();
      queue = queue.then((_) async {
        if (done.isCompleted || !await _hasToken(socket, token)) {
          socket.destroy();
          return;
        }
        await _build(socket);
        unawaited(
          _exitCode!.then((exitCode) {
            if (!done.isCompleted) done.complete(exitCode);
          }),
        );
      });
    });
    // The process that started this one is about to stop reading its output.
    stdout.done.ignore();
    stdout.writeln(readyMessage);

    final exitCode = await done.future;
    _idleTimer?.cancel();
    _ServerInfo.delete(buildPaths);
    await server.close();
    await queue;
    await ParentProcess.stopForwardingInput();
    return exitCode;
  }

  Future<bool> _hasToken(Socket socket, String token) async {
    try {
      final line = await socket
          .cast<List<int>>()
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .first
          .timeout(const Duration(seconds: 5));
      return line == token;
    } catch (_) {
      return false;
    }
  }

  Future<void> _build(Socket socket) async {
    _idleTimer?.cancel();
    final result = _result = Completer<void>();
    _client = socket;
    if (_exitCode == null) {
      _exitCode = _runBuildsOrFail();
    } else {
      _requests.add('\n');
    }
    await Future.any([result.future, _exitCode!]);
    _client = null;
    try {
      await socket.flush();
      await socket.close();
    } catch (_) {
      // The client went away.
    }
    _idleTimer = Timer(idleTimeout, _requests.close);
  }

  Future<int> _runBuildsOrFail() async {
    try {
      return await _runBuilds();
    } on CannotBuildException {
      BuildServerOutput.result(success: false);
      return ExitCode.config.code;
    }
  }

  void _onErrorLine(String line) => _client?.writeln(
    json.encode({'event': 'log', 'level': 'SEVERE', 'message': line}),
  );

  void _onLine(String line) {
    var isResult = false;
    try {
      isResult = (json.decode(line) as Map)['event'] == 'result';
    } catch (_) {
      line = json.encode({'event': 'log', 'level': 'INFO', 'message': line});
    }
    _client?.writeln(line);
    if (isResult && !_result!.isCompleted) _result!.complete();
  }
}

/// Builds using a [BuildServer], starting it if needed.
class BuildClient {
  final BuildPaths buildPaths;

  /// The server command line, without `dart run build_runner`.
  final List<String> _arguments;

  BuildClient({required this.buildPaths, required Iterable<String> arguments})
    : _arguments = _serverArguments(arguments);

  static List<String> _serverArguments(Iterable<String> arguments) {
    final result = [
      for (final argument in arguments)
        if (argument != '--$keepRunningOption') argument,
    ];
    // At the start, in case there is a `--`.
    return result..insert(result.indexOf('build') + 1, '--$serverOption');
  }

  Future<int> build() async {
    final key = await _ServerInfo.keyFor(_arguments);
    var info = _ServerInfo.read(buildPaths);
    if (info?.key == key) {
      final exitCode = await _request(info!);
      if (exitCode != null) return exitCode;
    }

    // There is no server, or it's for something else. In that case the new one
    // makes it exit by taking the lock.
    if (!await _startServer()) return ExitCode.software.code;
    info = _ServerInfo.read(buildPaths);
    final exitCode = info == null ? null : await _request(info);
    if (exitCode != null) return exitCode;
    stdout.writeln('The build process exited unexpectedly.');
    return ExitCode.software.code;
  }

  /// Returns the exit code, or `null` if the server went away.
  Future<int?> _request(_ServerInfo info) async {
    final Socket socket;
    try {
      socket = await Socket.connect(InternetAddress.loopbackIPv4, info.port);
    } on SocketException {
      return null;
    }
    socket.done.ignore();
    int? exitCode;
    var loggedAnything = false;
    try {
      socket.writeln(info.token);
      final lines = socket
          .cast<List<int>>()
          .transform(utf8.decoder)
          .transform(const LineSplitter());
      await for (final line in lines) {
        final event = json.decode(line) as Map<String, Object?>;
        if (event['event'] == 'result') {
          exitCode = event['success'] as bool ? ExitCode.success.code : 1;
        } else {
          loggedAnything = true;
          final prefix = switch (event['level']) {
            'SEVERE' => 'E ',
            'WARNING' => 'W ',
            _ => '',
          };
          stdout.writeln('$prefix${event['message']}');
        }
      }
    } on SocketException {
      // The server went away.
    }
    socket.destroy();
    if (exitCode != null && !loggedAnything) {
      stdout.writeln('Nothing changed since the last build.');
    }
    return exitCode;
  }

  Future<bool> _startServer() async {
    final process = await Process.start(Platform.resolvedExecutable, [
      'run',
      'build_runner',
      ..._arguments,
    ], mode: ProcessStartMode.detachedWithStdio);
    final errors = process.stderr
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) => stdout.writeln(line));
    final output = StreamIterator(
      process.stdout.transform(utf8.decoder).transform(const LineSplitter()),
    );
    var ready = false;
    while (!ready && await output.moveNext()) {
      ready = output.current == BuildServer.readyMessage;
      if (!ready) stdout.writeln(output.current);
    }
    await output.cancel();
    await errors.cancel();
    return ready;
  }
}
