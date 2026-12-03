import os, sys, glob, time, traceback
from gradio_client import Client
SPACES = ["Qwen/Qwen-Image-Edit-2509", "Qwen/Qwen-Image-Edit", "black-forest-labs/FLUX.1-Kontext-Dev", "multimodalart/Qwen-Image-Edit-Fast"]
tok = os.environ.get("HF_TOKEN") or None
if os.environ.get("MODE") == "probe":
    for s in SPACES:
        try:
            c = Client(s, token=tok, verbose=False)
            print("=====", s); c.view_api(print_info=True)
        except Exception as e:
            print("=====", s, "FAIL", repr(e)[:300])
    sys.exit(0)
