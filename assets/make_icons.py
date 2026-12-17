#!/usr/bin/env python3
"""FinderCut 图标生成脚本
用法：python3 assets/make_icons.py
输入：assets/icon_raw.png （AI 生成的 1536 透明底圆角方形图）
输出：
  assets/AppIcon_1024.png            规范化的 1024 主图标（squircle 占 80.5%）
  assets/FinderCut.iconset/*.png     iconset（10 个尺寸）
  assets/FinderCut.icns              macOS 应用图标
  assets/MenuBarIconTemplate.png     菜单栏模板图标 18pt
  assets/MenuBarIconTemplate@2x.png  菜单栏模板图标 36px
  assets/preview_menubar_360.png     菜单栏图标放大预览（黑/白底）
"""
import os
from PIL import Image, ImageDraw

ROOT = os.path.dirname(os.path.abspath(__file__))


def build_app_icon():
    raw = Image.open(os.path.join(ROOT, "icon_raw.png")).convert("RGBA")
    # 1. 清除半透明噪点
    px = raw.load()
    for y in range(raw.height):
        for x in range(raw.width):
            r, g, b, a = px[x, y]
            if a < 24:
                px[x, y] = (0, 0, 0, 0)
    # 2. 裁出圆角方形本体，放到 1024 画布上占 824px（macOS 图标规范：四周各留 100px）
    box = raw.getchannel("A").getbbox()
    body = raw.crop(box).resize((824, 824), Image.LANCZOS)
    master = Image.new("RGBA", (1024, 1024), (0, 0, 0, 0))
    master.paste(body, ((1024 - 824) // 2, (1024 - 824) // 2), body)
    master.save(os.path.join(ROOT, "AppIcon_1024.png"))

    # 3. iconset
    iconset = os.path.join(ROOT, "FinderCut.iconset")
    os.makedirs(iconset, exist_ok=True)
    sizes = [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2),
             (256, 1), (256, 2), (512, 1), (512, 2)]
    for base, scale in sizes:
        p = base * scale
        img = master.resize((p, p), Image.LANCZOS)
        name = f"icon_{base}x{base}{'@2x' if scale == 2 else ''}.png"
        img.save(os.path.join(iconset, name))
    return master


def build_menubar_template():
    S = 8          # 超采样倍数
    N = 18 * S     # 144
    img = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    K = (0, 0, 0, 255)

    def sc(pt):
        return (pt[0] * S, pt[1] * S)

    def line(p1, p2, w):
        d.line([sc(p1), sc(p2)], fill=K, width=int(w * S))
        r = w * S / 2
        for p in (p1, p2):
            cx, cy = sc(p)
            d.ellipse([cx - r, cy - r, cx + r, cy + r], fill=K)

    # 两片刀刃（交叉）
    line((6.4, 11.9), (14.7, 2.7), 1.45)
    line((11.6, 11.9), (3.3, 2.7), 1.45)
    # 两个指环（描边圆）
    for cx, cy in [(5.4, 14.1), (12.6, 14.1)]:
        r, w = 2.25, 1.35
        d.ellipse([(cx - r) * S, (cy - r) * S, (cx + r) * S, (cy + r) * S],
                  outline=K, width=int(w * S))
    # 交叉点铆钉
    cx, cy, r = 9.0, 8.95, 0.85
    d.ellipse([(cx - r) * S, (cy - r) * S, (cx + r) * S, (cy + r) * S], fill=K)

    icon = img.resize((18, 18), Image.LANCZOS)
    icon.save(os.path.join(ROOT, "MenuBarIconTemplate.png"))
    icon2 = img.resize((36, 36), Image.LANCZOS)
    icon2.save(os.path.join(ROOT, "MenuBarIconTemplate@2x.png"))

    # 预览图：左白底（浅色菜单栏），右深色底（深色菜单栏），各放大到 180px
    big = img.resize((180, 180), Image.LANCZOS)
    alpha = big.getchannel("A")
    black_panel = Image.new("RGBA", (180, 180), (30, 30, 30, 255))
    white_glyph = Image.new("RGBA", (180, 180), (255, 255, 255, 0))
    white_glyph.putalpha(alpha)
    black_panel.paste(white_glyph, (0, 0), white_glyph)
    canvas = Image.new("RGBA", (360, 180), (250, 250, 250, 255))
    canvas.paste(big, (0, 0), big)
    canvas.paste(black_panel, (180, 0))
    canvas.save(os.path.join(ROOT, "preview_menubar_360.png"))


if __name__ == "__main__":
    master = build_app_icon()
    build_menubar_template()
    master.resize((256, 256), Image.LANCZOS).save(os.path.join(ROOT, "preview_icon_256.png"))
    print("done")