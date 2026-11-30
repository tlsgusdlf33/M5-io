#!/usr/bin/env bash
# 빌드할 앱 목록을 정하고 앱마다 build_app.sh 를 실행합니다.
# - 수동 실행: 입력한 앱 1개 (force 옵션 반영)
# - 정해진 시각: M5/apps/* 중 내용이 바뀐 앱만
set -u
PRIV="$GITHUB_WORKSPACE/_m5"
APPS=()
FORCE="false"

if [ "${EVENT_NAME:-}" = "workflow_dispatch" ]; then
  APP="${APP_INPUT:-ad-battle}"
  if ! [[ "$APP" =~ ^[a-z0-9][a-z0-9-]{0,40}$ ]]; then
    echo "::error::앱 이름 형식이 올바르지 않습니다(소문자/숫자/하이픈만)"
    exit 1
  fi
  APPS=("$APP")
  FORCE="${FORCE_INPUT:-false}"
else
  for d in "$PRIV"/apps/*/; do
    [ -f "${d}app.properties" ] && APPS+=("$(basename "$d")")
  done
fi

if [ "${#APPS[@]}" -eq 0 ]; then
  echo "빌드할 앱이 없습니다."
  exit 0
fi

RC=0
for app in "${APPS[@]}"; do
  bash "$GITHUB_WORKSPACE/scripts/build_app.sh" "$app" "$FORCE" || RC=1
done
exit "$RC"
