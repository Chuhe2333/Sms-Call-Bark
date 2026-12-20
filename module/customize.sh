#!/system/bin/sh
SKIPUNZIP=0

DATA_DIR="/data/adb/sms_call_bark"
mkdir -p "$DATA_DIR"

if [ ! -f "$DATA_DIR/config.sh" ]; then
  cp -f "$MODPATH/config.sh" "$DATA_DIR/config.sh"
  ui_print "- Created default config at $DATA_DIR/config.sh"
else
  ui_print "- Preserved existing config at $DATA_DIR/config.sh"
fi

if [ ! -f "$DATA_DIR/device_keys.txt" ]; then
  cp -f "$MODPATH/device_keys.txt" "$DATA_DIR/device_keys.txt"
  ui_print "- Created default device_keys at $DATA_DIR/device_keys.txt"
else
  ui_print "- Preserved existing device_keys at $DATA_DIR/device_keys.txt"
fi

set_perm_recursive "$MODPATH" 0 0 0755 0644
set_perm "$MODPATH/service.sh" 0 0 0755
set_perm "$MODPATH/uninstall.sh" 0 0 0755
set_perm "$MODPATH/action.sh" 0 0 0755
set_perm "$MODPATH/sms_forwarder.sh" 0 0 0755
set_perm "$MODPATH/send_bark.sh" 0 0 0755
set_perm "$MODPATH/inotify_handler.sh" 0 0 0755
chmod 0600 "$DATA_DIR/config.sh" "$DATA_DIR/device_keys.txt"

ui_print "- Sms & Call Bark installed."
ui_print "- Open WebUI to configure Bark Device Keys (one per line)."
