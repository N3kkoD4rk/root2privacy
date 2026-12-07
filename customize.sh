#!/system/bin/sh
# Root2Privacy installer checks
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
ui_print "*******************************"
ui_print " Root2Privacy"
ui_print " Camera and microphone stay"
ui_print " blocked at three layers until"
ui_print " YOU open an app that needs"
ui_print " them - and close again 5 min"
ui_print " after you leave it."
ui_print " Config: /data/adb/root2privacy/config"
ui_print " CLI:    root2privacy status"
ui_print "*******************************"
set_perm_recursive "$MODPATH" 0 0 0755 0644
set_perm "$MODPATH/service.sh" 0 0 0755
set_perm "$MODPATH/system/bin/root2privacy" 0 0 0755
