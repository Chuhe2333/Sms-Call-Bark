#!/system/bin/sh
# KernelSU SMS & Call to Bark Forwarder daemon and single-pass worker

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

LOG_FILE="$DATA_DIR/service.log"
SMS_STATE_FILE="$DATA_DIR/last_sms_id"
CALL_STATE_FILE="$DATA_DIR/last_call_id"
BATTERY_STATE_FILE="$DATA_DIR/last_battery_alert"
RING_PUSH_FILE="$DATA_DIR/last_ring_push"
SMS_LOCK_FILE="$DATA_DIR/sms.lock"
CALL_LOCK_FILE="$DATA_DIR/call.lock"
PID_FILE="$DATA_DIR/daemon.pid"
INOTIFY_PID_FILE="$DATA_DIR/inotify.pid"
CALL_WATCHER_PID_FILE="$DATA_DIR/call_watcher.pid"

load_config() {
  [ -f "$MODDIR/config.sh" ] && . "$MODDIR/config.sh"
  [ -f "$DATA_DIR/config.sh" ] && . "$DATA_DIR/config.sh"
}

log_msg() {
  local ts
  ts="$("$BB" date '+%Y-%m-%d %H:%M:%S')"
  printf '%s %s\n' "$ts" "$1" >> "$LOG_FILE"
  trim_log
}

trim_log() {
  local max_lines="${LOG_MAX_LINES:-500}"
  if [ -f "$LOG_FILE" ]; then
    local lines
    lines="$("$BB" wc -l < "$LOG_FILE" 2>/dev/null || echo 0)"
    if [ "$lines" -gt "$max_lines" ] 2>/dev/null; then
      "$BB" tail -n "$max_lines" "$LOG_FILE" > "${LOG_FILE}.tmp" && mv -f "${LOG_FILE}.tmp" "$LOG_FILE"
    fi
  fi
}

query_single_col() {
  local uri="$1"
  local id="$2"
  local col="$3"
  local raw
  raw="$(content query --uri "$uri" --projection "$col" --where "_id=$id" 2>/dev/null)"
  case "$raw" in
    "Row: 0 ${col}="*)
      printf '%s' "${raw#Row: 0 ${col}=}"
      ;;
    *)
      printf ''
      ;;
  esac
}

lookup_sim_name() {
  local sub_id="$1"
  [ -z "$sub_id" ] || [ "$sub_id" = "NULL" ] || [ "$sub_id" = "-1" ] && return
  local raw
  raw="$(content query --uri content://telephony/siminfo --projection display_name --where "_id=$sub_id" 2>/dev/null)"
  case "$raw" in
    "Row: 0 display_name="*)
      local name="${raw#Row: 0 display_name=}"
      [ "$name" != "NULL" ] && printf '%s' "$name"
      ;;
  esac
}

get_max_id() {
  local uri="$1"
  local out
  out="$(content query --uri "$uri" --projection _id --sort "_id DESC" 2>/dev/null | "$BB" head -n 1)"
  case "$out" in
    "Row: 0 _id="*)
      printf '%s' "${out#Row: 0 _id=}" | "$BB" tr -cd '0-9'
      ;;
    *)
      printf '0'
      ;;
  esac
}

init_state_if_needed() {
  if [ ! -f "$SMS_STATE_FILE" ]; then
    local max_sms
    max_sms="$(get_max_id content://sms/inbox)"
    [ -z "$max_sms" ] && max_sms=0
    echo "$max_sms" > "$SMS_STATE_FILE"
    log_msg "Initialized last_sms_id=$max_sms (existing SMS skipped)"
  fi

  if [ ! -f "$CALL_STATE_FILE" ]; then
    local max_call
    max_call="$(get_max_id content://call_log/calls)"
    [ -z "$max_call" ] && max_call=0
    echo "$max_call" > "$CALL_STATE_FILE"
    log_msg "Initialized last_call_id=$max_call (existing call logs skipped)"
  fi
}

