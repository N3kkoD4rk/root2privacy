#!/system/bin/sh
# Root2Privacy installer - interactive wizard (volume keys).
#   VOL+ = Yes / enable        VOL- = No / skip
# If nobody answers, the quick defaults apply: Camera + Microphone,
# all apps. An existing configuration is kept on a quick reinstall.
# Everything can be changed later with:  root2privacy setup

BASE=/data/adb/root2privacy
KEYF=/tmp/r2p-key.$$

drain_keys() { # swallow stale events (release / repeats of the last press)
  getevent -ql > /dev/null 2>&1 &
  dp=$!
  sleep 0.4 2>/dev/null || sleep 1
  kill $dp 2>/dev/null
  wait $dp 2>/dev/null
}

wait_key() { # $1 = seconds to wait; returns 0=VOL+ 1=VOL- 2=timeout
  rm -f "$KEYF"
  command -v getevent >/dev/null 2>&1 || return 2
  drain_keys
  getevent -ql > "$KEYF" 2>/dev/null &
  pid=$!
  n=0
  limit=$(( $1 * 10 ))
  rc=2
  while [ $n -lt $limit ]; do
    # only a real press (DOWN) counts - the release (UP) of the same
    # press must never answer the next question
    if grep -q 'KEY_VOLUMEUP.*DOWN' "$KEYF" 2>/dev/null; then rc=0; break; fi
    if grep -q 'KEY_VOLUMEDOWN.*DOWN' "$KEYF" 2>/dev/null; then rc=1; break; fi
    kill -0 $pid 2>/dev/null || break
    sleep 0.1 2>/dev/null || sleep 1
    n=$((n+1))
  done
  kill $pid 2>/dev/null
  wait $pid 2>/dev/null
  [ $rc -ne 2 ] && drain_keys
  return $rc
}

ANS=0
ask() { # $1 = question, $2 = default (1/0), $3 = seconds (optional)
  def=No; [ "$2" = "1" ] && def=Yes
  ui_print " "
  ui_print "  $1"
  ui_print "    [ VOL+ = Yes ]   [ VOL- = No ]   (no answer = $def)"
  wait_key "${3:-30}"
  rc=$?
  if [ $rc -eq 0 ]; then ANS=1; elif [ $rc -eq 1 ]; then ANS=0; else ANS=$2; fi
}

write_config() {
  mkdir -p "$BASE"
  cat > "$BASE/config" <<EOF
TIMEOUT=$CFG_TIMEOUT
POLL=15
EXCLUDE=
BLOCK_CAMERA=$CFG_CAMERA
BLOCK_MIC=$CFG_MIC
BLOCK_LOCATION=$CFG_LOCATION
BLOCK_SENSORS=$CFG_SENSORS
BLOCK_NOTIFICATIONS=$CFG_NOTIFICATIONS
BLOCK_STORAGE=$CFG_STORAGE
BLOCK_CONTACTS=$CFG_CONTACTS
BLOCK_CALENDAR=$CFG_CALENDAR
BLOCK_SMS=$CFG_SMS
BLOCK_PHONE=$CFG_PHONE
BLOCK_BLUETOOTH=$CFG_BLUETOOTH
BLOCK_NETWORK=$CFG_NETWORK
SCOPE=$CFG_SCOPE
BUNKER_APPS=$CFG_APPS
SYSTEM_APPS=$CFG_SYSTEM_APPS
CLEAN_BLOAT=$CFG_BLOAT
EOF
}

# installer environment checks
SDK=$(getprop ro.build.version.sdk)
if [ "$SDK" -lt 31 ]; then
  ui_print "! Root2Privacy needs Android 12 (API 31) or newer:"
  ui_print "! the sensor-privacy layer does not exist below that."
  abort "! Aborting install."
fi
if [ ! -x /data/adb/ksu/bin/ksud ] && ! command -v magiskpolicy >/dev/null 2>&1; then
  ui_print "! No supported root solution found."
  ui_print "! Root2Privacy needs KernelSU or Magisk for the kernel layer."
  abort "! Aborting install."
fi

ui_print " "
ui_print "==============================================="
ui_print "   Root2Privacy - the Bunker"
ui_print "   Chosen protections stay BLOCKED until you"
ui_print "   open an app that needs them, and close"
ui_print "   again after you leave it."
ui_print "==============================================="
ui_print " "
ui_print "  Press VOL+ now to configure interactively."
ui_print "  Press VOL- (or just wait) for a quick install:"
ui_print "  Camera + Microphone, all apps."

