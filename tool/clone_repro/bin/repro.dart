// Does copying a file out of a watched directory produce watch events for
// the source file?
//
// Usage: dart run bin/repro.dart dart|cp|cp-c
//
// `dart` copies with File.copySync, `cp` with plain `cp`, `cp-c` with
// `cp -c`, which clones on APFS.
import 'dart:io';

import 'package:watcher/watcher.dart';

Future<void> main(List<String> args) async {
  final mode = args.single;
  print('${Platform.version}; mode $mode');
  final temp = Directory.systemTemp.createTempSync('clone_repro');
  final watched = Directory('${temp.path}/watched')..createSync();
  final copies = Directory('${temp.path}/copies')..createSync();
  final source = File('${watched.path}/source.txt')
    ..writeAsBytesSync(List.filled(1 << 20, 65));
  final destination = '${copies.path}/copy.txt';

  final events = <WatchEvent>[];
  final watcher = DirectoryWatcher(watched.path);
  watcher.events.listen((e) {
    print('event: $e');
    events.add(e);
  });
  watched.watch(recursive: true).listen((e) => print('raw dart:io event: $e'));
  await watcher.ready;
  await Future<void>.delayed(const Duration(seconds: 2));
  events.clear();

  _printStat('source before', source.path);
  print('copy ${source.path} -> $destination');
  switch (mode) {
    case 'dart':
      source.copySync(destination);
    case 'cp':
      _run('cp', [source.path, destination]);
    case 'cp-c':
      _run('cp', ['-c', source.path, destination]);
    default:
      throw ArgumentError(mode);
  }
  await Future<void>.delayed(const Duration(seconds: 3));
  _printStat('source after', source.path);
  _printStat('copy', destination);
  print('RESULT mode=$mode events=${events.length}');
  temp.deleteSync(recursive: true);
  exit(0);
}

void _printStat(String label, String path) {
  final stat = FileStat.statSync(path);
  print('STAT $label: accessed=${stat.accessed.toUtc().toIso8601String()} '
      'modified=${stat.modified.toUtc().toIso8601String()} '
      'changed=${stat.changed.toUtc().toIso8601String()} '
      'mode=${stat.modeString()} size=${stat.size}');
  if (Platform.isMacOS) {
    final result = Process.runSync('stat', [
      '-f',
      'birth=%SB flags=%Sf ino=%i nlink=%l',
      '-t',
      '%FT%T',
      path,
    ]);
    print('STAT $label: ${result.stdout.toString().trim()}');
  }
}

void _run(String executable, List<String> arguments) {
  final result = Process.runSync(executable, arguments);
  if (result.exitCode != 0) {
    throw StateError('$executable $arguments: ${result.stderr}');
  }
}
