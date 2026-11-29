"""生成应用图标（1024×1024）。

和界面同一套视觉：深蓝灰底，凸起的圆形托着一块暖白播放三角。
用法：python scripts/make-icon.py ios/Resources/Assets.xcassets/AppIcon.appiconset/icon-1024.png
"""
import os
import sys

from PIL import Image, ImageDraw, ImageFilter

SIZE = 1024
SS = 4  # 超采样倍数，画完再缩回去，边缘才平滑
S = SIZE * SS


def lerp(a, b, t):
    return tuple(int(a[i] + (b[i] - a[i]) * t) for i in range(3))


def linear_gradient(size, top, bottom):
    gradient = Image.new("RGB", (1, size[1]))
    for y in range(size[1]):
        gradient.putpixel((0, y), lerp(top, bottom, y / (size[1] - 1)))
    return gradient.resize(size)


def shadow(mask, color, blur, offset):
    """把剪影平移后模糊，做成一片投影 / 柔光"""
    layer = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    tinted = Image.new("RGBA", (S, S), color)
    layer.paste(tinted, offset, mask)
    return layer.filter(ImageFilter.GaussianBlur(blur))


def main(target):
    os.makedirs(os.path.dirname(target), exist_ok=True)
    canvas = linear_gradient((S, S), (0x3A, 0x3F, 0x49), (0x24, 0x27, 0x2D)).convert("RGBA")

    # 凸起的圆：右下暗影 + 同色圆面 + 左上柔光
    silhouette = Image.new("L", (S, S), 0)
    cx, cy, r = S // 2, int(S * 0.485), int(S * 0.405)
    ImageDraw.Draw(silhouette).ellipse((cx - r, cy - r, cx + r, cy + r), fill=255)
    canvas.alpha_composite(shadow(silhouette, (0, 0, 0, 150), int(S * 0.022), (int(S * 0.016), int(S * 0.022))))
    disc = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    disc.paste(linear_gradient((S, S), (0x46, 0x4B, 0x56), (0x2E, 0x31, 0x39)).convert("RGBA"), (0, 0), silhouette)
    canvas.alpha_composite(disc)
    canvas.alpha_composite(shadow(silhouette, (255, 255, 255, 46), int(S * 0.018), (-int(S * 0.014), -int(S * 0.016))))

    # 播放三角：等边三角形，整体右移一点让视觉重心居中
    mask = Image.new("L", (S, S), 0)
    half = int(S * 0.135)
    left, mid = int(S * 0.405), cy
    ImageDraw.Draw(mask).polygon([(left, mid - half), (left, mid + half), (left + int(half * 1.75), mid)], fill=255)
    mask = mask.filter(ImageFilter.GaussianBlur(int(S * 0.007)))
    canvas.alpha_composite(shadow(mask, (0, 0, 0, 150), int(S * 0.012), (int(S * 0.004), int(S * 0.009))))
    triangle = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    triangle.paste((0xED, 0xE9, 0xE0, 255), (0, 0), mask)
    canvas.alpha_composite(triangle)

    canvas.convert("RGB").resize((SIZE, SIZE), Image.LANCZOS).save(target, optimize=True)
    print("icon written:", target, os.path.getsize(target), "bytes")


if __name__ == "__main__":
    main(sys.argv[1])
