#!/usr/bin/env bash
# 공개 저장소 보안 검사
# 키스토어, 비밀번호 파일, 앱 소스, 실제 광고 ID, 토큰 등이 공개 저장소에 올라가 있으면 빌드를 실패시킵니다.
set -u
FAIL=0
fail() { echo "::error::보안 검사 실패: $1"; FAIL=1; }

# 1) 금지된 파일 (키스토어/비밀번호/설정/소스/빌드 결과물)
while IFS= read -r f; do
  base="$(basename "$f")"
  case "$base" in
    *.jks|*.keystore|*.p12|*.pfx|*.pem|*.key|*.apk|*.aab|*.kt|*.kts|*.java|*.gradle|\
    google-services.json|play-service-account*.json|keystore.properties|signing.properties|ads.properties|app.properties|\
    gradle.properties|local.properties|AndroidManifest.xml|.env|*.env)
      fail "금지된 파일이 있습니다: $f" ;;
  esac
done < <(find . -path ./.git -prune -o -type f -print)

# 2) 금지된 폴더 (앱 소스/서명/결과물 폴더는 비공개 저장소에만 둡니다)
for d in apps signing releases _m5 app; do
  if [ -e "$d" ]; then fail "금지된 폴더가 있습니다: $d/"; fi
done

# 3) 비밀 문자열 검사: 개인키, 토큰, 실제 AdMob ID(구글 테스트 ID 3940256099942544 는 허용)
if grep -RIlP --exclude-dir=.git --exclude=guard.sh \
  '(BEGIN (RSA |EC |OPENSSH )?PRIVATE KEY|"type": *"service_account"|ghp_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|ca-app-pub-(?!3940256099942544)[0-9]{16}[~/][0-9]{10})' . ; then
  fail "개인키/토큰/실제 광고 ID로 보이는 문자열이 있습니다(위 파일 확인)"
fi

# 4) 비밀번호 키워드 검사 (빌드 스크립트 폴더는 이름만 참조하므로 제외)
if grep -RIl --exclude-dir=.git --exclude-dir=scripts -E 'storePassword|keyPassword' . ; then
  fail "서명 비밀번호 키워드가 있는 파일이 있습니다(위 파일 확인)"
fi

# 5) 워크플로 트리거 검사: 수동 실행/정해진 시각 외의 트리거 금지 (외부인의 PR 등으로 실행 방지)
if grep -RnE '^\s*(pull_request|pull_request_target|issue_comment|issues|push|fork|workflow_run|repository_dispatch|release|discussion|watch):' .github/workflows ; then
  fail "허용되지 않는 워크플로 트리거가 있습니다(수동 실행/정해진 시각만 허용)"
fi
if grep -RnE '^\s*on:\s*(\[|[a-z_]+\s*$)' .github/workflows ; then
  fail "워크플로 on: 한 줄 표기는 허용하지 않습니다(트리거를 명시적으로 나열)"
fi

if [ "$FAIL" -eq 0 ]; then
  echo "보안 검사 통과"
fi
exit "$FAIL"
