#!/usr/bin/env bash
set -euo pipefail

old_apk=$1
new_apk=$2
package=com.tiebafrosted.app

adb install -g "$old_apk"
adb shell am start -W -n "$package/.MainActivity" | tee previous-launch.txt
grep -q 'Status: ok' previous-launch.txt
installed_before=$(adb shell dumpsys package "$package" | sed -n '/firstInstallTime/p')
adb shell am force-stop "$package"

adb install -r "$new_apk"
installed_after=$(adb shell dumpsys package "$package" | sed -n '/firstInstallTime/p')
test -n "$installed_before"
test "$installed_before" = "$installed_after"

adb shell am start -W -n "$package/.MainActivity" | tee upgrade-launch.txt
grep -q 'Status: ok' upgrade-launch.txt
for _ in $(seq 1 24); do
  if adb shell uiautomator dump /sdcard/window.xml >/dev/null 2>&1 &&
     adb pull /sdcard/window.xml window.xml >/dev/null 2>&1 &&
     grep -Eq '首页|动态|消息|我的' window.xml; then
    break
  fi
  sleep 2
done
grep -Eq '首页|动态|消息|我的' window.xml
adb shell pidof "$package"
echo "In-place upgrade preserved the app installation"
