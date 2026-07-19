#!/usr/bin/env python3
"""Setup.exe 用アイコン (setup_icon.ico) の生成。

濃紺の角丸に金色の「日」。要 Pillow と BIZUDPGothic-Bold.ttf。
再ビルド手順 (Linux/Mono):
    python3 make_icon.py
    mcs -target:winexe -win32icon:setup_icon.ico \
        -r:System.Windows.Forms.dll -out:../../Setup.exe launcher.cs
"""
from PIL import Image, ImageDraw, ImageFont

def make(size):
    img = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    r = max(2, size // 6)
    d.rounded_rectangle([0, 0, size - 1, size - 1], radius=r,
                        fill=(24, 20, 14, 255), outline=(197, 168, 106, 255),
                        width=max(1, size // 24))
    fs = int(size * 0.62)
    font = ImageFont.truetype("BIZUDPGothic-Bold.ttf", fs)
    bbox = d.textbbox((0, 0), "日", font=font)
    w, h = bbox[2] - bbox[0], bbox[3] - bbox[1]
    d.text(((size - w) / 2 - bbox[0], (size - h) / 2 - bbox[1]), "日",
           font=font, fill=(230, 200, 130, 255))
    return img

sizes = (16, 24, 32, 48, 64, 128, 256)
imgs = [make(s) for s in sizes]
imgs[-1].save("setup_icon.ico", sizes=[(s, s) for s in sizes])
print("setup_icon.ico written")
