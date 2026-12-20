#!/system/bin/sh
MODDIR="${0%/*}"

# Launch SMS-to-Bark forwarder daemon in background
nohup sh "$MODDIR/sms_forwarder.sh" --daemon >/dev/null 2>&1 &
