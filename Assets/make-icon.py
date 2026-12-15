#!/usr/bin/env python3
"""Canvas_DDL 图标生成器。

三件事分开做，别混：

1. App 大图标（Assets/AppIcon.icns）
   深海军蓝渐变底 + 白色作业卡（薄荷色标题条 + 三行条目）+ 右下角薄荷色倒计时圆盘。
   底板与内容分两层生成，内容按「肉眼可见的亮部」包围盒居中，再用 ICON_DX/ICON_DY 微调。

2. 菜单栏图标（Assets/MenuBarIcon.png / @2x）
   日历：圆角机身 + 实心顶栏 + 两个挂环 + 2×3 日期点。模板图（黑+alpha），
   系统按浅色/深色菜单栏自动着色。

3. 调校页素材（Assets/tuner/）
   把底板与内容分别导出，供 tune.html 里左右上下平移试位。

一个 macOS 26 上的坑：App 图标必须画满整幅、四角切直角，系统才会裁成原生圆角
squircle 并加玻璃描边；自己先画圆角 + 留白，会被当成插画塞进浅色底板里。

纯本地绘制，不联网、不引入第三方素材。
用法：python3 Assets/make-icon.py
"""

import math
import os
import subprocess
import sys

import numpy as np
from PIL import Image, ImageChops, ImageDraw, ImageFilter

HERE = os.path.dirname(os.path.abspath(__file__))
UNIT = 1024                      # App 图标设计坐标系边长
SS = 4                           # 超采样倍数
N = UNIT * SS

# App 图标配色
NAVY_TOP = (0x25, 0x3D, 0x5C)
NAVY_BOTTOM = (0x0C, 0x17, 0x25)
MINT = (0x34, 0xD3, 0x99)
MINT_GLOW = (0x2D, 0xD4, 0xBF)
CARD = (0xF7, 0xFA, 0xFC)
INK = (0x1E, 0x29, 0x3B)
LINE_DARK = (0x33, 0x41, 0x55)
LINE_LIGHT = (0x94, 0xA3, 0xB8)
SEP = (0x10, 0x1D, 0x2B)

# 菜单栏配色（点位方块版本沿用参考图实测值）
TILE = (0x3F, 0x40, 0x42)
TILE_LIGHT = (0xE1, 0xE1, 0xE2)
DOT = (0xF9, 0xF9, 0xFA)
HEAD_PLATE = (0x2E, 0xBA, 0x87)     # 彩色版顶栏（比 Mint 深一档，浅色/深色栏都稳）
RING = (0x9D, 0xA3, 0xA9)           # 彩色版挂环（金属灰）

# 构图参数
MARGIN = float(os.environ.get("ICON_MARGIN_UNITS", "0"))     # 0 = 满幅，圆角交给系统
RADIUS = float(os.environ.get("ICON_RADIUS_UNITS", "0"))
ART_SCALE = float(os.environ.get("ICON_ART_SCALE", "1.12"))  # 前景整体缩放
# 手工位移（1024 设计单位）——用户在对位页定稿：内容中心 (583,576)，即 +71/+64
ART_DX = float(os.environ.get("ICON_DX", "71"))
ART_DY = float(os.environ.get("ICON_DY", "64"))
MENUBAR_STYLE = os.environ.get("MENUBAR_STYLE", "calendar")


def u(v):
    return int(round(v * SS))


def rounded_mask(n, box, radius):
    m = Image.new("L", (n, n), 0)
    ImageDraw.Draw(m).rounded_rectangle(box, radius=radius, fill=255)
    return m


def rounded_layer(n, box, radius, fill):
    """抗锯齿圆角块（RGBA，fill 必须 4 元组）"""
    layer = Image.new("RGBA", (n, n), (0, 0, 0, 0))
    ImageDraw.Draw(layer).rounded_rectangle(box, radius=radius, fill=fill)
    return layer


def grid_centers(lo, hi, count):
    """把 [lo, hi] 均分成 count 格，返回每格中心；相邻间距相等，两端留白 = 半格。"""
    step = (hi - lo) / float(count)
    return [lo + step * (i + 0.5) for i in range(count)]


