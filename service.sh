#!/system/bin/sh
# Root2Privacy daemon - three layers for the camera, two for the mic.
#   Layer 1 (app):    camera/mic runtime permissions revoked by default.
#   Layer 2 (system): Android sensor-privacy toggles (camera/mic access).
#   Layer 3 (kernel): SELinux deny on the camera HAL (camera only - a deny
#                     on the audio HAL could cut call audio, so the mic
#                     relies on layers 1+2, which apps cannot bypass).
# A layer opens only while an app that declares the sensor is in the
# foreground (or within TIMEOUT seconds after leaving it) and closes
# again automatically. Grants follow the same lifecycle.
# Universal build: works on KernelSU (ksud sepolicy) and Magisk
# (magiskpolicy), and discovers the vendor camera-provider service
# instead of assuming a Samsung name.

MODDIR=${0%/*}
BASE=/data/adb/root2privacy
KSUD=/data/adb/ksu/bin/ksud
mkdir -p "$BASE"
CONFIG="$BASE/config"
STATE="$BASE/lastfg"
LOGF="$BASE/root2privacy.log"
PIDF="$BASE/daemon.pid"

if [ ! -f "$CONFIG" ]; then
  cat > "$CONFIG" <<'EOF'
TIMEOUT=300
POLL=15
EXCLUDE=
EOF
fi
. "$CONFIG"
[ -z "$TIMEOUT" ] && TIMEOUT=300
[ -z "$POLL" ] && POLL=15

if [ -f "$PIDF" ] && kill -0 "$(cat "$PIDF" 2>/dev/null)" 2>/dev/null; then
  exit 0
fi
echo $$ > "$PIDF"
touch "$STATE"

log() { echo "$(date '+%F %T') $*" >> "$LOGF"; }

i=0
while [ "$(getprop sys.boot_completed)" != "1" ] && [ $i -lt 60 ]; do
  sleep 5; i=$((i+1))
done

PERMS="android.permission.CAMERA android.permission.RECORD_AUDIO"
CAMPERMS="{ getattr ioctl lock map open read write append }"

# --- SELinux live patch: KernelSU or Magisk, whichever is present ---
sepol_patch() {
  if [ -x "$KSUD" ]; then
    $KSUD sepolicy patch "$1" >/dev/null 2>&1
  elif command -v magiskpolicy >/dev/null 2>&1; then
    magiskpolicy --live "$1" >/dev/null 2>&1
  fi
}

# --- Camera provider restart: discover the vendor service name ---
restart_cam_provider() {
  names=$(getprop 2>/dev/null | sed -n 's/^\[init\.svc\.\(.*camera[^]]*\)\]:.*/\1/p')
  names="$names sec-camera-provider android.hardware.camera.provider@2.4-service android.hardware.camera.provider@2.5-service android.hardware.camera.provider@2.6-service android.hardware.camera.provider@2.7-service"
  for svc in $names; do
    if [ -n "$(getprop "init.svc.$svc" 2>/dev/null)" ]; then
      setprop ctl.restart "$svc" >/dev/null 2>&1
    fi
  done
}

DIALER=$(cmd telecom get-default-dialer 2>/dev/null | tr -d '\r\n ')
HARD_EXCLUDE="com.android.incallui com.android.systemui $DIALER"

is_excluded() {
  case " $HARD_EXCLUDE $EXCLUDE " in
    *" $1 "*) return 0 ;;
  esac
  return 1
}