check_sms_unlocked() {
  load_config
  init_state_if_needed

  local last_id
  last_id="$("$BB" tr -cd '0-9' < "$SMS_STATE_FILE" 2>/dev/null)"
  [ -z "$last_id" ] && last_id=0

  local ids
  ids="$(content query --uri content://sms/inbox --projection _id --where "_id > $last_id" --sort "_id ASC" 2>/dev/null \
    | "$BB" sed -n 's/^Row: [0-9][0-9]* _id=\([0-9][0-9]*\).*/\1/p')"

  [ -z "$ids" ] && return 0

  for id in $ids; do
    local addr body date_ms sub_id sim_name date_str full_body err
    addr="$(query_single_col content://sms/inbox "$id" address)"
    body="$(query_single_col content://sms/inbox "$id" body)"
    date_ms="$(query_single_col content://sms/inbox "$id" date | "$BB" tr -cd '0-9')"
    sub_id="$(query_single_col content://sms/inbox "$id" sub_id | "$BB" tr -cd '0-9-')"

    [ -z "$addr" ] && addr="未知号码"

    date_str=""
    if [ -n "$date_ms" ] && [ "${#date_ms}" -ge 10 ]; then
      local date_sec="${date_ms%???}"
      date_str="$("$BB" date -d "@$date_sec" '+%Y-%m-%d %H:%M:%S' 2>/dev/null)"
    fi

    sim_name="$(lookup_sim_name "$sub_id")"

    full_body="发件人: ${addr}
内容: ${body}"
    [ -n "$date_str" ] && full_body="${full_body}
时间: ${date_str}"
    [ -n "$sim_name" ] && full_body="${full_body}
卡槽: ${sim_name}"

    if err="$(sh "$MODDIR/send_bark.sh" "短信通知" "$full_body" 0 2>&1)"; then
      echo "$id" > "$SMS_STATE_FILE"
      log_msg "Forwarded SMS _id=$id from=$addr"
    else
      log_msg "Failed to forward SMS _id=$id from=$addr: $err"
      return 1
    fi
  done
}

run_once() {
  (
    "$BB" flock -n 9 || exit 0
    check_sms_unlocked
  ) 9>"$SMS_LOCK_FILE"
}

# Parse active phone slots from dumpsys telephony.registry:
# outputs lines of: <phone_id>|<call_state>|<incoming_number>
read_telephony_calls() {
  dumpsys telephony.registry 2>/dev/null | "$BB" awk '
    function flush_slot() {
      if (slot != "") {
        printf "%s|%s|%s\n", slot, state, num
      }
    }
    /Phone Id=/ {
      flush_slot()
      slot = $0
      sub(/.*Phone Id=/, "", slot)
      sub(/[^0-9].*/, "", slot)
      state = "0"
      num = ""
      next
    }
    /mCallState=/ {
      state = $0
      sub(/.*mCallState=/, "", state)
      sub(/[^0-9].*/, "", state)
      next
    }
    /mCallIncomingNumber=/ {
      num = $0
      sub(/.*mCallIncomingNumber=/, "", num)
      gsub(/\r/, "", num)
      gsub(/^[ \t]+|[ \t]+$/, "", num)
      next
    }
    END { flush_slot() }
  '
}

call_watcher_loop() {
  log_msg "Call watcher started (pid=$$)"
  while true; do
    if [ -f "$MODDIR/disable" ] || [ -f "$MODDIR/remove" ] || [ ! -d "$MODDIR" ]; then
      exit 0
    fi
    load_config

    local lines
    lines="$(read_telephony_calls)"
    if [ -n "$lines" ]; then
      local IFS_BAK="$IFS"
      IFS='
'
      for entry in $lines; do
        IFS="$IFS_BAK"
        local slot="${entry%%|*}"
        local rest="${entry#*|}"
        local state="${rest%%|*}"
        local number="${rest#*|}"
        local slot_file="$DATA_DIR/.slot_${slot}_state"
        local prev_state="0"
        [ -f "$slot_file" ] && prev_state="$(cat "$slot_file" 2>/dev/null)"

        if [ "$state" = "1" ] && [ "$prev_state" != "1" ]; then
          # Wait briefly if incoming number is not populated yet
          if [ -z "$number" ]; then
            "$BB" sleep 1
            local retry_line
            retry_line="$(read_telephony_calls | "$BB" grep "^${slot}|" | "$BB" head -n 1)"
            if [ -n "$retry_line" ]; then
              local r2="${retry_line#*|}"
              number="${r2#*|}"
            fi
          fi

          local disp_num="$number"
          [ -z "$disp_num" ] && disp_num="未知号码"
          local now_epoch now_str sim_idx call_body err
          now_epoch="$("$BB" date '+%s')"
          now_str="$("$BB" date '+%Y-%m-%d %H:%M:%S')"
          sim_idx=$((slot + 1))

          call_body="来电号码: ${disp_num}
状态: 来电响铃 (SIM${sim_idx})
时间: ${now_str}"

          echo "${now_epoch}|${number}" > "$RING_PUSH_FILE"
          echo "1" > "$slot_file"

          if err="$(sh "$MODDIR/send_bark.sh" "来电通知" "$call_body" 1 2>&1)"; then
            log_msg "Forwarded incoming call (ringing) slot=$slot number=$disp_num"
          else
            log_msg "Failed to forward incoming call slot=$slot number=$disp_num: $err"
          fi
        elif [ "$state" != "1" ] && [ "$prev_state" = "1" ]; then
          echo "$state" > "$slot_file"
        fi
      done
      IFS="$IFS_BAK"
    fi

    "$BB" sleep "${CALL_POLL_INTERVAL:-2}"
  done
}