wait_key 10
if [ $? -ne 0 ]; then
  # ---- quick install ----
  if [ -f "$BASE/config" ]; then
    ui_print "  Quick install: keeping your existing configuration."
  else
    CFG_TIMEOUT=300; CFG_CAMERA=1; CFG_MIC=1; CFG_LOCATION=0; CFG_SENSORS=0
    CFG_NOTIFICATIONS=0; CFG_STORAGE=0; CFG_CONTACTS=0; CFG_CALENDAR=0
    CFG_SMS=0; CFG_PHONE=0; CFG_BLUETOOTH=0; CFG_NETWORK=0
    CFG_SCOPE=all; CFG_APPS=
    CFG_SYSTEM_APPS=safe; CFG_BLOAT=manual
    write_config
    ui_print "  Quick install: Camera + Microphone, all apps,"
    ui_print "  safe system apps, cleaner in manual mode."
  fi
else
  # ---- interactive wizard ----
  ui_print " "
  ui_print "--- Step 1 of 5: what should the bunker block? ---"
  ask "Block the CAMERA when you are not using it?" 1;        CFG_CAMERA=$ANS
  ask "Block the MICROPHONE when you are not using it?" 1;    CFG_MIC=$ANS
  ask "Block GPS / LOCATION (system-wide toggle included)?" 0; CFG_LOCATION=$ANS
  ask "Block the INTERNET (Wi-Fi + mobile data, per app)?" 0; CFG_NETWORK=$ANS
  ask "Block BODY SENSORS (heart rate and similar)?" 0;       CFG_SENSORS=$ANS
  ask "Block NOTIFICATIONS (revoked while not in use)?" 0;    CFG_NOTIFICATIONS=$ANS
  ask "Block STORAGE / MEDIA access?" 0;                      CFG_STORAGE=$ANS
  ask "Block CONTACTS?" 0;                                    CFG_CONTACTS=$ANS
  ask "Block CALENDAR?" 0;                                    CFG_CALENDAR=$ANS
  ask "Block SMS?" 0;                                         CFG_SMS=$ANS
  ask "Block PHONE state / call log?" 0;                      CFG_PHONE=$ANS
  ask "Block BLUETOOTH connections?" 0;                       CFG_BLUETOOTH=$ANS

  # permission set of the chosen categories, for the app scan
  SELPERMS=""
  [ "$CFG_CAMERA" = "1" ] && SELPERMS="$SELPERMS android.permission.CAMERA"
  [ "$CFG_MIC" = "1" ] && SELPERMS="$SELPERMS android.permission.RECORD_AUDIO"
  [ "$CFG_LOCATION" = "1" ] && SELPERMS="$SELPERMS android.permission.ACCESS_FINE_LOCATION"
  [ "$CFG_SENSORS" = "1" ] && SELPERMS="$SELPERMS android.permission.BODY_SENSORS"
  [ "$CFG_NOTIFICATIONS" = "1" ] && SELPERMS="$SELPERMS android.permission.POST_NOTIFICATIONS"
  [ "$CFG_STORAGE" = "1" ] && SELPERMS="$SELPERMS android.permission.READ_MEDIA_IMAGES"
  [ "$CFG_CONTACTS" = "1" ] && SELPERMS="$SELPERMS android.permission.READ_CONTACTS"
  [ "$CFG_CALENDAR" = "1" ] && SELPERMS="$SELPERMS android.permission.READ_CALENDAR"
  [ "$CFG_SMS" = "1" ] && SELPERMS="$SELPERMS android.permission.READ_SMS"
  [ "$CFG_PHONE" = "1" ] && SELPERMS="$SELPERMS android.permission.READ_PHONE_STATE"
  [ "$CFG_BLUETOOTH" = "1" ] && SELPERMS="$SELPERMS android.permission.BLUETOOTH_CONNECT"

  ui_print " "
  ui_print "--- Step 2 of 5: which apps go into the bunker? ---"
  ask "Protect ALL apps?" 1
  CFG_APPS=
  if [ "$ANS" = "1" ]; then
    CFG_SCOPE=all
    ui_print "  Scope: all apps."
  else
    CFG_SCOPE=list
    ui_print "  Scanning your apps - only apps that use the"
    ui_print "  protections you picked will be offered..."
    CANDIDATES=""
    for pkg in $(pm list packages -3 2>/dev/null | sed 's/^package://'); do
      dump=$(dumpsys package "$pkg" 2>/dev/null)
      for p in $SELPERMS; do
        if echo "$dump" | grep -q "$p"; then CANDIDATES="$CANDIDATES $pkg"; break; fi
      done
      # network-only selection: every third-party app is a candidate
      if [ "$CFG_NETWORK" = "1" ] && [ -z "$SELPERMS" ]; then CANDIDATES="$CANDIDATES $pkg"; fi
    done
    total=$(echo $CANDIDATES | wc -w)
    if [ "$total" = "0" ]; then
      ui_print "  No matching apps found - falling back to: all apps."
      CFG_SCOPE=all
    else
      ui_print "  $total apps found. VOL+ adds an app to the bunker."
      i=0
      for pkg in $CANDIDATES; do
        i=$((i+1))
        ask "[$i/$total] Add to the bunker: $pkg ?" 0 20
        [ "$ANS" = "1" ] && CFG_APPS="$CFG_APPS $pkg"
      done
      CFG_APPS=$(echo $CFG_APPS)
      ui_print "  Bunker apps selected: $(echo $CFG_APPS | wc -w)"
    fi
  fi

  ui_print " "
  ui_print "--- Step 3 of 5: grace period ---"
  ui_print "  After you leave an app, how long before it locks?"
  ui_print "    [ VOL+ = next option ]   [ VOL- = choose this one ]"
  ui_print "    (no answer = 5 minutes; custom values later in"
  ui_print "     the setup menu: root2privacy setup)"
  GRACE_OPTS="0 60 300 600 1800 3600"
  GRACE_LBL_0="IMMEDIATELY (locks the moment you leave the app)"
  GRACE_LBL_60="1 minute"
  GRACE_LBL_300="5 minutes"
  GRACE_LBL_600="10 minutes"
  GRACE_LBL_1800="30 minutes"
  GRACE_LBL_3600="60 minutes"
  CFG_TIMEOUT=300
  gi=3
  while true; do
    gval=$(echo $GRACE_OPTS | cut -d' ' -f$gi)
    eval "glbl=\$GRACE_LBL_$gval"
    ui_print "  Grace period: [ $glbl ]"
    wait_key 30
    rc=$?
    if [ $rc -eq 0 ]; then
      gi=$((gi+1)); [ $gi -gt 6 ] && gi=1
    elif [ $rc -eq 1 ]; then
      CFG_TIMEOUT=$gval; break
    else
      CFG_TIMEOUT=$gval; break
    fi
  done
  ui_print "  Grace period set: $CFG_TIMEOUT seconds."

  ui_print " "
  ui_print "--- Step 4 of 5: system apps ---"
  ask "Also guard the SAFE system apps (vendor cameras, voice assistants)?" 1
  if [ "$ANS" = "1" ]; then
    CFG_SYSTEM_APPS=safe
    ask "Guard ALL system apps? (advanced - can break phone features)" 0
    [ "$ANS" = "1" ] && CFG_SYSTEM_APPS=all
  else
    CFG_SYSTEM_APPS=off
  fi
  ui_print "  System apps: $CFG_SYSTEM_APPS"

  ui_print " "
  ui_print "--- Step 5 of 5: spyware / ads / tracker cleaner ---"
  ui_print "  Modes: MANUAL = only when you run it (default)."
  ui_print "         AUTO = standard list at every boot (recommended)."
  ui_print "         FULL = auto + aggressive list - real apps too:"
  ui_print "                Facebook and others stop working."
  ask "Cleaner mode AUTO (recommended)?" 0
  if [ "$ANS" = "1" ]; then
    CFG_BLOAT=auto
    ask "Use the FULL aggressive list too?" 0
    [ "$ANS" = "1" ] && CFG_BLOAT=full
  else
    ask "Keep the cleaner MANUAL (run it yourself)?" 1
    if [ "$ANS" = "1" ]; then CFG_BLOAT=manual; else CFG_BLOAT=off; fi
  fi
  ui_print "  Cleaner mode: $CFG_BLOAT"

  write_config
  ui_print " "
  ui_print "  Configuration saved."
fi

ui_print " "
ui_print "  Change anything later, any time:"
ui_print "    root2privacy setup"
ui_print "    root2privacy status"
ui_print "==============================================="
rm -f "$KEYF"
set_perm_recursive "$MODPATH" 0 0 0755 0644
set_perm "$MODPATH/service.sh" 0 0 0755
set_perm "$MODPATH/system/bin/root2privacy" 0 0 0755
set_perm "$MODPATH/bloat-list.txt" 0 0 0644
set_perm "$MODPATH/bloat-list-full.txt" 0 0 0644