def bg_mask(n):
    box = (u(MARGIN), u(MARGIN), u(UNIT - MARGIN), u(UNIT - MARGIN))
    radius = u(RADIUS)
    if radius:
        return rounded_mask(n, box, radius)
    m = Image.new("L", (n, n), 0)
    ImageDraw.Draw(m).rectangle(box, fill=255)
    return m


def top_highlight(canvas, n, alpha=46, width=3):
    """沿边缘一圈细白线，只有上半部分可见"""
    box = (u(MARGIN), u(MARGIN), u(UNIT - MARGIN), u(UNIT - MARGIN))
    hl = Image.new("RGBA", (n, n), (0, 0, 0, 0))
    ImageDraw.Draw(hl).rounded_rectangle(box, radius=u(RADIUS),
                                         outline=(255, 255, 255, alpha), width=u(width))
    grad = Image.new("L", (n, n), 0)
    gd = ImageDraw.Draw(grad)
    for i in range(u(UNIT)):
        gd.line([(0, i), (n, i)], fill=int(255 * max(0.0, 1 - i / u(600))))
    hl.putalpha(ImageChops.multiply(hl.getchannel("A"), grad))
    canvas.alpha_composite(hl)


def fit_and_center(content, n, scale):
    """先按画布中心缩放，再按「肉眼可见的亮部」包围盒居中。

    不能用纯 alpha 包围盒：圆盘外面有一圈与背景近色的深色描边，会把几何包围盒
    往右下拽，看起来反而偏左上。这里只认 alpha 实心且亮度够的像素（白卡 + 薄荷）。
    """
    if scale != 1.0:
        c0 = n / 2.0
        content = content.transform(
            (n, n), Image.AFFINE,
            (1 / scale, 0, c0 - c0 / scale, 0, 1 / scale, c0 - c0 / scale),
            resample=Image.BICUBIC)

    alpha = content.getchannel("A").point(lambda v: 255 if v >= 250 else 0)
    bright = content.convert("L").point(lambda v: 255 if v >= 120 else 0)
    bbox = ImageChops.multiply(alpha, bright).getbbox()
    if not bbox:
        return content
    cx, cy = (bbox[0] + bbox[2]) / 2.0, (bbox[1] + bbox[3]) / 2.0
    dx, dy = int(round(n / 2.0 - cx)), int(round(n / 2.0 - cy))
    out = Image.new("RGBA", (n, n), (0, 0, 0, 0))
    out.paste(content, (dx, dy), content)
    return out


# ------------------------------------------------------------------ App 图标

def build_plate(n=N):
    """底板：海军蓝渐变 + 斜向打光 + 薄荷柔光 + 边缘高光"""
    canvas = Image.new("RGBA", (n, n), (0, 0, 0, 0))
    ys = np.linspace(0.0, 1.0, n)[:, None]
    grad = np.zeros((n, n, 3), dtype=np.float64)
    for i in range(3):
        grad[:, :, i] = NAVY_TOP[i] + (NAVY_BOTTOM[i] - NAVY_TOP[i]) * ys
    xx, yy = np.meshgrid(np.linspace(0, 1, n), np.linspace(0, 1, n))
    light = np.clip(1.16 - 0.34 * (xx * 0.55 + yy * 0.85), 0.78, 1.16)[:, :, None]
    grad = np.clip(grad * light, 0, 255)
    dist = np.sqrt((xx - 0.26) ** 2 + (yy - 0.16) ** 2)
    glow = np.exp(-((dist / 0.52) ** 2))[:, :, None] * 0.30
    grad = grad * (1 - glow) + np.array(MINT_GLOW, dtype=np.float64)[None, None, :] * glow
    bg = Image.fromarray(np.clip(grad, 0, 255).astype(np.uint8), "RGB").convert("RGBA")
    bg.putalpha(bg_mask(n))
    canvas.alpha_composite(bg)
    top_highlight(canvas, n)
    return canvas


