# -*- coding: utf-8 -*-
"""Render platform copy into shareable text-card images."""
import re
from PIL import Image, ImageDraw, ImageFont, ImageFilter

SRC = "artifacts/verification/ui-125-20261120"
OUT = "宣发"

NAVY = (13, 24, 33)
GOLD = (206, 166, 88)
CREAM = (243, 236, 222)
DIM = (190, 200, 206)
BOLD = "C:/Windows/Fonts/msyhbd.ttc"
REG = "C:/Windows/Fonts/msyh.ttc"

EMOJI = re.compile(
    "[\U0001F000-\U0001FAFF\U00002600-\U000027BF\U0001F1E6-\U0001F1FF"
    "\U00002190-\U000021FF\U0000FE00-\U0000FE0F\U00002B00-\U00002BFF]+",
    flags=re.UNICODE,
)


def font(bold, size):
    return ImageFont.truetype(BOLD if bold else REG, size, index=0)


def cover(img, w, h):
    iw, ih = img.size
    s = max(w / iw, h / ih)
    nw, nh = int(iw * s + 0.5), int(ih * s + 0.5)
    img = img.resize((nw, nh), Image.LANCZOS)
    l, t = (nw - w) // 2, (nh - h) // 2
    return img.crop((l, t, l + w, t + h))


def rounded(img, radius):
    mask = Image.new("L", img.size, 0)
    ImageDraw.Draw(mask).rounded_rectangle(
        [0, 0, img.size[0] - 1, img.size[1] - 1], radius=radius, fill=255
    )
    out = img.convert("RGBA")
    out.putalpha(mask)
    return out


LEADING_PUNCT = "。，、；：！？）》」』】…—"


def fix_punct(lines):
    out = []
    for ln in lines:
        if ln and out and out[-1] and ln[0] in LEADING_PUNCT:
            k = 0
            while k < len(ln) and ln[k] in LEADING_PUNCT:
                out[-1] += ln[k]
                k += 1
            ln = ln[k:]
        out.append(ln)
    return out


def wrap(text, fnt, max_w):
    draw = ImageDraw.Draw(Image.new("RGB", (10, 10)))
    lines = []
    for para in text.split("\n"):
        if para.strip() == "":
            lines.append("")
            continue
        cur = ""
        for ch in para:
            if draw.textlength(cur + ch, font=fnt) <= max_w:
                cur += ch
            else:
                lines.append(cur)
                cur = ch
        if cur:
            lines.append(cur)
    return fix_punct(lines)


def render(name, W, H, tag, body, shot):
    body = EMOJI.sub("", body).strip()
    bg = cover(Image.open(f"{SRC}/{shot}").convert("RGB"), W, H)
    bg = Image.alpha_composite(bg.convert("RGBA"), Image.new("RGBA", (W, H), NAVY + (205,)))

    margin = 64
    panel = Image.new("RGBA", (W - margin * 2, H - margin * 2), (0, 0, 0, 0))
    pd = ImageDraw.Draw(panel)
    pd.rounded_rectangle([0, 0, panel.size[0] - 1, panel.size[1] - 1],
                         radius=30, fill=(17, 30, 41, 228), outline=GOLD + (110,), width=2)
    bg.alpha_composite(panel, (margin, margin))

    d = ImageDraw.Draw(bg)
    inner_x = margin + 58
    inner_w = W - inner_x * 2
    d.text((inner_x, margin + 52), "交大四年：DDL战争", font=font(True, 34), fill=CREAM)
    d.text((inner_x, margin + 104), tag, font=font(True, 30), fill=GOLD)

    # fit body
    top = margin + 176
    bottom = H - margin - 96
    size = 42
    while size > 24:
        f = font(False, size)
        lh = int(size * 1.62)
        lines = wrap(body, f, inner_w)
        if len(lines) * lh <= bottom - top:
            break
        size -= 2
    lh = int(size * 1.62)
    y = top
    for line in lines:
        d.text((inner_x, y), line, font=f, fill=(232, 228, 218))
        y += lh

    d.line([(inner_x, H - margin - 74), (W - inner_x, H - margin - 74)], fill=GOLD + (90,), width=1)
    d.text((inner_x, H - margin - 58), "浏览器即开即玩 · 电脑手机均可 · 手机建议横屏",
           font=font(False, 26), fill=DIM)
    d.text((W - inner_x, H - margin - 58), "47.93.245.237", font=font(True, 28),
           fill=GOLD, anchor="ra")
    bg.convert("RGB").save(f"{OUT}/{name}", quality=95)
    print("saved", name)


FRIENDS = """把你大学四年最熟悉的那些东西，
全部做成了敌人和卡牌。

早八、组会汇报、论文查重、讲座考勤、图书馆占座……

打不过？把它们一张张做完。

《交大四年：DDL战争》
四学年爬塔 · 174 张卡 · 4 位主角"""

XHS = """谁懂啊，大学四年最大的敌人
根本不是同学，是 DDL。

于是我把它们全做进了游戏里：
· 小怪：早八、组会汇报、论文查重、讲座考勤
· 路线：选课、社团、实习、考研、秋招，自己选
· 卡牌：作业、摸鱼、赶 DDL，一共 174 张
· 主角：4 位，4 种完全不同打法

一学年一学年往上爬，撑到毕业答辩那天——
《交大四年：DDL战争》，现在就能在线玩。"""

WEIBO = """【把大学四年做成了杀戮尖塔】

早八、组会汇报、论文查重、讲座考勤、图书馆占座——
这些都被做成了《交大四年：DDL战争》里的敌人和小怪。

四学年爬塔、174 张卡、4 位可玩主角，
把 deadline 一张张打成自己的牌。

#独立游戏  #肉鸽卡牌  #杀戮尖塔like  #校园游戏"""

GROUP = """【自制游戏安利】《交大四年：DDL战争》

一款校园题材的肉鸽卡牌：
把早八、组会、论文查重、答辩全做成了敌人，
四学年往上爬，浏览器直接玩。

电脑手机都能打开（手机建议横屏）：
https://47.93.245.237/

有 bug 或想加的梗，欢迎直接找我反馈～"""

render("文案图-01-朋友圈版.png", 1080, 1350, "朋友圈文案", FRIENDS, "04-production-battle.png")
render("文案图-02-小红书版.png", 1080, 1350, "小红书文案", XHS, "03-map.png")
render("文案图-03-微博版.png", 1080, 1350, "微博文案", WEIBO, "04-production-battle.png")
render("文案图-04-群安利版.png", 1080, 1350, "QQ群 / 校园群", GROUP, "01-menu.png")
print("DONE")