# Catch ultra-short missed calls (< CALL_POLL_INTERVAL) via call_log without duplicating already-pushed rings
check_missed_calls() {
  (
    "$BB" flock -n 9 || exit 0
    load_config
    init_state_if_needed

    local last_id
    last_id="$("$BB" tr -cd '0-9' < "$CALL_STATE_FILE" 2>/dev/null)"
    [ -z "$last_id" ] && last_id=0

    local ids
    ids="$(content query --uri content://call_log/calls --projection _id --where "_id > $last_id" --sort "_id ASC" 2>/dev/null \
      | "$BB" sed -n 's/^Row: [0-9][0-9]* _id=\([0-9][0-9]*\).*/\1/p')"
    [ -z "$ids" ] && exit 0

    local last_ring_epoch=0
    local last_ring_num=""
    if [ -f "$RING_PUSH_FILE" ]; then
      local rp
      rp="$(cat "$RING_PUSH_FILE" 2>/dev/null)"
      last_ring_epoch="${rp%%|*}"
      last_ring_num="${rp#*|}"
    fi

    for id in $ids; do
      local ctype number date_ms
      ctype="$(query_single_col content://call_log/calls "$id" type | "$BB" tr -cd '0-9')"
      number="$(query_single_col content://call_log/calls "$id" number)"
      date_ms="$(query_single_col content://call_log/calls "$id" date | "$BB" tr -cd '0-9')"

      # Only incoming (1) or missed (3) calls; ignore outgoing (2)
      if [ "$ctype" != "1" ] && [ "$ctype" != "3" ]; then
        echo "$id" > "$CALL_STATE_FILE"
        continue
      fi

      local now_epoch diff
      now_epoch="$("$BB" date '+%s')"
      diff=$((now_epoch - last_ring_epoch))
      if [ "$diff" -ge 0 ] && [ "$diff" -le 90 ]; then
        if [ "$number" = "$last_ring_num" ] || [ -z "$last_ring_num" ]; then
          echo "$id" > "$CALL_STATE_FILE"
          continue
        fi
      fi

      local disp_num="$number"
      [ -z "$disp_num" ] && disp_num="未知号码"
      local date_str=""
      if [ -n "$date_ms" ] && [ "${#date_ms}" -ge 10 ]; then
        local date_sec="${date_ms%???}"
        date_str="$("$BB" date -d "@$date_sec" '+%Y-%m-%d %H:%M:%S' 2>/dev/null)"
      fi
      local status_label="来电"
      [ "$ctype" = "3" ] && status_label="未接来电"

      local call_body="来电号码: ${disp_num}
状态: ${status_label}"
      [ -n "$date_str" ] && call_body="${call_body}
时间: ${date_str}"

      local err
      if err="$(sh "$MODDIR/send_bark.sh" "来电通知" "$call_body" 1 2>&1)"; then
        echo "$id" > "$CALL_STATE_FILE"
        log_msg "Forwarded call_log _id=$id type=$ctype number=$disp_num"
      else
        log_msg "Failed to forward call_log _id=$id number=$disp_num: $err"
        exit 1
      fi
    done
  ) 9>"$CALL_LOCK_FILE"
}