def build_art(n=N):
    """前景内容：白卡 + 薄荷标题条 + 三行条目 + 右下角时钟圆盘（已缩放+居中+微调）"""
    content = Image.new("RGBA", (n, n), (0, 0, 0, 0))
    d = ImageDraw.Draw(content)

    cx0, cy0, cw, ch = 246, 168, 404, 474
    cx1, cy1 = cx0 + cw, cy0 + ch
    card_r = u(58)

    sh = rounded_layer(n, (u(cx0 + 4), u(cy0 + 24), u(cx1 + 4), u(cy1 + 24)), card_r,
                       (0, 0, 0, 105))
    content.alpha_composite(sh.filter(ImageFilter.GaussianBlur(u(26))))
    content.alpha_composite(
        rounded_layer(n, (u(cx0), u(cy0), u(cx1), u(cy1)), card_r, CARD + (255,)))

    band = Image.new("RGBA", (n, n), (0, 0, 0, 0))
    ImageDraw.Draw(band).rectangle((u(cx0), u(cy0), u(cx1), u(cy0 + 92)), fill=MINT + (255,))
    card_mask = rounded_mask(n, (u(cx0), u(cy0), u(cx1), u(cy1)), card_r)
    band.putalpha(ImageChops.multiply(band.getchannel("A"), card_mask))
    content.alpha_composite(band)

    for x, y, w, color in [(cx0 + 44, cy0 + 150, 208, LINE_DARK),
                           (cx0 + 44, cy0 + 228, 246, LINE_LIGHT),
                           (cx0 + 44, cy0 + 306, 152, LINE_LIGHT)]:
        d.rounded_rectangle((u(x), u(y), u(x + w), u(y + 30)), radius=u(15), fill=color + (255,))

    bx, by, br = 668, 618, 122
    d.ellipse((u(bx - br - 17), u(by - br - 17), u(bx + br + 17), u(by + br + 17)),
              fill=SEP + (255,))
    d.ellipse((u(bx - br), u(by - br), u(bx + br), u(by + br)), fill=MINT + (255,))

    def hand(angle_deg, length, width):
        th = math.radians(angle_deg - 90)
        d.line((u(bx), u(by), u(bx + length * math.cos(th)), u(by + length * math.sin(th))),
               fill=INK + (255,), width=u(width))

    hand(58, br * 0.72, 10)
    hand(-58, br * 0.50, 12)
    d.ellipse((u(bx - 9), u(by - 9), u(bx + 9), u(by + 9)), fill=INK + (255,))

    out = fit_and_center(content, n, ART_SCALE)
    if ART_DX or ART_DY:
        moved = Image.new("RGBA", (n, n), (0, 0, 0, 0))
        moved.paste(out, (u(ART_DX), u(ART_DY)), out)
        out = moved
    return out


def build_app_icon():
    canvas = build_plate(N)
    canvas.alpha_composite(build_art(N))
    return canvas


def visible_bbox(img):
    """肉眼可见亮部（alpha 实心且亮度≥120）的包围盒，单位=该图自身像素"""
    alpha = img.getchannel("A").point(lambda v: 255 if v >= 250 else 0)
    bright = img.convert("L").point(lambda v: 255 if v >= 120 else 0)
    return ImageChops.multiply(alpha, bright).getbbox()


# ------------------------------------------------------------------ 菜单栏图标