granted_list() {
  dumpsys package packages 2>/dev/null | awk '
    /^  Package \[/ {
      line=$0; sub(/.*Package \[/, "", line); sub(/\].*/, "", line); pkg=line
    }
    /android\.permission\.CAMERA: granted=true/ { print pkg, "android.permission.CAMERA" }
    /android\.permission\.RECORD_AUDIO: granted=true/ { print pkg, "android.permission.RECORD_AUDIO" }
  '
}

declares() { # pkg perm - true if the app declares the permission at all
  dumpsys package "$1" 2>/dev/null | grep -q "$2"
}

revoke_pkg() {
  for p in $PERMS; do
    pm revoke "$1" "$p" >/dev/null 2>&1
    pm clear-permission-flags "$1" "$p" user-set user-fixed >/dev/null 2>&1
  done
  log "REVOKED $1"
}

get_fg() {
  fg=$(dumpsys activity activities 2>/dev/null | grep -m 1 'topResumedActivity' \
    | sed -n 's/.* u0 \([a-zA-Z0-9_][a-zA-Z0-9_.]*\)\/.*/\1/p')
  if [ -z "$fg" ]; then
    fg=$(dumpsys window 2>/dev/null | grep -m 1 'mCurrentFocus' \
      | sed -n 's/.* u0 \([a-zA-Z0-9_][a-zA-Z0-9_.]*\)\/.*/\1/p')
  fi
  echo "$fg"
}

set_fg_time() {
  grep -v "^$1 " "$STATE" > "$STATE.tmp" 2>/dev/null
  echo "$1 $2" >> "$STATE.tmp"
  mv "$STATE.tmp" "$STATE"
}

fg_time() {
  awk -v k="$1" '$1==k {print $2}' "$STATE" | tail -n 1
}

in_call() {
  dumpsys telecom 2>/dev/null | grep -qE 'mIsInCall=true|isInCall=true|InCall.*true'
}

cam_state() { cat "$BASE/state.camera" 2>/dev/null; }
mic_state() { cat "$BASE/state.mic" 2>/dev/null; }

block_camera() {
  cmd sensor_privacy enable 0 camera >/dev/null 2>&1
  sepol_patch "deny hal_camera_default video_device chr_file $CAMPERMS"
  restart_cam_provider
  echo blocked > "$BASE/state.camera"
  log "CAMERA BLOCKED (system + kernel)"
}

open_camera() {
  sepol_patch "allow hal_camera_default video_device chr_file $CAMPERMS"
  restart_cam_provider
  cmd sensor_privacy disable 0 camera >/dev/null 2>&1
  echo open > "$BASE/state.camera"
  log "CAMERA OPEN (fg app needs it)"
}

block_mic() {
  cmd sensor_privacy enable 0 microphone >/dev/null 2>&1
  echo blocked > "$BASE/state.mic"
  log "MIC BLOCKED (system)"
}

open_mic() {
  cmd sensor_privacy disable 0 microphone >/dev/null 2>&1
  echo open > "$BASE/state.mic"
  log "MIC OPEN (fg app needs it)"
}

# ---- initial state: everything blocked, every grant revoked ----
granted_list | cut -d' ' -f1 | sort -u | while read -r pkg; do
  [ -n "$pkg" ] || continue
  is_excluded "$pkg" || revoke_pkg "$pkg"
done
block_camera
block_mic
log "STARTED v1 timeout=${TIMEOUT}s poll=${POLL}s dialer=$DIALER"

while true; do
  now=$(date +%s)
  fg=$(get_fg)
  [ -n "$fg" ] && set_fg_time "$fg" "$now"

  LIST=$(granted_list)

  if [ -f "$BASE/revoke-now" ]; then
    rm -f "$BASE/revoke-now"
    echo "$LIST" | cut -d' ' -f1 | sort -u | while read -r pkg; do
      [ -n "$pkg" ] || continue
      [ "$pkg" = "$fg" ] && continue
      is_excluded "$pkg" || revoke_pkg "$pkg"
    done
    log "MANUAL SWEEP DONE"
    LIST=$(granted_list)
  fi

  # layer 1: revoke grants whose app left the foreground TIMEOUT ago
  echo "$LIST" | cut -d' ' -f1 | sort -u | while read -r pkg; do
    [ -n "$pkg" ] || continue
    [ "$pkg" = "$fg" ] && continue
    is_excluded "$pkg" && continue
    last=$(fg_time "$pkg")
    [ -z "$last" ] && last=0
    if [ $((now - last)) -ge "$TIMEOUT" ]; then
      revoke_pkg "$pkg"
    fi
  done

  # who is using each sensor right now (or within the grace window)
  using_cam=0
  using_mic=0
  if [ -n "$fg" ]; then
    declares "$fg" "android.permission.CAMERA" && using_cam=1
    declares "$fg" "android.permission.RECORD_AUDIO" && using_mic=1
  fi
  if in_call; then using_mic=1; fi
  for pair in cam:android.permission.CAMERA mic:android.permission.RECORD_AUDIO; do
    sensor=${pair%%:*}
    perm=${pair##*:}
    echo "$LIST" | awk -v p="$perm" '$2==p {print $1}' | while read -r pkg; do
      [ -n "$pkg" ] || continue
      last=$(fg_time "$pkg")
      [ -z "$last" ] && last=0
      if [ "$pkg" = "$fg" ] || [ $((now - last)) -lt "$TIMEOUT" ]; then
        echo 1 > "$BASE/using.$sensor"
      fi
    done
    if [ -f "$BASE/using.$sensor" ]; then
      rm -f "$BASE/using.$sensor"
      if [ "$sensor" = "cam" ]; then using_cam=1; else using_mic=1; fi
    fi
  done

  # layers 2+3 transitions
  if [ $using_cam -eq 1 ] && [ "$(cam_state)" != "open" ]; then open_camera; fi
  if [ $using_cam -eq 0 ] && [ "$(cam_state)" != "blocked" ]; then block_camera; fi
  if [ $using_mic -eq 1 ] && [ "$(mic_state)" != "open" ]; then open_mic; fi
  if [ $using_mic -eq 0 ] && [ "$(mic_state)" != "blocked" ]; then block_mic; fi

  sleep "$POLL"
done
