#!/system/bin/sh
# Root2Privacy daemon v2 - "the Bunker".
#
# Chosen protections stay BLOCKED by default and open only while you are
# using an app that needs them; TIMEOUT seconds after you leave the app,
# everything closes again. Layers, per protection:
#   Camera:     permission + sensor-privacy + SELinux deny on the camera HAL
#   Microphone: permission + sensor-privacy (no kernel deny on purpose:
#               the audio HAL path is shared with voice-call audio)
#   Location:   permission + the system location toggle
#   Network:    per-app firewall rules (iptables owner match, all traffic)
#   Everything else (sensors, notifications, storage, contacts, calendar,
#   SMS, phone, Bluetooth): runtime permissions on the same lifecycle.
# Scope: every app (minus exclusions), or only the apps in BUNKER_APPS.

MODDIR=${0%/*}
BASE=/data/adb/root2privacy
KSUD=/data/adb/ksu/bin/ksud
mkdir -p "$BASE"
CONFIG="$BASE/config"
STATE="$BASE/lastfg"
LOGF="$BASE/root2privacy.log"
PIDF="$BASE/daemon.pid"

# defaults (also used for keys missing from older configs)
TIMEOUT=300
POLL=5
KERNEL_DELAY=60
EXCLUDE=
BLOCK_CAMERA=1
BLOCK_MIC=1
BLOCK_LOCATION=0
BLOCK_SENSORS=0
BLOCK_NOTIFICATIONS=0
BLOCK_STORAGE=0
BLOCK_CONTACTS=0
BLOCK_CALENDAR=0
BLOCK_SMS=0
BLOCK_PHONE=0
BLOCK_BLUETOOTH=0
BLOCK_NETWORK=0
SCOPE=all
BUNKER_APPS=
SYSTEM_APPS=safe
CLEAN_BLOAT=manual

if [ ! -f "$CONFIG" ]; then
  cat > "$CONFIG" <<'EOF'
TIMEOUT=300
POLL=5
KERNEL_DELAY=60
EXCLUDE=
BLOCK_CAMERA=1
BLOCK_MIC=1
BLOCK_LOCATION=0
BLOCK_SENSORS=0
BLOCK_NOTIFICATIONS=0
BLOCK_STORAGE=0
BLOCK_CONTACTS=0
BLOCK_CALENDAR=0
BLOCK_SMS=0
BLOCK_PHONE=0
BLOCK_BLUETOOTH=0
BLOCK_NETWORK=0
SCOPE=all
BUNKER_APPS=
SYSTEM_APPS=safe
CLEAN_BLOAT=manual
EOF
fi
. "$CONFIG"
[ -z "$TIMEOUT" ] && TIMEOUT=300
[ -z "$POLL" ] && POLL=5
[ -z "$KERNEL_DELAY" ] && KERNEL_DELAY=60
[ -z "$SYSTEM_APPS" ] && SYSTEM_APPS=safe
[ -z "$CLEAN_BLOAT" ] && CLEAN_BLOAT=manual
# CLEAN_BLOAT modes: off | manual (only when you run it) | auto
# (standard list at every boot - recommended) | full (auto + the
# aggressive list; some apps, e.g. Facebook, stop working).
# Legacy values: 1 = auto, 0 = manual.
[ "$CLEAN_BLOAT" = "1" ] && CLEAN_BLOAT=auto
[ "$CLEAN_BLOAT" = "0" ] && CLEAN_BLOAT=manual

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

# ---- protected permission set, built from the enabled categories ----
PROTECTED_PERMS=""
ENABLED=""
add_perms() { for p in "$@"; do PROTECTED_PERMS="$PROTECTED_PERMS $p"; done; }
if [ "$BLOCK_CAMERA" = "1" ]; then ENABLED="$ENABLED camera"; add_perms android.permission.CAMERA; fi
if [ "$BLOCK_MIC" = "1" ]; then ENABLED="$ENABLED mic"; add_perms android.permission.RECORD_AUDIO; fi
if [ "$BLOCK_LOCATION" = "1" ]; then ENABLED="$ENABLED location"; add_perms android.permission.ACCESS_FINE_LOCATION android.permission.ACCESS_COARSE_LOCATION android.permission.ACCESS_BACKGROUND_LOCATION; fi
if [ "$BLOCK_SENSORS" = "1" ]; then ENABLED="$ENABLED sensors"; add_perms android.permission.BODY_SENSORS android.permission.BODY_SENSORS_BACKGROUND; fi
if [ "$BLOCK_NOTIFICATIONS" = "1" ]; then ENABLED="$ENABLED notifications"; add_perms android.permission.POST_NOTIFICATIONS; fi
if [ "$BLOCK_STORAGE" = "1" ]; then ENABLED="$ENABLED storage"; add_perms android.permission.READ_MEDIA_IMAGES android.permission.READ_MEDIA_VIDEO android.permission.READ_MEDIA_AUDIO android.permission.READ_EXTERNAL_STORAGE; fi
if [ "$BLOCK_CONTACTS" = "1" ]; then ENABLED="$ENABLED contacts"; add_perms android.permission.READ_CONTACTS android.permission.WRITE_CONTACTS android.permission.GET_ACCOUNTS; fi
if [ "$BLOCK_CALENDAR" = "1" ]; then ENABLED="$ENABLED calendar"; add_perms android.permission.READ_CALENDAR android.permission.WRITE_CALENDAR; fi
if [ "$BLOCK_SMS" = "1" ]; then ENABLED="$ENABLED sms"; add_perms android.permission.READ_SMS android.permission.SEND_SMS android.permission.RECEIVE_SMS; fi
if [ "$BLOCK_PHONE" = "1" ]; then ENABLED="$ENABLED phone"; add_perms android.permission.READ_PHONE_STATE android.permission.READ_PHONE_NUMBERS android.permission.CALL_PHONE android.permission.READ_CALL_LOG; fi
if [ "$BLOCK_BLUETOOTH" = "1" ]; then ENABLED="$ENABLED bluetooth"; add_perms android.permission.BLUETOOTH_CONNECT android.permission.BLUETOOTH_SCAN android.permission.BLUETOOTH_ADVERTISE; fi
if [ "$BLOCK_NETWORK" = "1" ]; then ENABLED="$ENABLED network"; fi
PROTECTED_PERMS=$(echo $PROTECTED_PERMS)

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
HARD_EXCLUDE="com.android.incallui com.android.systemui com.google.android.permissioncontroller me.weishu.kernelsu com.topjohnwu.magisk $DIALER"

is_excluded() {
  case " $HARD_EXCLUDE $EXCLUDE " in
    *" $1 "*) return 0 ;;
  esac
  return 1
}

# ---- system apps ----
# SYSTEM_APPS=off  : system apps are never touched.
# SYSTEM_APPS=safe : only the system apps in SAFE_SYSTEM below join the
#                    bunker - vendor cameras, voice assistants and other
#                    consumer apps whose runtime permissions can be
#                    revoked without breaking any phone function.
# SYSTEM_APPS=all  : every system app joins, except HARD_EXCLUDE and the
#                    DANGER_SYSTEM core (telephony, providers, settings,
#                    Google services...) whose permissions keep the
#                    phone itself working.
SYSTEM_PKGS_FILE="$BASE/system-pkgs.txt"
pm list packages -s 2>/dev/null | sed 's/^package://' > "$SYSTEM_PKGS_FILE"

SAFE_SYSTEM="com.sec.android.app.camera com.google.android.GoogleCamera com.android.camera com.android.camera2 com.xiaomi.camera com.miui.camera com.oneplus.camera com.oppo.camera com.motorola.camera com.motorola.camera2 com.motorola.camera3 com.sonyericsson.android.camera com.huawei.camera com.lge.camera com.sec.android.app.voicenote com.samsung.android.bixby.agent com.samsung.android.bixby.wakeup com.samsung.android.voicewakeup com.google.android.youtube com.google.android.apps.youtube.music com.google.android.apps.meetings com.google.android.apps.tachyon com.google.android.apps.photos com.samsung.android.app.spage com.samsung.android.voc com.sec.android.gallery3d com.samsung.android.gallery com.google.android.apps.nbu.files com.sec.android.app.myfiles com.google.android.apps.maps com.sec.android.app.sbrowser com.android.chrome"

DANGER_SYSTEM="com.android.phone com.android.server.telecom com.android.providers.telephony com.android.providers.contacts com.android.providers.calendar com.android.providers.media com.android.providers.media.module com.android.providers.settings com.android.providers.downloads com.android.providers.userdictionary com.google.android.gms com.google.android.gsf com.android.settings com.android.packageinstaller com.google.android.packageinstaller com.android.permissioncontroller com.google.android.permissioncontroller com.android.networkstack com.android.bluetooth com.android.nfc com.samsung.android.providers.contacts com.samsung.android.providers.calendar com.sec.android.provider.badge com.samsung.android.telephonyui com.android.providers.blockednumber"

is_system() { grep -qx "$1" "$SYSTEM_PKGS_FILE" 2>/dev/null; }
is_safe_system() {
  case " $SAFE_SYSTEM " in *" $1 "*) return 0 ;; esac
  return 1
}
is_danger_system() {
  case " $DANGER_SYSTEM " in *" $1 "*) return 0 ;; esac
  return 1
}

in_scope() {
  is_excluded "$1" && return 1
  if is_system "$1"; then
    case "$SYSTEM_APPS" in
      off) return 1 ;;
      safe) is_safe_system "$1" || return 1 ;;
      all) is_danger_system "$1" && return 1 ;;
      *) return 1 ;;
    esac
  fi
  if [ "$SCOPE" = "list" ]; then
    case " $BUNKER_APPS " in
      *" $1 "*) return 0 ;;
      *) return 1 ;;
    esac
  fi
  return 0
}

# ---- spyware / ads / tracker cleaner ----
# Disables (never uninstalls) the packages in bloat-list.txt that are
# installed on this device, and records them so `root2privacy
# restore-bloat` can undo everything. In FULL mode the aggressive
# bloat-list-full.txt is applied on top (real apps - Facebook and
# friends stop working). A user's own lists at $BASE win over the
# shipped ones.
clean_bloat() { # $1 = standard | full
  rec="$BASE/bloat-disabled.txt"
  touch "$rec"
  disabled_now=$(pm list packages -d 2>/dev/null | sed 's/^package://' | tr '\n' ' ')
  lists="bloat-list.txt"
  [ "$1" = "full" ] && lists="bloat-list.txt bloat-list-full.txt"
  for name in $lists; do
    blist="$BASE/$name"
    [ -f "$blist" ] || blist="$MODDIR/$name"
    [ -f "$blist" ] || continue
    for pkg in $(sed 's/#.*//' "$blist" | tr -d '\r'); do
      [ -n "$pkg" ] || continue
      pm path "$pkg" >/dev/null 2>&1 || continue
      case " $disabled_now " in
        *" $pkg "*)
          grep -qx "$pkg" "$rec" || echo "$pkg" >> "$rec"
          continue ;;
      esac
      if pm disable-user --user 0 "$pkg" >/dev/null 2>&1; then
        grep -qx "$pkg" "$rec" || echo "$pkg" >> "$rec"
        log "BLOAT DISABLED $pkg"
      fi
    done
  done
}

