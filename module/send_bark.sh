#!/system/bin/sh
# Usage: send_bark.sh <title> <body> [is_call]
# Builds Bark JSON payload with:
#   device_keys: ["key1", "key2", ...]
#   title: "短信通知" | "来电通知"
#   body: "..."
#   level: "timeSensitive"
#   call: 1   (only when is_call == "1")

MODDIR="${0%/*}"
DATA_DIR="/data/adb/sms_call_bark"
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
BB="$busybox_path"

mkdir -p "$DATA_DIR"

# Load defaults then user config
[ -f "$MODDIR/config.sh" ] && . "$MODDIR/config.sh"
[ -f "$DATA_DIR/config.sh" ] && . "$DATA_DIR/config.sh"

# Optional custom Bark server URL configured via WebUI (blank = default server)
SERVER_FILE="$DATA_DIR/server_url.txt"
if [ -f "$SERVER_FILE" ]; then
  CUSTOM_URL="$("$BB" sed -n '1p' "$SERVER_FILE" 2>/dev/null | "$BB" tr -d '\r' | "$BB" sed 's/^[[:space:]]*//;s/[[:space:]]*$//;s#/*$##')"
  if [ -n "$CUSTOM_URL" ]; then
    case "$CUSTOM_URL" in
      */push) BARK_URL="$CUSTOM_URL" ;;
      *)      BARK_URL="${CUSTOM_URL}/push" ;;
    esac
  fi
fi
[ -z "$BARK_URL" ] && BARK_URL="https://api.day.app/push"

TITLE="$1"
BODY="$2"
IS_CALL="${3:-0}"
LEVEL="${BARK_LEVEL:-timeSensitive}"
TIMEOUT="${HTTP_TIMEOUT:-15}"

KEYS_FILE="$DATA_DIR/device_keys.txt"
[ -f "$KEYS_FILE" ] || KEYS_FILE="$MODDIR/device_keys.txt"

if [ -z "$BARK_URL" ]; then
  echo "ERROR: BARK_URL is empty" >&2
  exit 1
fi

if [ ! -f "$KEYS_FILE" ]; then
  echo "ERROR: device_keys.txt not found" >&2
  exit 1
fi

TMP_JSON="$("$BB" mktemp "$DATA_DIR/.bark_payload.XXXXXX" 2>/dev/null || echo "$DATA_DIR/.bark_payload.$$")"
trap 'rm -f "$TMP_JSON"' EXIT INT TERM

# Build strictly escaped JSON payload via ENVIRON + reading device_keys.txt line by line
BARK_TITLE_ENV="$TITLE" \
BARK_BODY_ENV="$BODY" \
BARK_LEVEL_ENV="$LEVEL" \
BARK_IS_CALL_ENV="$IS_CALL" \
"$BB" awk '
function json_escape(s) {
  gsub(/\\/, "\\\\", s)
  gsub(/"/, "\\\"", s)
  gsub(/\r/, "\\r", s)
  gsub(/\n/, "\\n", s)
  gsub(/\t/, "\\t", s)
  gsub(/\b/, "\\b", s)
  gsub(/\f/, "\\f", s)
  return s
}
{
  line = $0
  gsub(/\r/, "", line)
  gsub(/^[ \t]+|[ \t]+$/, "", line)
  if (line == "" || substr(line, 1, 1) == "#") next
  if (!(line in seen)) {
    seen[line] = 1
    keys[++n] = line
  }
}
END {
  if (n == 0) {
    exit 2
  }
  title = ENVIRON["BARK_TITLE_ENV"]
  body = ENVIRON["BARK_BODY_ENV"]
  level = ENVIRON["BARK_LEVEL_ENV"]
  is_call = ENVIRON["BARK_IS_CALL_ENV"]

  printf "{\"device_keys\":["
  for (i = 1; i <= n; i++) {
    if (i > 1) printf ","
    printf "\"%s\"", json_escape(keys[i])
  }
  printf "],\"title\":\"%s\"", json_escape(title)
  printf ",\"body\":\"%s\"", json_escape(body)
  if (level != "") {
    printf ",\"level\":\"%s\"", json_escape(level)
  }
  if (is_call == "1") {
    printf ",\"call\":1"
  }
  printf "}"
}
' "$KEYS_FILE" > "$TMP_JSON"
AWK_RET=$?

if [ "$AWK_RET" -eq 2 ]; then
  echo "ERROR: No valid device_keys configured in $KEYS_FILE" >&2
  exit 1
elif [ "$AWK_RET" -ne 0 ]; then
  echo "ERROR: Failed to build JSON payload (exit=$AWK_RET)" >&2
  exit 1
fi

# Find curl if available (supports full TLS 1.3 and IPv4 forcing behind proxy/fake-ip)
CURL_BIN=""
for c in "$(command -v curl 2>/dev/null)" /system/bin/curl /data/adb/modules/Clash.Mihomo/system/bin/curl; do
  if [ -n "$c" ] && [ -x "$c" ]; then
    CURL_BIN="$c"
    break
  fi
done

send_request() {
  if [ -n "$CURL_BIN" ]; then
    RESP="$("$CURL_BIN" -4 --http1.1 -k -sS -m "$TIMEOUT" -X POST \
      -H "Content-Type: application/json" \
      --data-binary @"$TMP_JSON" \
      "$BARK_URL" 2>&1)"
    RET=$?
    if [ "$RET" -eq 0 ] && echo "$RESP" | "$BB" grep -q '"code":200'; then
      return 0
    fi
    return 1
  else
    RESP="$("$BB" wget \
      --no-check-certificate \
      -q -O - \
      -T "$TIMEOUT" \
      --header="Content-Type: application/json" \
      --post-file="$TMP_JSON" \
      "$BARK_URL" 2>&1)"
    RET=$?
    if [ "$RET" -eq 0 ] && echo "$RESP" | "$BB" grep -q '"code":200'; then
      return 0
    fi
    return 1
  fi
}

MAX_RETRIES="${HTTP_RETRIES:-5}"
ATTEMPT=1
while [ "$ATTEMPT" -le "$MAX_RETRIES" ]; do
  if send_request; then
    echo "$RESP"
    exit 0
  fi
  ATTEMPT=$((ATTEMPT + 1))
  [ "$ATTEMPT" -le "$MAX_RETRIES" ] && "$BB" sleep 1
done

echo "POST failed after ${MAX_RETRIES} attempts (exit=$RET): $RESP" >&2
exit 1
