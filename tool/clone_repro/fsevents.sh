#!/bin/bash
# For each operation, prints raw FSEvents flags seen for a file that was
# created and written some seconds before the watch started.
set -u
cc -framework CoreServices -o /tmp/fsevents "$(dirname "$0")/fsevents.c"

dart_copy() {
  cat > /tmp/copy.dart <<EOF
import 'dart:io';
void main() => File('$1').copySync('$2');
EOF
  dart run /tmp/copy.dart
}

for op in none read touch append chmod cp cp-c dart-copy clone-twice; do
  base=$(mktemp -d)
  mkdir "$base/watched" "$base/copies"
  src="$base/watched/source.txt"
  head -c 1048576 /dev/zero > "$src"
  sleep "${AGE:-5}"
  /tmp/fsevents "$base/watched" 6 > "$base/log" &
  pid=$!
  until grep -q READY "$base/log"; do sleep 0.1; done
  sleep 1
  case $op in
    none) ;;
    read) cat "$src" > /dev/null ;;
    touch) touch "$src" ;;
    append) echo x >> "$src" ;;
    chmod) chmod 600 "$src" ;;
    cp) cp "$src" "$base/copies/c" ;;
    cp-c) cp -c "$src" "$base/copies/c" ;;
    dart-copy) dart_copy "$src" "$base/copies/c" ;;
    clone-twice) cp -c "$src" "$base/copies/c"; sleep 2; cp -c "$src" "$base/copies/d" ;;
  esac
  wait $pid
  echo "=== op=$op age=${AGE:-5}s"
  grep FSEVENT "$base/log" | sed "s|$base/||" || echo "(no events)"
  rm -rf "$base"
done
