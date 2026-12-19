import os
import subprocess
import sys
from PIL import Image, ImageDraw

def make_icon(out_icns: str):
    size = 1024
    img = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    draw = ImageDraw.Draw(img)

    # macOS squircle-like rounded background with deep ocean -> cyan gradient
    pad = 92
    box = [pad, pad, size - pad, size - pad]
    radius = 190

    grad = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    gd = ImageDraw.Draw(grad)
    for y in range(pad, size - pad):
        t = (y - pad) / float(size - 2 * pad)
        r = int(14 * (1 - t) + 12 * t)
        g = int(34 * (1 - t) + 92 * t)
        b = int(78 * (1 - t) + 148 * t)
        gd.line([(pad, y), (size - pad, y)], fill=(r, g, b, 255))

    mask = Image.new("L", (size, size), 0)
    md = ImageDraw.Draw(mask)
    md.rounded_rectangle(box, radius=radius, fill=255)
    img.paste(grad, (0, 0), mask)

    # Subtle glossy top highlight
    hl = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    hld = ImageDraw.Draw(hl)
    hld.ellipse([pad - 60, pad - 180, size - pad + 60, size // 2 + 40], fill=(255, 255, 255, 26))
    img = Image.alpha_composite(img, Image.composite(hl, Image.new("RGBA", (size, size), (0, 0, 0, 0)), mask))
    draw = ImageDraw.Draw(img)

    # Outer ring accent (speedometer arc)
    arc_box = [220, 220, size - 220, size - 220]
    draw.arc(arc_box, start=140, end=400, fill=(90, 210, 255, 110), width=32)
    draw.arc(arc_box, start=140, end=330, fill=(64, 235, 200, 255), width=32)

    # Center lightning bolt (FrameGen / ANE boost)
    bolt = [
        (555, 290),
        (385, 535),
        (505, 535),
        (465, 745),
        (650, 480),
        (525, 480),
    ]
    draw.polygon(bolt, fill=(255, 225, 95, 255))

    # Crisp border
    draw.rounded_rectangle(box, radius=radius, outline=(120, 220, 255, 90), width=8)

    iconset_dir = os.path.splitext(out_icns)[0] + ".iconset"
    os.makedirs(iconset_dir, exist_ok=True)
    for sz in [16, 32, 128, 256, 512]:
        img.resize((sz, sz), Image.LANCZOS).save(os.path.join(iconset_dir, f"icon_{sz}x{sz}.png"))
        img.resize((sz * 2, sz * 2), Image.LANCZOS).save(os.path.join(iconset_dir, f"icon_{sz}x{sz}@2x.png"))

    subprocess.run(["iconutil", "-c", "icns", iconset_dir, "-o", out_icns], check=True)
    print(f"Generated {out_icns}")

if __name__ == "__main__":
    make_icon(sys.argv[1])
