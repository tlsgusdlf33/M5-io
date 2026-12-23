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
# 새 에뮬레이터의 Play 서비스는 자체 업데이트로 재시작하면서 글꼴을 빌려 쓰는 WebView 앱까지 종료시키므로 점검 중에는 끔
adb shell pm disable-user --user 0 com.google.android.gms; adb shell am force-stop com.google.android.gms; sleep 5
adb install "$APK" || exit 1
adb logcat -c; adb shell am start -W -n "$PKG/.MainActivity" --ez selftest true
for i in $(seq 90); do adb logcat -d -s HMTEST | grep -q 'RESULT' && break; sleep 2; done
adb logcat -d -v brief -s HMTEST > "$R/result.txt"; adb logcat -d -b crash > "$R/crash.txt"; shot 1-home
# 화면 녹화/캡처: 시스템 허용창을 눌러 실제로 저장되는지 확인
tap() { local b="" t; for t in 1 2 3 4 5 6; do adb shell uiautomator dump /sdcard/u.xml >/dev/null 2>&1; b="$(adb shell cat /sdcard/u.xml | grep -oE "<node[^>]*(text|content-desc)=\"$1\"[^>]*>" | tail -1 | grep -oE 'bounds="[^"]+"' | grep -oE '[0-9]+' | tr '\n' ' ')"; [ -n "$b" ] && break; sleep 3; done; [ -n "$b" ] || { echo "못 찾음: $1" >> "$R/result.txt"; return 1; }; set -- $b; adb shell input tap $((($1+$3)/2)) $((($2+$4)/2)); sleep "${W:-2}"; }
adb shell pm grant "$PKG" android.permission.POST_NOTIFICATIONS 2>/dev/null; adb shell pm grant "$PKG" android.permission.RECORD_AUDIO
adb shell am force-stop "$PKG"; sleep 4; adb shell am start -W -n "$PKG/.MainActivity" >/dev/null; sleep 12; for i in 1 2; do adb shell input swipe 500 1700 500 900 400; sleep 1; done; shot 2-tools
tap "HM Capture.*"; sleep 2; shot 3-capture; tap "화면 캡처"; sleep 1; shot 4-consent; W=12 tap "(Start now|Start recording|Start|Share screen)"
adb shell am start -n "$PKG/.MainActivity" >/dev/null; sleep 8; shot 5-editor
CAP="$(adb shell "ls -la '/sdcard/Pictures/HM Office/'" 2>&1)"
{ echo "== 저장된 캡처"; echo "$CAP"; echo "== 화면 기록"; adb logcat -d -b events | grep -E "wm_|am_" | grep "$PKG" | tail -40; echo "== 권한"; adb shell dumpsys package "$PKG" | grep -E 'INTERNET|granted=true' | sort -u; } >> "$R/result.txt"; adb logcat -d -b crash >> "$R/crash.txt"
git config user.name "m5-build-bot"; git config user.email "m5-build-bot@users.noreply.github.com"; git add -A "$R"; git commit -q -m "test($APP): 안드로이드 API $API 점검 결과"; BR="$(git rev-parse --abbrev-ref HEAD)"
for i in 1 2 3; do git push -q origin "HEAD:$BR" && break; git fetch -q --deepen=50 origin "$BR"; git rebase -q --autostash "origin/$BR" || { git rebase --abort; break; }; done
grep -oE '\[selftest\] (OK|FAIL) .{0,30}' "$R/result.txt" || true; grep -q 'RESULT failed=0' "$R/result.txt" && [ ! -s "$R/crash.txt" ] && echo "$CAP" | grep -qiE '\.(png|jpg)' || { echo "::error::[$APP] 안드로이드 점검 실패(자체 점검/화면 캡처). 상세는 비공개 저장소 $R/"; exit 1; }
