import os, re, sys, glob, time, traceback
from gradio_client import Client
SPACES = ["Qwen/Qwen-Image-Edit-2509", "black-forest-labs/FLUX.1-Kontext-Dev", "Qwen/Qwen-Image-Edit"]  # 공식 Space만 (무료 GPU 하루 약 3.5분)
tok = os.environ.get("HF_TOKEN") or None
TRUSTED = ("Qwen/", "black-forest-labs/")  # HF_TOKEN 은 공식 제작사 Space 에만 전송
def T(s): return tok if s.startswith(TRUSTED) else None
if os.environ.get("MODE") == "probe":
    for s in SPACES:
        try:
            c = Client(s, token=T(s), verbose=False)
            print("=====", s); c.view_api(print_info=True)
        except Exception as e:
            print("=====", s, "FAIL", repr(e)[:300])
    sys.exit(0)

# ---------- 생성 ----------
from gradio_client import handle_file
from PIL import Image
from rembg import remove, new_session

POSE_PROMPT = {
    "atk": "dynamic attack pose, lunging forward and swinging the weapon",
    "combo": "rapid consecutive slash combo, spinning motion, motion blur trails on the weapon",
    "heal": "casting a healing spell, glowing soft green light around the body, calm standing pose",
    "ult": "ultimate finishing move, low wide stance, powerful glowing energy slash",
}
BASE = ("Same character, same face, same outfit, same photorealistic style. {p}. "
        "Full body, facing right, plain pure white background, no text.")

def find_endpoint(c):
    api = c.view_api(print_info=False, return_format="dict")
    for name, ep in api.get("named_endpoints", {}).items():
        ps = ep.get("parameters", [])
        img = [p for p in ps if "image" in str(p.get("type", "")).lower() or "file" in str(p.get("python_type", {})).lower()]
        txt = [p for p in ps if p.get("parameter_name", "").lower() in ("prompt", "text", "instruction")]
        if img and txt:
            return name, img[0], txt[0], ps
    return None

def first_file(r):
    if isinstance(r, str) and os.path.exists(r): return r
    if isinstance(r, dict):
        for k in ("path", "image", "value", "name"):
            if k in r:
                f = first_file(r[k])
                if f: return f
    if isinstance(r, (list, tuple)):
        for x in r:
            f = first_file(x)
            if f: return f
    return None

def fit(im):
    bb = im.getchannel("A").point(lambda v: 255 if v > 8 else 0).getbbox()
    im = im.crop(bb)
    W, H = 512, 768; s = min((W - 24) / im.width, (H - 24) / im.height)
    im = im.resize((int(im.width * s), int(im.height * s)), Image.LANCZOS)
    out = Image.new("RGBA", (W, H), (0, 0, 0, 0)); out.paste(im, ((W - im.width) // 2, H - 12 - im.height), im)
    return out

def main():
    poses = [p for p in (os.environ.get("POSES") or "atk,combo,heal,ult").split(",") if p in POSE_PROMPT]
    want = [c for c in os.environ.get("CHARS", "").split(",") if c]
    over = os.environ.get("OVERWRITE") == "true"
    jobs = []
    for d in glob.glob("_m5/apps/*/app/src/main/res/drawable-nodpi"):
        for f in sorted(glob.glob(d + "/char_*.png") + glob.glob(d + "/char_*.webp")):
            cid = os.path.splitext(os.path.basename(f))[0][5:]
            if cid == "boss" or re.search(r"_s\d+_\d+$", cid) or cid.endswith("_face") or any(cid.endswith("_" + p) for p in POSE_PROMPT): continue
            if want and cid not in want: continue
            for p in poses:
                dst = f"{d}/char_{cid}_{p}.webp"
                if over or not (os.path.exists(dst) or os.path.exists(dst[:-5] + ".png")): jobs.append((f, p, dst))
    print("작업 수:", len(jobs))
    if not jobs: return
    sess = new_session("isnet-general-use")
    clients = []
    for s in SPACES:
        try:
            c = Client(s, token=T(s), verbose=False); ep = find_endpoint(c)
            if ep: clients.append((s, c, ep)); print("사용 가능:", s, ep[0], [q.get("parameter_name") for q in ep[3]])
        except Exception as e:
            print("연결 실패:", s, repr(e)[:200])
    if not clients: sys.exit("사용 가능한 Space 없음")
    done = fail = 0
    for src, pose, dst in jobs:
        ok = False
        for s, c, (name, ip, tp, ps) in clients:
            try:
                kw = {ip["parameter_name"]: handle_file(src), tp["parameter_name"]: BASE.format(p=POSE_PROMPT[pose])}
                for q in ps:  # 단계 수를 줄여 무료 GPU 사용량 절약
                    n = q.get("parameter_name", "")
                    if n in ("num_inference_steps", "steps"): kw[n] = 8
                    if n == "randomize_seed": kw[n] = True
                r = c.predict(api_name=name, **kw)
                f = first_file(r)
                if not f: raise RuntimeError("결과 파일 없음: " + str(r)[:200])
                im = remove(Image.open(f).convert("RGBA"), session=sess)
                fit(im).save(dst, "WEBP", quality=85, method=6)
                print("완료:", os.path.basename(dst), "←", s); ok = True; break
            except Exception as e:
                print("실패:", os.path.basename(dst), s, repr(e)[:300])
                if "quota" in str(e).lower():
                    print("오늘 무료 GPU 사용량 소진 → 다음 예약 실행에서 이어서 생성"); print(f"생성 {done}"); return
        done += ok; fail += (not ok)
    print(f"생성 {done} / 실패 {fail}")

main()