granted_list() {
  dumpsys package packages 2>/dev/null | awk -v perms="$PROTECTED_PERMS" '
    /^  Package \[/ {
      line=$0; sub(/.*Package \[/, "", line); sub(/\].*/, "", line); pkg=line
    }
    /: granted=true/ {
      line=$0; sub(/: granted=true.*/, "", line); gsub(/^[ \t]+/, "", line)
      if (index(" " perms " ", " " line " ") > 0) print pkg, line
    }
  '
}

declares() { # pkg perm - true if the app declares the permission at all
  dumpsys package "$1" 2>/dev/null | grep -q "$2"
}

revoke_held() { # pkg, then the perms it actually holds
  pkg=$1; shift
  for p in "$@"; do
    pm revoke "$pkg" "$p" >/dev/null 2>&1
    pm clear-permission-flags "$pkg" "$p" user-set user-fixed >/dev/null 2>&1
  done
  log "REVOKED $pkg ($*)"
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

app_in_use() { # pkg now - foreground, or left it less than TIMEOUT ago
  [ "$1" = "$FG_NOW" ] && return 0
  last=$(fg_time "$1")
  [ -z "$last" ] && last=0
  [ $((NOW - last)) -lt "$TIMEOUT" ]
}

cam_state() { cat "$BASE/state.camera" 2>/dev/null; }
mic_state() { cat "$BASE/state.mic" 2>/dev/null; }
loc_state() { cat "$BASE/state.location" 2>/dev/null; }

# Anti-flap guard for the hard layers: once opened, a layer stays open at
# least MIN_OPEN seconds. Apps (Samsung's camera above all) enumerate the
# hardware while they start; a close->restart->open flicker in that window
# crashes them ("There is no capability for : 20"). Permissions still
# revoke instantly - this only damps the system/kernel toggles.
MIN_OPEN=10
gate_block() { # sensor - 0 if enough time has passed since it opened
  o=$(cat "$BASE/opened.$1" 2>/dev/null); [ -z "$o" ] && o=0
  [ $((NOW - o)) -ge "$MIN_OPEN" ]
}

block_camera() {
  # full kernel block: sensor privacy + SELinux deny + provider restart
  cmd sensor_privacy enable 0 camera >/dev/null 2>&1
  sepol_patch "deny hal_camera_default video_device chr_file $CAMPERMS"
  restart_cam_provider
  echo blocked > "$BASE/state.camera"
  log "CAMERA BLOCKED (permission + system + kernel)"
}

block_camera_soft() {
  # instant close: apps are locked out NOW (permission + sensor privacy,
  # which cameraserver enforces for every client), but the provider is
  # left alive so reopening the camera is instant and crash-free. The
  # kernel deny lands after KERNEL_DELAY seconds of idle (block_camera).
  cmd sensor_privacy enable 0 camera >/dev/null 2>&1
  echo soft > "$BASE/state.camera"
  date +%s > "$BASE/soft.camera"
  log "CAMERA SOFT-BLOCKED (permission + system; kernel in ${KERNEL_DELAY}s if idle)"
}

open_camera() {
  if [ "$(cam_state)" = "blocked" ]; then
    # provider was restarted under the deny: lift it and restart so it
    # re-enumerates the hardware
    sepol_patch "allow hal_camera_default video_device chr_file $CAMPERMS"
    restart_cam_provider
  fi
  cmd sensor_privacy disable 0 camera >/dev/null 2>&1
  echo open > "$BASE/state.camera"
  date +%s > "$BASE/opened.cam"
  log "CAMERA OPEN (fg app needs it)"
}

block_mic() {
  cmd sensor_privacy enable 0 microphone >/dev/null 2>&1
  echo blocked > "$BASE/state.mic"
  log "MIC BLOCKED (permission + system)"
}

open_mic() {
  cmd sensor_privacy disable 0 microphone >/dev/null 2>&1
  echo open > "$BASE/state.mic"
  date +%s > "$BASE/opened.mic"
  log "MIC OPEN (fg app needs it)"
}

block_location() {
  cmd location set-location-enabled false >/dev/null 2>&1 || settings put secure location_mode 0 >/dev/null 2>&1
  echo blocked > "$BASE/state.location"
  log "LOCATION BLOCKED (permission + system toggle)"
}

open_location() {
  cmd location set-location-enabled true >/dev/null 2>&1 || settings put secure location_mode 3 >/dev/null 2>&1
  echo open > "$BASE/state.location"
  date +%s > "$BASE/opened.loc"
  log "LOCATION OPEN (fg app needs it)"
}

# ---- per-app network firewall (iptables owner match) ----
NETSTATE="$BASE/netblocked"
touch "$NETSTATE"
uid_of() { stat -c %u "/data/data/$1" 2>/dev/null; }
net_apply() {
  iptables -C OUTPUT -m owner --uid-owner "$1" -j DROP 2>/dev/null || \
    iptables -I OUTPUT -m owner --uid-owner "$1" -j DROP 2>/dev/null
  ip6tables -C OUTPUT -m owner --uid-owner "$1" -j DROP 2>/dev/null || \
    ip6tables -I OUTPUT -m owner --uid-owner "$1" -j DROP 2>/dev/null
}
net_lift() {
  iptables -D OUTPUT -m owner --uid-owner "$1" -j DROP 2>/dev/null
  ip6tables -D OUTPUT -m owner --uid-owner "$1" -j DROP 2>/dev/null
}
net_reconcile() {
  desired=""
  for d in /data/data/*; do
    pkg=${d##*/}
    case "$pkg" in *.*) ;; *) continue ;; esac
    in_scope "$pkg" || continue
    uid=$(uid_of "$pkg")
    [ -z "$uid" ] && continue
    [ "$uid" -lt 10000 ] 2>/dev/null && continue
    if app_in_use "$pkg"; then
      grep -qx "$uid" "$NETSTATE" && { net_lift "$uid"; log "NET OPEN $pkg (uid $uid)"; }
    else
      desired="$desired $uid"
      grep -qx "$uid" "$NETSTATE" || { net_apply "$uid"; log "NET BLOCKED $pkg (uid $uid)"; }
    fi
  done
  # lift rules whose app vanished from the desired set and is not in use
  for uid in $(cat "$NETSTATE"); do
    case " $desired " in *" $uid "*) ;; *) net_lift "$uid" ;; esac
  done
  echo $desired | tr ' ' '\n' | grep -v '^$' > "$NETSTATE.tmp" 2>/dev/null
  mv "$NETSTATE.tmp" "$NETSTATE"
}

