# M5-io (공개 빌드 저장소)

이 저장소는 **빌드 서버 역할만** 합니다. 앱 소스, 서명키, 비밀번호는 여기에 두지 않습니다.

| 구분 | 위치 |
|---|---|
| 앱 소스 / 서명키 / 비밀번호 / 매뉴얼 / 빌드 결과(APK, AAB) | **M5 (비공개)** |
| 빌드 워크플로, 보안 검사, 개인정보처리방침 페이지 | **M5-io (공개, 이 저장소)** |

## 동작 방식
1. Actions 탭 → `build-app` → **Run workflow** (수동) 또는 매시 17분(UTC) 자동 확인
2. `scripts/guard.sh` 보안 검사: 키스토어/비밀번호/앱 소스/실제 광고 ID/토큰이 있거나, 외부 트리거(PR 등)가 추가되어 있으면 **빌드 실패**
3. `M5_TOKEN` 으로 비공개 저장소 M5를 임시로 가져와 빌드
4. 결과물(APK·AAB)과 빌드 로그는 **M5/releases/<앱>/** 으로 되돌려 보냄 (공개 쪽에는 남기지 않음)

## 안전 장치
- 트리거: `workflow_dispatch`(수동) + `schedule`(정해진 시각)만 허용 → 외부인의 PR/이슈로 실행되지 않음
- 공개 로그에는 Gradle 출력을 찍지 않음 (소스 조각 노출 방지)
- 서명 비밀번호는 로그에서 마스킹 처리
- Gradle 캐시/작업 요약 비활성화

## 문서 (GitHub Pages)
- `docs/privacy-ad-battle.html` — 개인정보처리방침
- `docs/delete-account-ad-battle.html` — 계정 삭제 안내

Settings → Pages → Branch: `main` / Folder: `/docs` 로 게시하면 아래 주소가 열립니다.
`https://tlsgusdlf33.github.io/m5-io/privacy-ad-battle.html`

## PC 프로그램과 점검
- `apps/<앱>/pc/package.json` 이 있는 앱은 안드로이드 빌드 뒤 `pc` 작업(Windows)이 이어서 단일 exe(설치 없이 실행)를 만들고, 그 exe 로 자체 점검을 통과해야 같은 Release 에 올립니다. 결과: `M5/releases/<앱>/pc/`
- 같은 앱은 `android_test` 작업이 APK 를 에뮬레이터에 설치해 점검합니다. 결과: `M5/releases/<앱>/android-test/`
- `docs/privacy-hm-office.html` — HM OFFICE TOOLS 개인정보처리방침
