"""업로드된 한글 이름 캐릭터 이미지를 앱 규격으로 자동 변환.
예) '하나 전투모션-필살.png' → char_hana_ult.png (배경 제거, 512x768, 오른쪽 기준)
사용: python import_art.py <drawable-nodpi 폴더>  → 변환한 파일 수 출력"""
import sys, os, glob, re
D = sys.argv[1]
NAMES = [("카이 프라임", "kai_prime"), ("카이프라임", "kai_prime"), ("카이", "kai"), ("리나", "rina"), ("쉐도", "shade"),
         ("하나", "hana"), ("유키", "yuki"), ("루나", "luna"), ("리온", "rion"), ("마왕", "boss"), ("레이", "rei"), ("스칼렛", "scarlet"), ("빅터", "victor"), ("세라", "sera")]
POSES = [("ult", ["필살", "궁극", "일섬", "메테오", "ult"]), ("combo", ["연속", "연타", "콤보", "베기", "combo"]),
         ("heal", ["치유", "회복", "힐", "방벽", "방어", "시전", "heal"]), ("face", ["얼굴", "초상", "face"]),
         ("side", ["측면", "옆모습", "side"]), ("back", ["뒷면", "뒷모습", "후면", "back"]), ("hit", ["피격", "hit"]), ("death", ["사망", "쓰러", "death"]), ("idle", ["대기", "idle"]), ("atk", ["공격", "전투", "강타", "atk"]), ("", ["기본", "전신"])]
ok = re.compile(r"^[a-z0-9_]+\.[a-z0-9]+$")
files = [f for f in glob.glob(D + "/*") if os.path.isfile(f) and not ok.match(os.path.basename(f))
         and f.lower().endswith((".png", ".jpg", ".jpeg", ".webp"))]
jobs = []
for f in files:
    b = os.path.basename(f)
    if "배경" in b:  # 전투 배경 이미지: '배경.png' / '보스 배경.png'
        jobs.append((f, "bg_boss.png" if "보스" in b else "bg_battle.png", "bg")); continue
    cid = next((i for n, i in NAMES if n in b), None)
    st = re.search(r"스토리\s*(\d+)\s*-\s*(\d+)", b)
    if cid and st:  # '루나 스토리12-1.png' → char_luna_s12_1.png
        jobs.append((f, f"char_{cid}_s{st.group(1)}_{st.group(2)}.png", "story")); continue
    if cid and os.path.splitext(b)[0].strip() in [n for n, i in NAMES if i == cid]:
        jobs.append((f, f"char_{cid}.png", "")); continue
    pose = next((p for p, ks in POSES if any(k in b.lower() for k in ks)), None)
    if cid and pose is not None:
        jobs.append((f, f"char_{cid}{'_' + pose if pose else ''}.png", pose))
    else:
        print("::warning::이름으로 캐릭터/포즈를 알 수 없음:", b)
if not jobs:
    print(0); sys.exit(0)
from PIL import Image
from rembg import remove, new_session
sess = new_session("isnet-general-use")
def save(img, dst):  # 용량 절약: WebP(품질 85), 같은 이름 PNG 는 삭제(리소스 중복 방지)
    base = os.path.join(D, os.path.splitext(dst)[0])
    img.save(base + ".webp", "WEBP", quality=85, method=6)
    if os.path.exists(base + ".png"): os.remove(base + ".png")
for src, dst, pose in jobs:
    im = Image.open(src).convert("RGBA")
    if pose == "bg":  # 4:3 으로 가운데 자르고 1024x768
        r = 4 / 3; w, h = im.size
        cw, ch = (int(h * r), h) if w / h > r else (w, int(w / r))
        im = im.crop(((w - cw) // 2, (h - ch) // 2, (w - cw) // 2 + cw, (h - ch) // 2 + ch)).resize((1024, 768), Image.LANCZOS)
        save(im.convert("RGB"), dst); os.remove(src); continue
    if im.getchannel("A").getextrema()[0] == 255:  # 배경이 있으면 제거
        im = remove(im, session=sess)
    im = im.crop(im.getchannel("A").point(lambda v: 255 if v > 8 else 0).getbbox())
    W, H = (512, 512) if pose == "face" else (512, 768)
    s = min((W - 24) / im.width, (H - 24) / im.height)
    im = im.resize((int(im.width * s), int(im.height * s)), Image.LANCZOS)
    out = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    out.paste(im, ((W - im.width) // 2, (H - im.height) // 2 if pose == "face" else H - 12 - im.height), im)
    save(out, dst)
    os.remove(src)
    print("::notice::변환:", os.path.basename(src), "→", dst, file=sys.stderr)
print(len(jobs))
