# -*- coding: utf-8 -*-
"""Compose social-media promo images from real in-game screenshots."""
import os
from PIL import Image, ImageDraw, ImageFont, ImageFilter

SRC = "artifacts/verification/ui-125-20261120"
OUT = "宣发"

NAVY = (13, 24, 33)
NAVY2 = (20, 36, 48)
GOLD = (206, 166, 88)
CREAM = (243, 236, 222)
DIM = (196, 205, 210)

BOLD = "C:/Windows/Fonts/msyhbd.ttc"
REG = "C:/Windows/Fonts/msyh.ttc"


def font(bold, size):
    return ImageFont.truetype(BOLD if bold else REG, size, index=0)


def cover(img, w, h):
    """Scale + center-crop so the image covers w*h without distortion."""
    iw, ih = img.size
    scale = max(w / iw, h / ih)
    nw, nh = int(iw * scale + 0.5), int(ih * scale + 0.5)
    img = img.resize((nw, nh), Image.LANCZOS)
    left = (nw - w) // 2
    top = (nh - h) // 2
    return img.crop((left, top, left + w, top + h))


def rounded(img, radius):
    mask = Image.new("L", img.size, 0)
    d = ImageDraw.Draw(mask)
    d.rounded_rectangle([0, 0, img.size[0] - 1, img.size[1] - 1], radius=radius, fill=255)
    out = img.convert("RGBA")
    out.putalpha(mask)
    return out


def text_shadow(draw, xy, s, fnt, fill, anchor="mm", shadow=(0, 0, 0, 180), off=2):
    x, y = xy
    draw.text((x + off, y + off), s, font=fnt, fill=shadow, anchor=anchor)
    draw.text((x, y), s, font=fnt, fill=fill, anchor=anchor)


def vertical_gradient(img, top_alpha, bottom_alpha, color=NAVY):
    overlay = Image.new("RGBA", img.size, (0, 0, 0, 0))
    d = ImageDraw.Draw(overlay)
    w, h = img.size
    for y in range(h):
        t = y / max(1, h - 1)
        # darken top and bottom, keep middle clearer
        edge = min(t / 0.28, (1 - t) / 0.22, 1.0)
        edge = max(0.0, edge)
        a = int(top_alpha * (1 - edge)) if t < 0.5 else int(bottom_alpha * (1 - edge))
        a = max(0, min(255, a))
        d.line([(0, y), (w, y)], fill=color + (a,))
    return Image.alpha_composite(img.convert("RGBA"), overlay)


def chips(draw, center_x, y, items, fnt):
    # measure
    pad_x, gap, pad_y = 22, 16, 12
    widths = [draw.textlength(t, font=fnt) + pad_x * 2 for t in items]
    total = sum(widths) + gap * (len(items) - 1)
    x = center_x - total / 2
    for t, wdt in zip(items, widths):
        box = [x, y, x + wdt, y + fnt.size + pad_y * 2]
        draw.rounded_rectangle(box, radius=(fnt.size + pad_y * 2) // 2,
                               outline=GOLD, width=2, fill=(24, 40, 52, 150))
        draw.text((x + wdt / 2, y + fnt.size / 2 + pad_y), t, font=fnt, fill=CREAM, anchor="mm")
        x += wdt + gap


def poster_vertical(name, shot, kicker, title, slogan, tags, caption=""):
    W, H = 1080, 1350
    canvas = Image.new("RGB", (W, H), NAVY)
    # subtle top glow
    glow = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    gd = ImageDraw.Draw(glow)
    gd.ellipse([-300, -500, W + 300, 500], fill=(30, 60, 80, 120))
    canvas = Image.alpha_composite(canvas.convert("RGBA"), glow)

    shot_img = Image.open(os.path.join(SRC, shot)).convert("RGB")
    panel_w = 1020
    panel_h = int(panel_w * shot_img.size[1] / shot_img.size[0])
    panel = rounded(cover(shot_img, panel_w, panel_h), 26)
    px, py = (W - panel_w) // 2, 372
    # shadow
    sh = Image.new("RGBA", (panel_w + 60, panel_h + 60), (0, 0, 0, 0))
    sd = ImageDraw.Draw(sh)
    sd.rounded_rectangle([30, 40, panel_w + 30, panel_h + 40], radius=30, fill=(0, 0, 0, 160))
    sh = sh.filter(ImageFilter.GaussianBlur(18))
    canvas.alpha_composite(sh, (px - 30, py - 30))
    canvas.alpha_composite(panel, (px, py))

    d = ImageDraw.Draw(canvas)
    cx = W // 2
    text_shadow(d, (cx, 96), kicker, font(True, 34), GOLD)
    text_shadow(d, (cx, 210), title, font(True, 132), CREAM)
    text_shadow(d, (cx, 316), slogan, font(True, 46), (232, 224, 208))
    # bottom block
    by = py + panel_h + 70
    if caption:
        text_shadow(d, (cx, by), caption, font(True, 44), CREAM)
        by += 74
    chips(d, cx, by, tags, font(True, 30))
    # footer
    d.text((cx, H - 34), "校园肉鸽卡牌 · 交大四年：DDL战争", font=font(False, 24),
           fill=DIM, anchor="mm")
    canvas.convert("RGB").save(os.path.join(OUT, name), quality=95)
    print("saved", name)


