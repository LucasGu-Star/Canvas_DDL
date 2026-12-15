#!/usr/bin/env python3
"""把 tune-template.html 里的占位符换成内嵌的 base64 图片，产出单文件 tune.html。

为什么要内嵌：预览面板打开本地 HTML 时，相对路径读图不一定可用，
base64 内联可以保证双击就有效、发给别人也能看。

用法：python3 Assets/bake-tuner.py
"""

import base64
import json
import os

HERE = os.path.dirname(os.path.abspath(__file__))
TUNER = os.path.join(HERE, "tuner")
OUT = os.path.join(os.path.dirname(HERE), "tune.html")


def data_uri(path):
    ext = os.path.splitext(path)[1].lstrip(".").lower()
    mime = "image/png" if ext == "png" else "image/jpeg"
    with open(path, "rb") as f:
        return f"data:{mime};base64," + base64.b64encode(f.read()).decode("ascii")


def main():
    with open(os.path.join(HERE, "tune-template.html"), encoding="utf-8") as f:
        html = f.read()

    with open(os.path.join(TUNER, "meta.json"), encoding="utf-8") as f:
        meta = json.load(f)

    subs = {
        "__PLATE__": data_uri(os.path.join(TUNER, "plate.png")),
        "__ART__": data_uri(os.path.join(TUNER, "content.png")),
        "__MB_CAL__": data_uri(os.path.join(TUNER, "mb-calendar.png")),
        "__MB_OUT__": data_uri(os.path.join(TUNER, "mb-outline.png")),
        "__MB_PLATE__": data_uri(os.path.join(TUNER, "mb-plate.png")),
        "__UNIT__": str(meta["unit"]),
        "__BBALL__": json.dumps(meta["bbox_all"]),
        "__BBCARD__": json.dumps(meta["bbox_card"]),
    }
    for k, v in subs.items():
        html = html.replace(k, v)

    with open(OUT, "w", encoding="utf-8") as f:
        f.write(html)
    print(f"已生成 {OUT}（{os.path.getsize(OUT) / 1024:.0f} KB）")


if __name__ == "__main__":
    main()
