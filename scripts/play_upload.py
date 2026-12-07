"""Google Play 자동 업로드: AAB 를 지정 트랙(기본 production)에 올리고 출시까지 완료.
사용법: play_upload.py <서비스계정.json> <패키지명> <aab경로> [트랙]
비밀 정보(키 내용)는 절대 출력하지 않음."""
import sys
from google.oauth2 import service_account
from googleapiclient.discovery import build
from googleapiclient.http import MediaFileUpload

if sys.argv[1] == "maxvc":  # Play 에 이미 쓰인 가장 큰 versionCode 출력
    key, pkg = sys.argv[2:4]
    cred = service_account.Credentials.from_service_account_file(key, scopes=["https://www.googleapis.com/auth/androidpublisher"])
    e = build("androidpublisher", "v3", credentials=cred, cache_discovery=False).edits()
    eid = e.insert(packageName=pkg, body={}).execute()["id"]
    codes = [int(b["versionCode"]) for b in e.bundles().list(packageName=pkg, editId=eid).execute().get("bundles", [])]
    e.delete(packageName=pkg, editId=eid).execute()
    print(max(codes or [0])); sys.exit(0)
key, pkg, aab = sys.argv[1:4]
track = sys.argv[4] if len(sys.argv) > 4 else "production"
cred = service_account.Credentials.from_service_account_file(key, scopes=["https://www.googleapis.com/auth/androidpublisher"])
api = build("androidpublisher", "v3", credentials=cred, cache_discovery=False).edits()
eid = api.insert(packageName=pkg, body={}).execute()["id"]
vc = api.bundles().upload(packageName=pkg, editId=eid,
                          media_body=MediaFileUpload(aab, mimetype="application/octet-stream", resumable=True)).execute()["versionCode"]
api.tracks().update(packageName=pkg, editId=eid, track=track, body={"track": track, "releases": [{
    "versionCodes": [str(vc)], "status": "completed",
    "releaseNotes": [{"language": "ko-KR", "text": "새로운 기능과 개선 사항이 적용되었습니다."}]}]}).execute()
api.commit(packageName=pkg, editId=eid).execute()
print(f"Play 업로드 완료: versionCode {vc} → {track}")