def fit_font(draw, s, bold, max_w, start, floor=40):
    size = start
    while size > floor:
        f = font(bold, size)
        if draw.textlength(s, font=f) <= max_w:
            return f
        size -= 4
    return font(bold, floor)


def poster_square(name, shot, big, sub, footnote):
    W, H = 1080, 1350
    img = cover(Image.open(os.path.join(SRC, shot)).convert("RGB"), W, H)
    # strong global darken + edge gradients so text is legible over busy art
    img = Image.alpha_composite(img.convert("RGBA"), Image.new("RGBA", (W, H), NAVY + (120,)))
    img = vertical_gradient(img, 235, 245, NAVY)
    d = ImageDraw.Draw(img)
    cx = W // 2
    big_f = fit_font(d, big, True, W - 220, 88)
    sub_f = fit_font(d, sub, True, W - 160, 46)
    # backing band behind the title block
    band = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    ImageDraw.Draw(band).rounded_rectangle(
        [70, 110, W - 70, 110 + big_f.size + sub_f.size + 96], radius=28, fill=(0, 0, 0, 110)
    )
    img = Image.alpha_composite(img, band)
    d = ImageDraw.Draw(img)
    text_shadow(d, (cx, 150 + big_f.size // 2), big, big_f, CREAM)
    text_shadow(d, (cx, 150 + big_f.size + 30 + sub_f.size // 2), sub, sub_f, GOLD)
    text_shadow(d, (cx, H - 150), footnote, font(True, 40), CREAM)
    img.convert("RGB").save(os.path.join(OUT, name), quality=95)
    print("saved", name)


def poster_wide(name, shot, title, slogan, tag):
    W, H = 1920, 1080
    img = cover(Image.open(os.path.join(SRC, shot)).convert("RGB"), W, H)
    # strong left scrim
    panel = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    pd = ImageDraw.Draw(panel)
    for x in range(W):
        t = x / W
        a = int(248 * max(0.0, 1 - t / 0.64) ** 1.2)
        pd.line([(x, 0), (x, H)], fill=(13, 24, 33, a))
    img = Image.alpha_composite(img.convert("RGBA"), panel)
    d = ImageDraw.Draw(img)
    lx = 140
    text_shadow(d, (lx, 372), "交大四年 · 校园肉鸽卡牌", font(True, 44), GOLD, anchor="lm")
    text_shadow(d, (lx, 500), title, fit_font(d, title, True, 620, 156), CREAM, anchor="lm")
    text_shadow(d, (lx, 648), slogan, fit_font(d, slogan, True, 860, 54), (232, 224, 208), anchor="lm")
    text_shadow(d, (lx, 762), tag, fit_font(d, tag, True, 900, 40), DIM, anchor="lm")
    img.convert("RGB").save(os.path.join(OUT, name), quality=95)
    print("saved", name)


# 1) 朋友圈主图（对战 + 标题）
poster_vertical(
    "01-朋友圈-对战主图.png", "04-production-battle.png",
    "交大四年 · 校园肉鸽卡牌",
    "DDL 战争",
    "把校园日常，打成自己的牌。",
    ["四学年爬塔", "174 张卡", "4 位主角"],
)

# 2) 朋友圈主图（地图 + 路线）
poster_vertical(
    "02-朋友圈-地图路线.png", "03-map.png",
    "每一学年，都是一张新地图",
    "四 年 爬 塔",
    "选课、社团、实习、考研——路线自己选。",
    ["随机地图", "多分支", "逐年加码"],
)

# 3) 角色图（四位主角）
poster_vertical(
    "03-朋友圈-四位主角.png", "02-setup.png",
    "四位主角，四种打法",
    "选 你 的 路",
    "策略连携、论文写作、侵蚀毒师、伙伴协同。",
    ["林序", "许知微", "沈见章", "唐以宁"],
)

# 4) 方图 · 梗图（对战）
poster_square(
    "04-方图-梗图对战.png", "04-production-battle.png",
    "早八、组会、论文查重……",
    "它们，都是你牌堆里的敌人。",
    "打不过？那就把它们全部做完。",
)

# 5) 方图 · 卡牌图鉴
poster_square(
    "05-方图-174张卡.png", "12-compendium.png",
    "174 张卡，全都长在校园里",
    "作业、摸鱼、赶 DDL——都是卡。",
    "总有一张，戳中你的大学。",
)

# 6) 视频封面（统一 4:5）
poster_square(
    "06-视频封面-4x5.png", "04-production-battle.png",
    "DDL 战争",
    "把校园日常，打成自己的牌。",
    "四学年爬塔 · 174 张卡 · 4 位主角 · 现已上线",
)

print("DONE")