def build_menubar_calendar(scale, style="calendar"):
    """日历图标。style:
    calendar  — 圆角机身 + 实心顶栏 + 挂环 + 2×3 日期点（模板图，系统着色）
    outline   — 只描边 + 分隔线 + 挂环 + 2×3 日期点（更轻）
    plate     — 参考图那种彩色三层（深块 + 浅卡 + 深顶栏 + 浅点）
    """
    pt = 18.0
    n = int(round(pt * scale))
    big = n * SS
    img = Image.new("RGBA", (big, big), (0, 0, 0, 0))

    def P(v):
        return v * SS * (big / (pt * SS))   # 1pt → big 空间像素

    ink = (0, 0, 0, 255)
    body = (P(1.8), P(3.9), P(16.2), P(16.3))
    r = P(2.7)
    lw = max(2, int(round(P(1.35))))    # 描边向内占用，内框要扣掉这一档

    if style == "plate":
        t0, t1 = P(0.6), P(pt - 0.6)
        c0, c1 = t0 + P(1.5), t1 - P(1.5)
        card_r = P(2.6)
        hh = P(5.2)                      # 顶栏高度

        d0 = ImageDraw.Draw(img)
        d0.rounded_rectangle((t0, t0, t1, t1), radius=P(3.8), fill=TILE + (255,))
        # 主体只画顶栏以下（顶部两角被顶栏覆盖），再叠「圆角顶 + 平底」的顶栏
        d0.rounded_rectangle((c0, c0 + hh - card_r, c1, c1), radius=card_r,
                             fill=TILE_LIGHT + (255,))
        head = rounded_layer(big, (c0, c0, c1, c1), card_r, HEAD_PLATE + (255,))
        clip = Image.new("L", (big, big), 0)
        ImageDraw.Draw(clip).rectangle((c0 - 2, c0 - 2, c1 + 2, c0 + hh), fill=255)
        head.putalpha(ImageChops.multiply(head.getchannel("A"), clip))
        img.alpha_composite(head)

        dr = ImageDraw.Draw(img)
        # 挂环：细一点、金属灰，跨在浅卡上沿
        for rx in (P(6.1), P(11.9)):
            dr.rounded_rectangle((rx - P(0.55), c0 - P(1.35), rx + P(0.55), c0 + P(2.0)),
                                 radius=P(0.55), fill=RING + (255,))
        # 日期点 2×3
        sx0, sx1 = c0 + P(2.1), c1 - P(2.1)
        for y in (c0 + P(7.9), c0 + P(10.9)):
            for i in range(3):
                x = sx0 + (sx1 - sx0) * i / 2.0
                rr = P(0.8)
                dr.ellipse((x - rr, y - rr, x + rr, y + rr), fill=DOT + (255,))
        return img.resize((n, n), Image.LANCZOS)

    if style == "outline":
        band_h, sep_y = None, P(7.2)
    else:
        band_h, sep_y = P(7.0), None

    # 实心顶栏（裁剪在机身内）
    if band_h:
        band = Image.new("RGBA", (big, big), (0, 0, 0, 0))
        ImageDraw.Draw(band).rectangle((body[0], body[1], body[2], band_h), fill=ink)
        mask = rounded_mask(big, body, r)
        band.putalpha(ImageChops.multiply(band.getchannel("A"), mask))
        img.alpha_composite(band)

    d = ImageDraw.Draw(img)
    d.rounded_rectangle(body, radius=r, outline=ink, width=lw)

    if sep_y:
        d.line((body[0] + P(0.2), sep_y, body[2] - P(0.2), sep_y), fill=ink, width=lw)

    # 日期点：把顶栏以下的「内框」均分 3 列 × 2 行，点落在每格中心。
    # 这样点距相等，且到四条边的留白都等于半个格距；旧版按 0.32/0.70 拍比例，
    # 上边距 2.98、下边距 1.44，肉眼一看就觉得挤在下面。
    top = band_h if band_h else sep_y + lw / 2.0
    cols = grid_centers(body[0] + lw, body[2] - lw, 3)
    rows = grid_centers(top, body[3] - lw, 2)
    rr = P(0.92)
    for y in rows:
        for x in cols:
            d.ellipse((x - rr, y - rr, x + rr, y + rr), fill=ink)

    # 挂环：与最外两列的日期点对齐，跨在机身上沿
    for rx in (cols[0], cols[2]):
        d.rounded_rectangle((rx - P(0.7), P(1.5), rx + P(0.7), body[1] + P(0.8)),
                            radius=P(0.7), fill=ink)

    return img.resize((n, n), Image.LANCZOS)


def build_menubar(scale):
    if MENUBAR_STYLE == "dots":
        return build_menubar_dots(scale)
    return build_menubar_calendar(scale, MENUBAR_STYLE)


