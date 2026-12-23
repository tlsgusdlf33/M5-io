#!/usr/bin/env bash
# PC(Windows) 프로그램 빌드 → 설치 → 설치본 자체 점검 → M5 Release 에 exe 추가
# 공개 로그에는 도구 출력(소스 조각 포함 가능)을 찍지 않고, 결과 로그는 M5/releases/<앱>/pc/ 로 보냅니다.
set -u
cd "$GITHUB_WORKSPACE/_m5"
PC="apps/$APP/pc"; REL="releases/$APP/pc"; LOG="$RUNNER_TEMP/pc.log"; T="$RUNNER_TEMP/selftest"; OK=0
mkdir -p "$REL" "$T"
VER="$(grep -E '^versionName=' "apps/$APP/app.properties" | cut -d= -f2 | tr -d '\r')"

run() {
  cd "$PC" || return 1
  npm version "$VER" --no-git-tag-version --allow-same-version || return 1
  npm ci || return 1
  CSC_IDENTITY_AUTO_DISCOVERY=false npx electron-builder --win --x64 --publish never || return 1
  local setup dir; setup="$(ls dist/*-setup.exe | head -1)"; dir="$(cygpath -w "$RUNNER_TEMP/installed")"
  # 실제 설치 후 설치된 프로그램으로 점검
  MSYS2_ARG_CONV_EXCL='*' "./$setup" /S "/D=$dir"; local i; for i in $(seq 60); do ls "$RUNNER_TEMP"/installed/*.exe >/dev/null 2>&1 && break; sleep 2; done; sleep 5
  local exe; exe="$(ls "$RUNNER_TEMP"/installed/*.exe | grep -vi uninstall | head -1)"; [ -n "$exe" ] || { echo "설치된 exe 없음"; return 1; }
  timeout 300 "$exe" "--self-test=$(cygpath -w "$T/result.txt")"; local rc=$?
  echo "자체 점검 종료 코드 $rc"; return $rc
}
( run ) > "$LOG" 2>&1 && OK=1
rm -f "$REL"/*; cp "$T"/* "$REL"/ 2>/dev/null
grep -hE '^(OK|FAIL|실패)' "$T/result.txt" 2>/dev/null | cut -c1-60 | sed 's/::.*//' || true
if [ "$OK" = 1 ]; then
  export GH_TOKEN="$M5_TOKEN"
  gh release upload "$TAG" "$PC"/dist/*-setup.exe "$PC"/dist/*-portable.exe -R tlsgusdlf33/M5 --clobber > "$RUNNER_TEMP/up.log" 2>&1 || { OK=0; cat "$RUNNER_TEMP/up.log" >> "$LOG"; }
fi
[ "$OK" = 1 ] || tail -n 300 "$LOG" > "$REL/last-build-pc.log"
( cd "$PC/dist" 2>/dev/null && sha256sum ./*.exe ) > "$REL/sha256.txt" 2>/dev/null
BR="$(git rev-parse --abbrev-ref HEAD)"
git config user.name "m5-build-bot"; git config user.email "m5-build-bot@users.noreply.github.com"
git add -A "$REL" && git commit -q -m "build($APP): PC $VER 점검 결과" && for i in 1 2 3; do git push -q origin "HEAD:$BR" && break; git fetch -q --deepen=50 origin "$BR"; git rebase -q --autostash "origin/$BR" || { git rebase --abort; break; }; done
[ "$OK" = 1 ] && echo "[$APP] PC 프로그램을 Release $TAG 에 추가했습니다." || { echo "::error::[$APP] PC 빌드/점검 실패. 상세는 비공개 저장소 $REL/"; exit 1; }
