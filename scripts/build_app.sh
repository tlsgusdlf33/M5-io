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

# 한글 이름으로 올린 캐릭터 이미지 자동 변환 → M5 에 정리된 이름으로 커밋 (빌드 해시 계산 전에 반영)
ART="$PRIV/apps/$APP/app/src/main/res/drawable-nodpi"
if [ -d "$ART" ] && ls "$ART" | grep -qvE '^[a-z0-9_]+\.[a-z0-9]+$'; then
  pip install -q "rembg[cpu]" pillow >/dev/null 2>&1
  N="$(python3 "$GITHUB_WORKSPACE/scripts/import_art.py" "$ART" | tail -1)"
  if [ "${N:-0}" != "0" ]; then
    git -C "$PRIV" config user.name "m5-build-bot"; git -C "$PRIV" config user.email "m5-build-bot@users.noreply.github.com"
    git -C "$PRIV" add -A "apps/$APP/app/src/main/res/drawable-nodpi"
    git -C "$PRIV" commit -q -m "art($APP): 업로드 이미지 $N개 자동 변환" && git -C "$PRIV" push -q origin "HEAD:$(git -C "$PRIV" rev-parse --abbrev-ref HEAD)" || true
  fi
fi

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
    # 얕은 클론이면 공통 조상이 없어 rebase 가 깨짐 → 이력을 더 받아 온 뒤 rebase, 실패 시 중단(잘못된 성공 보고 방지)
    git -C "$PRIV" fetch -q --deepen=200 origin "$br" || git -C "$PRIV" fetch -q origin "$br" || true
    if ! git -C "$PRIV" rebase -q "origin/$br"; then git -C "$PRIV" rebase --abort 2>/dev/null || true; fi
  done
  echo "::error::비공개 저장소로 push 하지 못했습니다(M5_TOKEN 권한을 확인하세요)"
  return 1
}

# 리소스 파일명 검사: 한글/공백/대문자 등은 안드로이드 빌드를 깨뜨림 → 빌드용 사본에서만 임시 이름으로 바꾸고 경고
find "$APPDIR/app/src" -path '*/res/*' -type f -print0 2>/dev/null | while IFS= read -r -d '' f; do
  b="$(basename "$f")"
  if ! [[ "$b" =~ ^[a-z0-9_]+(\.9)?\.[a-z0-9]+$ ]]; then
    n="unused_$(printf '%s' "$b" | sha1sum | cut -c1-10).${b##*.}"
    n="$(printf '%s' "$n" | tr 'A-Z' 'a-z')"
    echo "::warning::[$APP] 잘못된 리소스 파일명 '$b' → 빌드에서 '$n' 으로 처리(앱에서 쓰려면 영문 소문자/숫자/_ 이름으로 바꾸세요)"
    mv "$f" "$(dirname "$f")/$n"
  fi
done

# Play 자동 업로드 사용 시: 이미 올린 versionCode 이하이면 자동으로 +1 (같은 번호는 Play 가 거부)
PLAYKEY="$SIGNDIR/play-service-account.json"
if [ -f "$PLAYKEY" ]; then
  VC_NOW="$(grep -E '^versionCode=' "$APPDIR/app.properties" | cut -d= -f2 | tr -d '\r')"
  pip install -q google-api-python-client google-auth >/dev/null 2>&1
  PKG="$(grep -E '^applicationId=' "$APPDIR/app.properties" | cut -d= -f2 | tr -d '\r')"
  VC_PLAY="$(python3 "$GITHUB_WORKSPACE/scripts/play_upload.py" maxvc "$PLAYKEY" "$PKG" 2>/dev/null | tail -1)"
  case "$VC_PLAY" in ''|*[!0-9]*) VC_PLAY="$(cat "$REL/.play_vc" 2>/dev/null || echo 0)" ;; esac
  if [ "$VC_NOW" -le "$VC_PLAY" ]; then
    sed -i "s/^versionCode=.*/versionCode=$((VC_PLAY + 1))/" "$APPDIR/app.properties"
    git -C "$PRIV" add "apps/$APP/app.properties"
    git -C "$PRIV" -c user.name=m5-build-bot -c user.email=m5-build-bot@users.noreply.github.com commit -q -m "build($APP): versionCode 자동 증가 $((VC_PLAY + 1))" || true
    SRC_ID="$(git -C "$PRIV" rev-parse "HEAD:apps/$APP")-$(git -C "$PRIV" rev-parse "HEAD:signing/$APP" 2>/dev/null || echo nosign)"
  fi