# ---- initial state: everything blocked, every grant revoked ----
NOW=$(date +%s)
LIST=$(granted_list)
echo "$LIST" | cut -d' ' -f1 | sort -u | while read -r pkg; do
  [ -n "$pkg" ] || continue
  in_scope "$pkg" || continue
  held=$(echo "$LIST" | awk -v k="$pkg" '$1==k {print $2}' | sort -u)
  [ -n "$held" ] && revoke_held "$pkg" $held
done
[ "$BLOCK_CAMERA" = "1" ] && block_camera
[ "$BLOCK_MIC" = "1" ] && block_mic
[ "$BLOCK_LOCATION" = "1" ] && block_location
case "$CLEAN_BLOAT" in
  auto) clean_bloat standard ;;
  full) clean_bloat full ;;
esac
log "STARTED v3.0 timeout=${TIMEOUT}s poll=${POLL}s scope=$SCOPE system=$SYSTEM_APPS bloat=$CLEAN_BLOAT enabled:${ENABLED:-none} dialer=$DIALER"

while true; do
  NOW=$(date +%s)
  FG_NOW=$(get_fg)
  [ -n "$FG_NOW" ] && set_fg_time "$FG_NOW" "$NOW"

  LIST=$(granted_list)

  if [ -f "$BASE/revoke-now" ]; then
    rm -f "$BASE/revoke-now"
    echo "$LIST" | cut -d' ' -f1 | sort -u | while read -r pkg; do
      [ -n "$pkg" ] || continue
      [ "$pkg" = "$FG_NOW" ] && continue
      in_scope "$pkg" || continue
      held=$(echo "$LIST" | awk -v k="$pkg" '$1==k {print $2}' | sort -u)
      [ -n "$held" ] && revoke_held "$pkg" $held
    done
    log "MANUAL SWEEP DONE"
    LIST=$(granted_list)
  fi

  # layer 1: revoke grants of in-scope apps that are not in use
  echo "$LIST" | cut -d' ' -f1 | sort -u | while read -r pkg; do
    [ -n "$pkg" ] || continue
    in_scope "$pkg" || continue
    if ! app_in_use "$pkg"; then
      held=$(echo "$LIST" | awk -v k="$pkg" '$1==k {print $2}' | sort -u)
      [ -n "$held" ] && revoke_held "$pkg" $held
    fi
  done

  # who is using each hard layer right now
  using_cam=0; using_mic=0; using_loc=0
  if [ -n "$FG_NOW" ] && in_scope "$FG_NOW"; then
    declares "$FG_NOW" "android.permission.CAMERA" && using_cam=1
    declares "$FG_NOW" "android.permission.RECORD_AUDIO" && using_mic=1
    declares "$FG_NOW" "android.permission.ACCESS_FINE_LOCATION" && using_loc=1
  fi
  # A permission prompt on screen means an app is mid-request right now:
  # pre-open the sensors so the app finds working hardware the moment the
  # user taps Allow (apps that enumerate hardware at start crash otherwise).
  if [ "$FG_NOW" = "com.google.android.permissioncontroller" ]; then
    using_cam=1; using_mic=1; using_loc=1
  fi
  [ "$BLOCK_MIC" = "1" ] && in_call && using_mic=1
  echo "$LIST" | while read -r pkg perm; do
    [ -n "$pkg" ] || continue
    in_scope "$pkg" || continue
    if app_in_use "$pkg"; then
      case "$perm" in
        android.permission.CAMERA) echo 1 > "$BASE/using.cam" ;;
        android.permission.RECORD_AUDIO) echo 1 > "$BASE/using.mic" ;;
        android.permission.ACCESS_FINE_LOCATION|android.permission.ACCESS_COARSE_LOCATION) echo 1 > "$BASE/using.loc" ;;
      esac
    fi
  done
  [ -f "$BASE/using.cam" ] && { rm -f "$BASE/using.cam"; using_cam=1; }
  [ -f "$BASE/using.mic" ] && { rm -f "$BASE/using.mic"; using_mic=1; }
  [ -f "$BASE/using.loc" ] && { rm -f "$BASE/using.loc"; using_loc=1; }

  # hard-layer transitions (anti-flap: gate_block damps the close)
  if [ "$BLOCK_CAMERA" = "1" ]; then
    if [ $using_cam -eq 1 ] && [ "$(cam_state)" != "open" ]; then open_camera; fi
    if [ $using_cam -eq 0 ] && [ "$(cam_state)" = "open" ] && gate_block cam; then block_camera_soft; fi
    if [ $using_cam -eq 0 ] && [ "$(cam_state)" = "soft" ]; then
      softsince=$(cat "$BASE/soft.camera" 2>/dev/null); [ -z "$softsince" ] && softsince=0
      if [ $((NOW - softsince)) -ge "$KERNEL_DELAY" ]; then block_camera; fi
    fi
  fi
  if [ "$BLOCK_MIC" = "1" ]; then
    if [ $using_mic -eq 1 ] && [ "$(mic_state)" != "open" ]; then open_mic; fi
    if [ $using_mic -eq 0 ] && [ "$(mic_state)" != "blocked" ] && gate_block mic; then block_mic; fi
  fi
  if [ "$BLOCK_LOCATION" = "1" ]; then
    if [ $using_loc -eq 1 ] && [ "$(loc_state)" != "open" ]; then open_location; fi
    if [ $using_loc -eq 0 ] && [ "$(loc_state)" != "blocked" ] && gate_block loc; then block_location; fi
  fi
  if [ "$BLOCK_NETWORK" = "1" ]; then net_reconcile; fi

  sleep "$POLL"
done