# Read battery level (0-100) and charging flag (1=charging/full, 0=discharging)
read_battery_info() {
  local cap="" st=""
  if [ -r /sys/class/power_supply/battery/capacity ]; then
    cap="$("$BB" tr -cd '0-9' < /sys/class/power_supply/battery/capacity 2>/dev/null)"
    st="$(cat /sys/class/power_supply/battery/status 2>/dev/null)"
  fi
  if [ -z "$cap" ]; then
    local dump
    dump="$(dumpsys battery 2>/dev/null)"
    cap="$(printf '%s\n' "$dump" | "$BB" awk -F': ' '/level:/ {gsub(/[^0-9]/,"",$2); print $2; exit}')"
    st="$(printf '%s\n' "$dump" | "$BB" awk -F': ' '/status:/ {gsub(/[^0-9]/,"",$2); print $2; exit}')"
  fi
  [ -z "$cap" ] && return 1
  local chg=0
  case "$st" in
    Charging|Full|2|5) chg=1 ;;
  esac
  printf '%s|%s' "$cap" "$chg"
}

check_battery() {
  load_config
  local thresholds="${BATTERY_THRESHOLDS:-30 20 10}"
  [ -z "$thresholds" ] && return 0

  local info
  info="$(read_battery_info)" || return 0
  local level="${info%%|*}"
  local charging="${info#*|}"

  local last_alert=100
  if [ -f "$BATTERY_STATE_FILE" ]; then
    last_alert="$("$BB" tr -cd '0-9' < "$BATTERY_STATE_FILE" 2>/dev/null)"
    [ -z "$last_alert" ] && last_alert=100
  fi

  # Reset triggered thresholds when charging or battery recovers >= 5% above a threshold
  local reset_target="$last_alert"
  for t in $thresholds; do
    if [ "$charging" = "1" ] && [ "$level" -gt "$t" ] && [ "$reset_target" -le "$t" ]; then
      reset_target=$((t + 1))
    elif [ "$level" -ge $((t + 5)) ] && [ "$reset_target" -le "$t" ]; then
      reset_target=$((t + 1))
    fi
  done
  if [ "$reset_target" -gt "$last_alert" ]; then
    # If above highest threshold, reset cleanly to 100
    local max_t=0
    for t in $thresholds; do
      [ "$t" -gt "$max_t" ] && max_t="$t"
    done
    [ "$reset_target" -gt "$max_t" ] && reset_target=100
    echo "$reset_target" > "$BATTERY_STATE_FILE"
    last_alert="$reset_target"
  fi

  # Do not send low-battery alerts while charging
  [ "$charging" = "1" ] && return 0

  # Find lowest (most urgent) threshold currently reached
  local hit=""
  for t in $thresholds; do
    if [ "$level" -le "$t" ]; then
      if [ -z "$hit" ] || [ "$t" -lt "$hit" ]; then
        hit="$t"
      fi
    fi
  done

  [ -z "$hit" ] && return 0
  [ "$hit" -ge "$last_alert" ] && return 0

  local body err
  body="当前电量: ${level}%"

  if err="$(sh "$MODDIR/send_bark.sh" "电量提醒" "$body" 0 2>&1)"; then
    echo "$hit" > "$BATTERY_STATE_FILE"
    log_msg "Forwarded low battery alert level=${level}% threshold=${hit}%"
  else
    log_msg "Failed to forward low battery alert level=${level}%: $err"
  fi
}

is_pid_match() {
  local pid="$1"
  local pat1="$2"
  local pat2="$3"
  [ -n "$pid" ] || return 1
  case "$pid" in
    *[!0-9]*) return 1 ;;
  esac
  [ -r "/proc/$pid/cmdline" ] || return 1
  local cmdline
  cmdline="$(tr '\000' ' ' < "/proc/$pid/cmdline" 2>/dev/null)"
  [ -n "$cmdline" ] || return 1
  case "$cmdline" in
    *"$pat1"*)
      if [ -n "$pat2" ]; then
        case "$cmdline" in
          *"$pat2"*) return 0 ;;
          *) return 1 ;;
        esac
      fi
      return 0
      ;;
    *) return 1 ;;
  esac
}

stop_helpers() {
  if [ -f "$INOTIFY_PID_FILE" ]; then
    local ipid
    ipid="$(cat "$INOTIFY_PID_FILE" 2>/dev/null)"
    if is_pid_match "$ipid" "inotifyd" "inotify_handler.sh"; then
      kill "$ipid" 2>/dev/null
    fi
    rm -f "$INOTIFY_PID_FILE"
  fi
  if [ -f "$CALL_WATCHER_PID_FILE" ]; then
    local cpid
    cpid="$(cat "$CALL_WATCHER_PID_FILE" 2>/dev/null)"
    if is_pid_match "$cpid" "sms_forwarder.sh" "--call-watcher"; then
      kill "$cpid" 2>/dev/null
    fi
    rm -f "$CALL_WATCHER_PID_FILE"
  fi
}

