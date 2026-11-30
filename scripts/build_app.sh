#!/usr/bin/env bash
# 사용법: build_app.sh <앱폴더이름> <force:true|false>
# - Gradle 출력은 공개 로그에 찍지 않고 파일로만 저장합니다. (소스 일부/경로가 공개 로그에 노출되는 것 방지)
# - 성공: APK/AAB/빌드정보를 M5/releases/<앱>/ 에 push
# - 실패: 비밀번호를 가린 로그를 M5/releases/<앱>/last-build.log 에 push
set -u

APP="$1"
FORCE="${2:-false}"
PRIV="$GITHUB_WORKSPACE/_m5"
APPDIR="$PRIV/apps/$APP"
SIGNDIR="$PRIV/signing/$APP"
REL="$PRIV/releases/$APP"
LOG="$RUNNER_TEMP/build-$APP.log"

if [ ! -d "$APPDIR" ]; then
  echo "::error::앱 폴더가 없습니다: apps/$APP"
  exit 1
fi
mkdir -p "$REL"

# 내용 기반 해시(트리 ID): releases 폴더 변경은 영향 없음 → 빌드 결과 push 로 재빌드되는 무한 루프 방지
SRC_ID="$(git -C "$PRIV" rev-parse "HEAD:apps/$APP")-$(git -C "$PRIV" rev-parse "HEAD:signing/$APP" 2>/dev/null || echo nosign)"
LAST="$(cat "$REL/.last_built" 2>/dev/null || true)"
if [ "$FORCE" != "true" ] && [ "$SRC_ID" = "$LAST" ]; then
  echo "[$APP] 변경 없음 - 건너뜀"
  exit 0
fi

# 서명 비밀번호는 로그에서 가림 처리
SECRETS=()
SIGNPROP="$SIGNDIR/signing.properties"
if [ -f "$SIGNPROP" ]; then
  while IFS='=' read -r k v; do
    case "$k" in
      storePassword|keyPassword)
        if [ -n "$v" ]; then
          echo "::add-mask::$v"
          SECRETS+=("$v")
        fi
        ;;
    esac
  done < "$SIGNPROP"
fi

scrub_file() {
  local f="$1" s esc
  for s in "${SECRETS[@]:-}"; do
    [ -z "$s" ] && continue
    esc="$(printf '%s' "$s" | sed -e 's/[\/&.*^$[]/\\&/g')"
    sed -i "s/$esc/***/g" "$f"
  done
}

push_private() {
  local msg="$1" br
  git -C "$PRIV" config user.name "m5-build-bot"
  git -C "$PRIV" config user.email "m5-build-bot@users.noreply.github.com"
  git -C "$PRIV" add -A "releases/$APP"
  git -C "$PRIV" commit -q -m "$msg" || return 0
  br="$(git -C "$PRIV" rev-parse --abbrev-ref HEAD)"
  for i in 1 2 3; do
    if git -C "$PRIV" push -q origin "HEAD:$br"; then return 0; fi
    git -C "$PRIV" fetch -q --depth=1 origin "$br" && git -C "$PRIV" rebase -q "origin/$br" || true
  done
  echo "::error::비공개 저장소로 push 하지 못했습니다(M5_TOKEN 권한을 확인하세요)"
  return 1
}

echo "[$APP] 빌드 시작"
( cd "$APPDIR" && gradle --no-daemon --console=plain --stacktrace :app:assembleRelease :app:bundleRelease ) > "$LOG" 2>&1
STATUS=$?

if [ "$STATUS" -ne 0 ]; then
  scrub_file "$LOG"
  {
    echo "빌드 실패 ($(date -u +%Y-%m-%dT%H:%M:%SZ)) 소스ID: $SRC_ID"
    echo
    echo "== 오류 요약 =="
    grep -nE '^e: |error:|FAILED|What went wrong|Could not|Unresolved|Execution failed|google-services' "$LOG" | head -80
    echo
    echo "== 마지막 400줄 =="
    tail -n 400 "$LOG"
  } > "$REL/last-build.log"
  push_private "build($APP): 실패 로그"
  echo "::error::[$APP] 빌드 실패. 상세 로그는 비공개 저장소 releases/$APP/last-build.log 에 있습니다."
  exit 1
fi

APK="$APPDIR/app/build/outputs/apk/release/app-release.apk"
AAB="$APPDIR/app/build/outputs/bundle/release/app-release.aab"
if [ ! -f "$APK" ] || [ ! -f "$AAB" ]; then
  echo "빌드는 끝났지만 결과 파일을 찾지 못했습니다." > "$REL/last-build.log"
  tail -n 200 "$LOG" >> "$REL/last-build.log"
  scrub_file "$REL/last-build.log"
  push_private "build($APP): 결과 파일 없음"
  echo "::error::[$APP] 결과 파일 없음"
  exit 1
fi

VERSION_NAME="$(grep -E '^versionName=' "$APPDIR/app.properties" | cut -d= -f2 | tr -d '\r')"
VERSION_CODE="$(grep -E '^versionCode=' "$APPDIR/app.properties" | cut -d= -f2 | tr -d '\r')"
cp -f "$APK" "$REL/$APP-release.apk"
cp -f "$AAB" "$REL/$APP-release.aab"

APKSIGNER="$(ls -1 "$ANDROID_HOME"/build-tools/*/apksigner 2>/dev/null | sort -V | tail -n 1)"
{
  echo "앱: $APP"
  echo "버전: $VERSION_NAME ($VERSION_CODE)"
  echo "빌드 시각(UTC): $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "소스ID: $SRC_ID"
  echo "APK sha256: $(sha256sum "$REL/$APP-release.apk" | cut -d' ' -f1)"
  echo "AAB sha256: $(sha256sum "$REL/$APP-release.aab" | cut -d' ' -f1)"
  if [ -n "$APKSIGNER" ]; then
    echo "--- APK 서명 정보 ---"
    "$APKSIGNER" verify --print-certs "$REL/$APP-release.apk" 2>&1 | grep -E 'certificate (SHA-256|SHA-1)|Verified|DOES NOT VERIFY' || true
  fi
  if [ -f "$APPDIR/app/google-services.json" ]; then
    echo "Firebase: google-services.json 적용됨"
  else
    echo "Firebase: google-services.json 없음 (로컬 모드 빌드: 구글 로그인/랭킹/강제 업데이트 비활성)"
  fi
} > "$REL/build-info.txt"

scrub_file "$REL/build-info.txt"
echo "$SRC_ID" > "$REL/.last_built"
rm -f "$REL/last-build.log"
push_private "build($APP): $VERSION_NAME ($VERSION_CODE)" || exit 1
echo "[$APP] 완료 - 결과는 비공개 저장소 releases/$APP/ 에 저장했습니다."