def build_menubar_dots(scale):
    """旧版点位方块（保留备用）"""
    pt = 18.0
    n = int(round(pt * scale))
    k = n * SS / pt
    img = Image.new("RGBA", (n * SS, n * SS), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)

    def P(v):
        return v * k

    t0, t1 = P(0.9), P(pt - 0.9)
    d.rounded_rectangle((t0, t0, t1, t1), radius=P(3.4), fill=TILE + (255,))
    pad = (t1 - t0) * 0.11
    c0, c1 = t0 + pad, t1 - pad
    d.rounded_rectangle((c0, c0, c1, c1), radius=P(2.6), fill=TILE_LIGHT + (255,))
    ipad = (c1 - c0) * 0.105
    p0, p1 = c0 + ipad, c1 - ipad
    d.rounded_rectangle((p0, p0, p1, p1), radius=P(2.0), fill=TILE + (255,))
    span = p1 - p0
    mid = P(9.0)
    gap = span * 0.245
    r = span * 0.135 / 2
    for iy in (-1, 0, 1):
        for ix in (-1, 0, 1):
            cx, cy = mid + ix * gap, mid + iy * gap
            d.ellipse((cx - r, cy - r, cx + r, cy + r), fill=DOT + (255,))
    return img.resize((n, n), Image.LANCZOS)


# ------------------------------------------------------------------ 组装

def export_tuner_assets(master, art):
    """导出调校页素材：底板（512）+ 内容（1024）+ 菜单栏三种候选（8× = 144px）"""
    out = os.path.join(HERE, "tuner")
    os.makedirs(out, exist_ok=True)
    plate_path = os.path.join(out, "plate.png")
    art_path = os.path.join(out, "content.png")

    # 底板 = 纯底板重绘（不去擦内容，避免边缘残影）；512 足够，渐变可放大
    build_plate(UNIT).resize((512, 512), Image.LANCZOS).save(plate_path)
    art.resize((UNIT, UNIT), Image.LANCZOS).save(art_path)

    for style in ("calendar", "outline", "plate"):
        build_menubar_calendar(8, style).save(os.path.join(out, f"mb-{style}.png"))

    flat = art.resize((UNIT, UNIT), Image.LANCZOS)
    box_all = visible_bbox(flat)
    # 白卡本体（RGB 全高的近白像素），用于"按卡片居中"预设
    a = np.array(flat.convert("RGBA")).astype(int)
    white = (a[:, :, 0] > 195) & (a[:, :, 1] > 195) & (a[:, :, 2] > 195) & (a[:, :, 3] > 250)
    ys, xs = np.nonzero(white)
    box_card = [int(xs.min()), int(ys.min()), int(xs.max()), int(ys.max())]

    import json
    meta = {"bbox_all": list(box_all), "bbox_card": box_card, "unit": UNIT}
    with open(os.path.join(out, "meta.json"), "w") as f:
        json.dump(meta, f)

    print(f"tuner 素材: {out}  可见 bbox={box_all}  白卡 bbox={box_card}")
    return out, box_all


def main():
    print("绘制 App 图标 1024 母版…")
    master = build_app_icon()

    iconset = os.path.join(HERE, "AppIcon.iconset")
    subprocess.run(["rm", "-rf", iconset], check=True)
    os.makedirs(iconset, exist_ok=True)
    for base, mult in [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2),
                       (256, 1), (256, 2), (512, 1), (512, 2)]:
        px = base * mult
        name = f"icon_{base}x{base}{'@2x' if mult == 2 else ''}.png"
        master.resize((px, px), Image.LANCZOS).save(os.path.join(iconset, name))

    icns = os.environ.get("ICON_OUT_ICNS", os.path.join(HERE, "AppIcon.icns"))
    os.makedirs(os.path.dirname(icns), exist_ok=True)
    subprocess.run(["iconutil", "-c", "icns", iconset, "-o", icns], check=True)
    subprocess.run(["rm", "-rf", iconset], check=True)
    print("已生成", icns)

    for scale, suffix in ((1, ""), (2, "@2x")):
        path = os.path.join(HERE, f"MenuBarIcon{suffix}.png")
        build_menubar(scale).save(path)
        print("已生成", path)

    export_tuner_assets(master, build_art(N))

    master.resize((512, 512), Image.LANCZOS).save("/tmp/canvas_ddl-icon-512.png")
    master.resize((32, 32), Image.LANCZOS).save("/tmp/canvas_ddl-icon-32.png")
    print("预览: /tmp/canvas_ddl-icon-512.png")


if __name__ == "__main__":
    sys.exit(main())
