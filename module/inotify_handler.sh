#!/system/bin/sh
# Called by busybox inotifyd: inotify_handler.sh <events> <dir> <file>

MODDIR="${0%/*}"
SUBFILE="$3"

if [ "$KSU" = "true" ]; then
    busybox_path="/data/adb/ksu/bin/busybox"
elif [ "$APATCH" = "true" ]; then
    busybox_path="/data/adb/ap/bin/busybox"
else
    busybox_path="/data/adb/magisk/busybox"
fi
if [ ! -x "$busybox_path" ]; then
    for _bb in /data/adb/ksu/bin/busybox /data/adb/ap/bin/busybox /data/adb/magisk/busybox "$(command -v busybox 2>/dev/null)"; do
        if [ -n "$_bb" ] && [ -x "$_bb" ]; then
            busybox_path="$_bb"
            break
        fi
    done
fi

case "$SUBFILE" in
  mmssms.db|mmssms.db-journal|mmssms.db-wal)
    # Brief delay to let TelephonyProvider finish committing the SQLite transaction
    "$busybox_path" sleep 1
    sh "$MODDIR/sms_forwarder.sh" --once >/dev/null 2>&1 &
    ;;
esac
