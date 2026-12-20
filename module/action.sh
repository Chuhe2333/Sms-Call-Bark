#!/system/bin/sh
MODDIR="${0%/*}"
DATA_DIR="/data/adb/sms_call_bark"
PID_FILE="$DATA_DIR/daemon.pid"
LOG_FILE="$DATA_DIR/service.log"

echo "=== Sms & Call Bark ==="
if [ -f "$PID_FILE" ] && [ -d "/proc/$(cat "$PID_FILE" 2>/dev/null)" ]; then
  echo "Status: RUNNING (pid=$(cat "$PID_FILE"))"
else
  echo "Status: STOPPED (starting now...)"
  nohup sh "$MODDIR/sms_forwarder.sh" --daemon >/dev/null 2>&1 &
  sleep 2
fi

echo "Last SMS ID: $(cat "$DATA_DIR/last_sms_id" 2>/dev/null || echo 'N/A')"
echo "Last Call ID: $(cat "$DATA_DIR/last_call_id" 2>/dev/null || echo 'N/A')"
echo "Battery: $(cat /sys/class/power_supply/battery/capacity 2>/dev/null || echo '?')% ($(cat /sys/class/power_supply/battery/status 2>/dev/null || echo 'unknown'))"
echo "Device Keys: $(grep -cvE '^[[:space:]]*(#|$)' "$DATA_DIR/device_keys.txt" 2>/dev/null || echo 0)"

echo "Sending test SMS push..."
if OUT="$(sh "$MODDIR/send_bark.sh" "短信通知" "测试推送：模块运行正常 ($(getprop ro.product.model))" 0 2>&1)"; then
  echo "SMS test OK: $OUT"
else
  echo "SMS test FAILED: $OUT"
fi

echo ""
echo "Recent logs:"
tail -n 10 "$LOG_FILE" 2>/dev/null || echo "(no logs yet)"
