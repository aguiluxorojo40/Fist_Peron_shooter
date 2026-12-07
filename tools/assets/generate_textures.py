#!/usr/bin/env python3
"""Generates the small tileable PBR-lite textures used by the arena (original work, no third-party assets).
Usage: python3 tools/assets/generate_textures.py   (needs Pillow + numpy-free pure PIL)"""
import random
from PIL import Image, ImageDraw, ImageFilter

SIZE = 512
OUT = "assets/textures"


def noise_layer(seed, blur, contrast):
    rnd = random.Random(seed)
    img = Image.new("L", (SIZE, SIZE))
    img.putdata([rnd.randint(0, 255) for _ in range(SIZE * SIZE)])
    # tile 3x3 then blur and crop the centre so the result tiles seamlessly
    big = Image.new("L", (SIZE * 3, SIZE * 3))
    for x in range(3):
        for y in range(3):
            big.paste(img, (x * SIZE, y * SIZE))
    big = big.filter(ImageFilter.GaussianBlur(blur))
    c = big.crop((SIZE, SIZE, SIZE * 2, SIZE * 2))
    return c.point(lambda v: int(128 + (v - 128) * contrast))


def tinted(base, noise, amount):
    img = Image.new("RGB", (SIZE, SIZE), base)
    px = img.load()
    n = noise.load()
    for y in range(SIZE):
        for x in range(SIZE):
            d = (n[x, y] - 128) / 128.0 * amount
            px[x, y] = tuple(max(0, min(255, int(c * (1.0 + d)))) for c in base)
    return img


def floor_tiles():
    img = tinted((52, 60, 72), noise_layer(1, 3.0, 6.0), 0.35)
    d = ImageDraw.Draw(img)
    step = SIZE // 4
    for i in range(0, SIZE + 1, step):
        d.line([(i, 0), (i, SIZE)], fill=(18, 22, 28), width=3)
        d.line([(0, i), (SIZE, i)], fill=(18, 22, 28), width=3)
    return img


def wall_panels():
    img = tinted((78, 92, 110), noise_layer(2, 4.0, 5.0), 0.25)
    d = ImageDraw.Draw(img)
    step = SIZE // 2
    for i in range(0, SIZE + 1, step):
        d.line([(i, 0), (i, SIZE)], fill=(30, 38, 48), width=4)
        d.line([(0, i), (SIZE, i)], fill=(30, 38, 48), width=4)
    for x in (step // 2, step + step // 2):
        for y in (step // 2, step + step // 2):
            d.ellipse([x - 4, y - 4, x + 4, y + 4], fill=(40, 48, 60))
    return img


def crate():
    img = tinted((92, 74, 52), noise_layer(3, 2.5, 7.0), 0.4)
    d = ImageDraw.Draw(img)
    d.rectangle([6, 6, SIZE - 7, SIZE - 7], outline=(48, 36, 24), width=8)
    d.line([(6, 6), (SIZE - 7, SIZE - 7)], fill=(48, 36, 24), width=8)
    d.line([(SIZE - 7, 6), (6, SIZE - 7)], fill=(48, 36, 24), width=8)
    return img


if __name__ == "__main__":
    for name, fn in (("floor_tiles", floor_tiles), ("wall_panels", wall_panels), ("crate", crate)):
        fn().save(f"{OUT}/{name}.png", optimize=True)
        print("wrote", name)
