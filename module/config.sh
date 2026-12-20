# KernelSU / APatch / Magisk SMS & Call to Bark configuration
# Device keys are managed in /data/adb/sms_call_bark/device_keys.txt (one key per line, editable via WebUI).

BARK_URL="https://api.day.app/push"
BARK_LEVEL="timeSensitive"

# Fallback polling interval in seconds for SMS & missed call check
POLL_INTERVAL="15"

# Real-time incoming call polling interval in seconds (dumpsys telephony.registry)
CALL_POLL_INTERVAL="2"

# Enable inotifyd real-time trigger on mmssms.db directory (1=enable, 0=polling only)
USE_INOTIFY="1"

# HTTP request timeout in seconds
HTTP_TIMEOUT="15"

# Low battery alert thresholds (percentage, descending order)
BATTERY_THRESHOLDS="30 20 10"

# Max lines to keep in service.log
LOG_MAX_LINES="500"