start_inotify() {
  if [ -f "$INOTIFY_PID_FILE" ]; then
    local ipid
    ipid="$(cat "$INOTIFY_PID_FILE" 2>/dev/null)"
    if is_pid_match "$ipid" "inotifyd" "inotify_handler.sh"; then
      kill "$ipid" 2>/dev/null
    fi
    rm -f "$INOTIFY_PID_FILE"
  fi
  [ "${USE_INOTIFY:-1}" != "1" ] && return

  local db_dir=""
  if [ -d "/data/user_de/0/com.android.providers.telephony/databases" ]; then
    db_dir="/data/user_de/0/com.android.providers.telephony/databases"
  elif [ -d "/data/data/com.android.providers.telephony/databases" ]; then
    db_dir="/data/data/com.android.providers.telephony/databases"
  fi

  if [ -n "$db_dir" ]; then
    "$BB" inotifyd "$MODDIR/inotify_handler.sh" "${db_dir}:cw" >/dev/null 2>&1 &
    echo "$!" > "$INOTIFY_PID_FILE"
    log_msg "Started inotifyd on $db_dir (pid=$!)"
  else
    log_msg "SMS database dir not found; using polling only"
  fi
}

start_call_watcher() {
  if [ -f "$CALL_WATCHER_PID_FILE" ]; then
    local cpid
    cpid="$(cat "$CALL_WATCHER_PID_FILE" 2>/dev/null)"
    if is_pid_match "$cpid" "sms_forwarder.sh" "--call-watcher"; then
      return
    fi
    rm -f "$CALL_WATCHER_PID_FILE"
  fi
  sh "$MODDIR/sms_forwarder.sh" --call-watcher >/dev/null 2>&1 &
  echo "$!" > "$CALL_WATCHER_PID_FILE"
}

run_daemon() {
  if [ -f "$PID_FILE" ]; then
    local old_pid
    old_pid="$(cat "$PID_FILE" 2>/dev/null)"
    if [ "$old_pid" != "$$" ] && is_pid_match "$old_pid" "sms_forwarder.sh" "--daemon"; then
      exit 0
    fi
    rm -f "$PID_FILE"
  fi
  echo "$$" > "$PID_FILE"
  trap 'stop_helpers; rm -f "$PID_FILE"; exit 0' EXIT INT TERM

  load_config
  log_msg "Daemon starting (pid=$$)..."

  local waited=0
  while [ "$(getprop sys.boot_completed)" != "1" ] && [ "$waited" -lt 120 ]; do
    "$BB" sleep 2
    waited=$((waited + 2))
  done

  waited=0
  while ! content query --uri content://sms/inbox --projection _id >/dev/null 2>&1; do
    [ "$waited" -ge 120 ] && break
    "$BB" sleep 2
    waited=$((waited + 2))
  done

  init_state_if_needed
  start_inotify
  start_call_watcher

  log_msg "Daemon ready (poll=${POLL_INTERVAL:-15}s, call_poll=${CALL_POLL_INTERVAL:-2}s, inotify=${USE_INOTIFY:-1})"

  while true; do
    if [ -f "$MODDIR/disable" ] || [ -f "$MODDIR/remove" ] || [ ! -d "$MODDIR" ]; then
      log_msg "Module disabled or removed; exiting daemon"
      exit 0
    fi

    run_once
    check_missed_calls
    check_battery
    load_config

    if [ "${USE_INOTIFY:-1}" = "1" ]; then
      local ipid=""
      [ -f "$INOTIFY_PID_FILE" ] && ipid="$(cat "$INOTIFY_PID_FILE" 2>/dev/null)"
      if ! is_pid_match "$ipid" "inotifyd" "inotify_handler.sh"; then
        start_inotify
      fi
    fi

    start_call_watcher
    "$BB" sleep "${POLL_INTERVAL:-15}"
  done
}

case "$1" in
  --once)
    run_once
    ;;
  --call-watcher)
    call_watcher_loop
    ;;
  --daemon)
    run_daemon
    ;;
  *)
    echo "Usage: $0 [--daemon|--once|--call-watcher]" >&2
    exit 1
    ;;
esac
