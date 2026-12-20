#!/system/bin/sh
DATA_DIR="/data/adb/sms_call_bark"

for f in "$DATA_DIR/daemon.pid" "$DATA_DIR/inotify.pid" "$DATA_DIR/call_watcher.pid"; do
  if [ -f "$f" ]; then
    pid="$(cat "$f" 2>/dev/null)"
    [ -n "$pid" ] && kill "$pid" 2>/dev/null
  fi
done

rm -rf "$DATA_DIR"
