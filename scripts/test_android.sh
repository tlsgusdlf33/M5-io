#!/usr/bin/env bash
# APK 를 에뮬레이터에 설치하고 앱 자체 점검 결과(logcat HMTEST)와 화면을 M5/releases/<앱>/android-test/ 로 보냅니다.
set -u
[[ "$APP" =~ ^[a-z0-9-]+$ && "$API" =~ ^[0-9]+$ ]] || { echo "::error::입력 형식 오류"; exit 1; }
cd "$GITHUB_WORKSPACE/_m5"; R="releases/$APP/android-test"; APK="$(ls releases/$APP/*.apk | head -1)"; PKG="$(grep -E '^applicationId=' "apps/$APP/app.properties" | cut -d= -f2 | tr -d '\r')"
echo 'KERNEL=="kvm", GROUP="kvm", MODE="0666", OPTIONS+="static_node=kvm"' | sudo tee /etc/udev/rules.d/99-kvm.rules >/dev/null; sudo udevadm control --reload-rules; sudo udevadm trigger --name-match=kvm
B="$ANDROID_HOME/cmdline-tools/latest/bin"; export PATH="$ANDROID_HOME/emulator:$ANDROID_HOME/platform-tools:$B:$PATH"; IMG="system-images;android-$API;google_apis;x86_64"
{ yes | sdkmanager --licenses; sdkmanager emulator platform-tools "$IMG"; echo no | avdmanager create avd -n t -k "$IMG" -d pixel_6 --force; } > "$RUNNER_TEMP/sdk.log" 2>&1 || { tail -5 "$RUNNER_TEMP/sdk.log"; exit 1; }
AVD="$(find ~ -maxdepth 5 -type d -name t.avd 2>/dev/null | head -1)"; [ -n "$AVD" ] && export ANDROID_AVD_HOME="$(dirname "$AVD")"
emulator -avd t -no-window -no-audio -no-boot-anim -no-snapshot -memory 3072 -gpu swiftshader_indirect > "$RUNNER_TEMP/emu.log" 2>&1 &
timeout 420 adb wait-for-device shell 'while [ "$(getprop sys.boot_completed)" != 1 ]; do sleep 2; done' || { tail -5 "$RUNNER_TEMP/emu.log"; exit 1; }
sleep 10; rm -rf "$R"; mkdir -p "$R"; shot() { adb exec-out screencap -p > "$R/$1.png"; }
adb install "$APK" || exit 1
adb logcat -c; adb shell am start -W -n "$PKG/.MainActivity" --ez selftest true
for i in $(seq 90); do adb logcat -d -s HMTEST | grep -q 'RESULT' && break; sleep 2; done
adb logcat -d -v brief -s HMTEST > "$R/result.txt"; adb logcat -d -b crash > "$R/crash.txt"; shot 1-home
# 화면 녹화/캡처: 시스템 허용창을 눌러 실제로 저장되는지 확인
tap() { adb shell uiautomator dump /sdcard/u.xml >/dev/null 2>&1; local b; b="$(adb shell cat /sdcard/u.xml | grep -oE "<node[^>]*(text|content-desc)=\"$1\"[^>]*>" | tail -1 | grep -oE 'bounds="[^"]+"' | grep -oE '[0-9]+' | tr '\n' ' ')"; [ -n "$b" ] || { echo "못 찾음: $1" >> "$R/result.txt"; return 1; }; set -- $b; adb shell input tap $((($1+$3)/2)) $((($2+$4)/2)); sleep "${W:-2}"; }
adb shell pm grant "$PKG" android.permission.POST_NOTIFICATIONS 2>/dev/null; adb shell pm grant "$PKG" android.permission.RECORD_AUDIO
adb shell am force-stop "$PKG"; adb shell am start -W -n "$PKG/.MainActivity" >/dev/null; sleep 6; adb shell input swipe 500 1500 500 1100; sleep 1
tap "HM Capture.*"; shot 2-capture; tap "화면 캡처"; shot 3-consent; W=8 tap "(Start now|Start recording|Start|Share screen)"
adb shell am start -n "$PKG/.MainActivity" >/dev/null; sleep 4; shot 4-editor
{ echo "== 저장된 캡처"; adb shell ls -la "/sdcard/Pictures/HM Office/" 2>&1; echo "== 권한"; adb shell dumpsys package "$PKG" | grep -E 'INTERNET|granted=true' | sort -u; } >> "$R/result.txt"; adb logcat -d -b crash >> "$R/crash.txt"
git config user.name "m5-build-bot"; git config user.email "m5-build-bot@users.noreply.github.com"; git add -A "$R"; git commit -q -m "test($APP): 안드로이드 API $API 점검 결과"; BR="$(git rev-parse --abbrev-ref HEAD)"
for i in 1 2 3; do git push -q origin "HEAD:$BR" && break; git fetch -q --deepen=50 origin "$BR"; git rebase -q "origin/$BR" || { git rebase --abort; break; }; done
grep -oE '\[selftest\] (OK|FAIL) .{0,30}' "$R/result.txt" || true; grep -q 'RESULT failed=0' "$R/result.txt" && [ ! -s "$R/crash.txt" ]