fi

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
# 파일명에 버전 포함: <앱>-<versionName>-<versionCode>-release.(apk|aab) / 이전 버전 파일은 삭제(최신본만 유지)
BASE="$APP-$VERSION_NAME-$VERSION_CODE-release"
rm -f "$REL"/*.apk "$REL"/*.aab
cp -f "$APK" "$REL/$BASE.apk"
cp -f "$AAB" "$REL/$BASE.aab"

APKSIGNER="$(ls -1 "$ANDROID_HOME"/build-tools/*/apksigner 2>/dev/null | sort -V | tail -n 1)"
{
  echo "앱: $APP"
  echo "버전: $VERSION_NAME ($VERSION_CODE)"
  echo "빌드 시각(UTC): $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "소스ID: $SRC_ID"
  echo "APK sha256: $(sha256sum "$REL/$BASE.apk" | cut -d' ' -f1)"
  echo "AAB sha256: $(sha256sum "$REL/$BASE.aab" | cut -d' ' -f1)"
  if [ -n "$APKSIGNER" ]; then
    echo "--- APK 서명 정보 ---"
    "$APKSIGNER" verify --print-certs "$REL/$BASE.apk" 2>&1 | grep -E 'certificate (SHA-256|SHA-1)|Verified|DOES NOT VERIFY' || true
  fi
  if [ -f "$APPDIR/app/google-services.json" ]; then
    echo "Firebase: google-services.json 적용됨"
  else
    echo "Firebase: google-services.json 없음 (로컬 모드 빌드: 구글 로그인/랭킹/강제 업데이트 비활성)"
  fi
} > "$REL/build-info.txt"

scrub_file "$REL/build-info.txt"
if [ -f "$PLAYKEY" ]; then
  if python3 "$GITHUB_WORKSPACE/scripts/play_upload.py" "$PLAYKEY" "$PKG" "$REL/$BASE.aab" "${PLAY_TRACK:-production}" > "$RUNNER_TEMP/play.log" 2>&1; then
    echo "$VERSION_CODE" > "$REL/.play_vc"
    rm -f "$REL/play-upload.log"
    echo "Google Play: $(tail -1 "$RUNNER_TEMP/play.log")" >> "$REL/build-info.txt"
    grep -E '실패:' "$RUNNER_TEMP/play.log" >> "$REL/build-info.txt" || true
    echo "[$APP] Google Play 업로드 완료"
  else
    { echo "Google Play 업로드 실패:"; tail -n 30 "$RUNNER_TEMP/play.log"; } > "$REL/play-upload.log"
    echo "::warning::[$APP] Google Play 업로드 실패. 상세는 비공개 저장소 releases/$APP/play-upload.log"
  fi
fi
echo "$SRC_ID" > "$REL/.last_built"
rm -f "$REL/last-build.log"
push_private "build($APP): $VERSION_NAME ($VERSION_CODE)" || exit 1

# GitHub Release 갱신: 최신본 1개만 남기고 이 앱의 이전 Release/태그는 삭제 (실패해도 빌드 결과는 유효)
publish_release() {
  local repo tag url
  url="$(git -C "$PRIV" remote get-url origin)"
  repo="$(printf '%s' "$url" | sed -E 's#^.*github.com[/:]##; s#\.git$##; s#^[^@/]*@##')"
  tag="$APP-v$VERSION_NAME-$VERSION_CODE"
  export GH_TOKEN="$M5_TOKEN"
  gh release delete "$tag" -R "$repo" --cleanup-tag -y >/dev/null 2>&1 || true
  gh release create "$tag" "$REL/$BASE.apk" "$REL/$BASE.aab" -R "$repo" --target "$(git -C "$PRIV" rev-parse --abbrev-ref HEAD)" \
    -t "$APP $VERSION_NAME ($VERSION_CODE)" -n "$(head -n 4 "$REL/build-info.txt")" || return 1
  gh release list -R "$repo" --limit 100 --json tagName --jq '.[].tagName' | grep -E "^$APP-v" | grep -vxF "$tag" | while read -r old; do
    gh release delete "$old" -R "$repo" --cleanup-tag -y || true
  done
}
if [ -n "${M5_TOKEN:-}" ] && publish_release; then
  echo "[$APP] GitHub Release 갱신 완료($APP-v$VERSION_NAME-$VERSION_CODE)"
  # PC 프로그램(apps/<앱>/pc)이 있으면 이어지는 Windows 작업이 같은 Release 에 exe 를 추가
  if [ -f "$APPDIR/pc/package.json" ] && [ -n "${GITHUB_OUTPUT:-}" ]; then
    { echo "pc_app=$APP"; echo "pc_tag=$APP-v$VERSION_NAME-$VERSION_CODE"; echo "pc_ref=$(git -C "$PRIV" rev-parse --abbrev-ref HEAD)"; } >> "$GITHUB_OUTPUT"
  fi
else
  echo "::warning::[$APP] GitHub Release 갱신 실패(M5_TOKEN 의 contents write 권한 확인). 파일은 releases/$APP/ 에 있습니다."
fi
echo "[$APP] 완료 - 결과는 비공개 저장소 releases/$APP/ 에 저장했습니다."
