#!/usr/bin/env python3
"""Generate Pasteport's macOS AppIcon asset catalog and docs/icon.png.

Uses Python stdlib + Pillow only (no numpy required). Follows the house squircle
grid from sibling apps (1024 canvas, 824 n=5 superellipse, 100 px margin, soft
drop shadow, subtle top sheen, 2 px inner white hairline, simplified 16/32 px).

Usage:
    python3 scripts/make_app_icon.py
    python3 scripts/make_app_icon.py --sheet /tmp/icon-sheet.png
"""

from __future__ import annotations

import argparse
import json
import math
from pathlib import Path

from PIL import Image, ImageChops, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parents[1]
ICONSET = ROOT / "App" / "Assets.xcassets" / "AppIcon.appiconset"
ASSETS_ROOT = ROOT / "App" / "Assets.xcassets"
DOCS_ICON = ROOT / "docs" / "icon.png"

CANVAS = 1024
BODY = 824
SQUIRCLE_N = 5.0
SUPERSAMPLE = 4

BG_TOP = (44, 98, 235)      # #2C62EB cobalt
BG_BOTTOM = (26, 53, 140)   # #1A358C indigo
CREAM_TOP = (255, 253, 249)
CREAM_BOTTOM = (232, 240, 255)
CYAN_BRIGHT = (111, 231, 255)  # #6FE7FF
CYAN_DEEP = (38, 178, 232)     # #26B2E8
CARD_IMAGE_FILL = (212, 228, 255)
CARD_IMAGE_ACCENT = (54, 107, 232)

SLOTS = (
    ("icon_16x16.png", "16x16", "1x", 16),
    ("icon_16x16@2x.png", "16x16", "2x", 32),
    ("icon_32x32.png", "32x32", "1x", 32),
    ("icon_32x32@2x.png", "32x32", "2x", 64),
    ("icon_128x128.png", "128x128", "1x", 128),
    ("icon_128x128@2x.png", "128x128", "2x", 256),
    ("icon_256x256.png", "256x256", "1x", 256),
    ("icon_256x256@2x.png", "256x256", "2x", 512),
    ("icon_512x512.png", "512x512", "1x", 512),
    ("icon_512x512@2x.png", "512x512", "2x", 1024),
)


def lerp(a: float, b: float, t: float) -> float:
    return a + (b - a) * t


def lerp_rgb(c0: tuple[int, int, int], c1: tuple[int, int, int], t: float) -> tuple[int, int, int]:
    t = max(0.0, min(1.0, t))
    return (
        int(round(lerp(c0[0], c1[0], t))),
        int(round(lerp(c0[1], c1[1], t))),
        int(round(lerp(c0[2], c1[2], t))),
    )


def superellipse_points(cx: float, cy: float, radius: float, steps: int = 720) -> list[tuple[float, float]]:
    pts: list[tuple[float, float]] = []
    exp = 2.0 / SQUIRCLE_N
    for i in range(steps):
        theta = 2.0 * math.pi * i / steps
        ct = math.cos(theta)
        st = math.sin(theta)
        x = cx + radius * math.copysign(abs(ct) ** exp, ct)
        y = cy + radius * math.copysign(abs(st) ** exp, st)
        pts.append((x, y))
    return pts


def vertical_gradient(size: int, top_rgb: tuple[int, int, int], bottom_rgb: tuple[int, int, int], sheen: float = 0.0) -> Image.Image:
    strip = Image.new("RGBA", (1, size))
    pixels = strip.load()
    half = size / 2.0
    for y in range(size):
        t = y / max(1, size - 1)
        r, g, b = lerp_rgb(top_rgb, bottom_rgb, t)
        if sheen > 0.0 and y < half:
            s = sheen * (1.0 - y / half) ** 1.4
            r = int(round(lerp(r, 255, s)))
            g = int(round(lerp(g, 255, s)))
            b = int(round(lerp(b, 255, s)))
        pixels[0, y] = (r, g, b, 255)
    return strip.resize((size, size), Image.Resampling.NEAREST)


def drop_shadow_from_alpha(alpha_mask: Image.Image, dy: float, blur: float, opacity: float) -> Image.Image:
    shifted = Image.new("L", alpha_mask.size, 0)
    shifted.paste(alpha_mask, (0, int(round(dy))))
    if blur > 0:
        shifted = shifted.filter(ImageFilter.GaussianBlur(radius=blur))
    scaled = shifted.point(lambda p: int(round(p * opacity)))
    shadow = Image.new("RGBA", alpha_mask.size, (8, 18, 48, 0))
    shadow.putalpha(scaled)
    return shadow


def composite_layer(canvas: Image.Image, color_img: Image.Image, mask: Image.Image) -> Image.Image:
    layer = color_img.copy()
    existing = layer.getchannel("A")
    layer.putalpha(ImageChops.multiply(existing, mask))
    return Image.alpha_composite(canvas, layer)


def draw_full_master() -> Image.Image:
    S = SUPERSAMPLE
    px = CANVAS * S
    u = float(S)  # 1024-grid unit -> pixels

    # Squircle body mask
    sq_pts = superellipse_points(px / 2.0, px / 2.0, (BODY / 2.0) * u, steps=960)
    sq_mask = Image.new("L", (px, px), 0)
    ImageDraw.Draw(sq_mask).polygon(sq_pts, fill=255)

    # Soft drop shadow in the 100 px transparent margin
    canvas = Image.new("RGBA", (px, px), (0, 0, 0, 0))
    tile_shadow = drop_shadow_from_alpha(sq_mask, dy=11 * u, blur=16 * u, opacity=0.30)
    canvas = Image.alpha_composite(canvas, tile_shadow)

    # Tile body gradient + subtle top sheen + radial glow behind portal
    bg = vertical_gradient(px, BG_TOP, BG_BOTTOM, sheen=0.20)
    glow_mask = Image.new("L", (px, px), 0)
    gd = ImageDraw.Draw(glow_mask)
    gcx, gcy = int(532 * u), int(516 * u)
    gr = int(250 * u)
    gd.ellipse((gcx - gr, gcy - gr, gcx + gr, gcy + gr), fill=95)
    glow_mask = glow_mask.filter(ImageFilter.GaussianBlur(radius=90 * u))
    glow = Image.new("RGBA", (px, px), (96, 224, 255, 0))
    glow.putalpha(glow_mask)
    bg = Image.alpha_composite(bg, glow)
    canvas = composite_layer(canvas, bg, sq_mask)

    # Inner 2 px white hairline along top/edges
    hairline = Image.new("RGBA", (px, px), (0, 0, 0, 0))
    hd = ImageDraw.Draw(hairline)
    inner_pts = superellipse_points(px / 2.0, px / 2.0, (BODY / 2.0 - 2.0) * u, steps=960)
    hd.line(inner_pts + [inner_pts[0]], fill=(255, 255, 255, 42), width=max(1, int(round(2.5 * u))))
    canvas = composite_layer(canvas, hairline, sq_mask)

    # Glyph masks (split so right half of portal ring sits behind arrow, left half in front)
    back_portal_mask = Image.new("L", (px, px), 0)
    front_portal_mask = Image.new("L", (px, px), 0)
    bp = ImageDraw.Draw(back_portal_mask)
    fp = ImageDraw.Draw(front_portal_mask)

    portal_bbox = (472 * u, 304 * u, 626 * u, 720 * u)
    portal_w = int(round(30 * u))
    # Back arc (right side of ellipse: -90..90 deg)
    bp.arc(portal_bbox, start=266, end=94, fill=255, width=portal_w)
    # Front arc (left side of ellipse: 90..270 deg)
    fp.arc(portal_bbox, start=86, end=274, fill=255, width=portal_w)

    # Soft inner glow for portal ring
    portal_grad = vertical_gradient(px, (166, 246, 255), CYAN_DEEP, sheen=0.0)
    portal_shadow = drop_shadow_from_alpha(
        ImageChops.lighter(back_portal_mask, front_portal_mask),
        dy=7 * u,
        blur=12 * u,
        opacity=0.25,
    )
    canvas = Image.alpha_composite(canvas, portal_shadow)
    canvas = composite_layer(canvas, portal_grad, back_portal_mask)

    # Wider classic clipboard card on the left (x: 196..450, y: 344..678)
    card_mask = Image.new("L", (px, px), 0)
    cd = ImageDraw.Draw(card_mask)
    cd.rounded_rectangle((196 * u, 352 * u, 448 * u, 678 * u), radius=34 * u, fill=255)
    # Subtle card shadow
    card_shadow = drop_shadow_from_alpha(card_mask, dy=9 * u, blur=12 * u, opacity=0.26)
    canvas = Image.alpha_composite(canvas, card_shadow)

    # Card gradient fill
    card_grad = vertical_gradient(px, CREAM_TOP, CREAM_BOTTOM, sheen=0.0)
    canvas = composite_layer(canvas, card_grad, card_mask)

    # Classic wide clipboard clasp sitting centered on top edge
    clip_mask = Image.new("L", (px, px), 0)
    cld = ImageDraw.Draw(clip_mask)
    cld.rounded_rectangle((256 * u, 322 * u, 388 * u, 376 * u), radius=18 * u, fill=255)
    clip_shadow = drop_shadow_from_alpha(clip_mask, dy=4 * u, blur=6 * u, opacity=0.18)
    canvas = Image.alpha_composite(canvas, clip_shadow)
    clip_grad = vertical_gradient(px, (176, 212, 255), (112, 160, 244), sheen=0.0)
    canvas = composite_layer(canvas, clip_grad, clip_mask)

    # Crisp mini image landscape inside clipboard
    clasp_hole = Image.new("RGBA", (px, px), (0, 0, 0, 0))
    chd = ImageDraw.Draw(clasp_hole)
    # Small hinge dot on clip bar
    chd.rounded_rectangle((300 * u, 341 * u, 344 * u, 356 * u), radius=7.5 * u, fill=(246, 250, 255, 235))
    img_x0, img_y0, img_x1, img_y1 = 228 * u, 404 * u, 416 * u, 574 * u
    chd.rounded_rectangle((img_x0, img_y0, img_x1, img_y1), radius=20 * u, fill=CARD_IMAGE_FILL)
    # Mountain silhouette inside image frame
    mnt_mask = Image.new("L", (px, px), 0)
    ImageDraw.Draw(mnt_mask).rounded_rectangle((img_x0, img_y0, img_x1, img_y1), radius=20 * u, fill=255)
    mnt_layer = Image.new("RGBA", (px, px), (0, 0, 0, 0))
    md = ImageDraw.Draw(mnt_layer)
    md.polygon(
        [(220 * u, 584 * u), (290 * u, 488 * u), (346 * u, 544 * u), (382 * u, 508 * u), (424 * u, 584 * u)],
        fill=(56, 112, 238, 255),
    )
    md.ellipse((358 * u, 428 * u, 392 * u, 462 * u), fill=(46, 198, 244, 255))
    # Two subtle caption lines below the image
    chd.rounded_rectangle((230 * u, 602 * u, 374 * u, 619 * u), radius=8.5 * u, fill=(138, 172, 236, 255))
    chd.rounded_rectangle((230 * u, 635 * u, 326 * u, 650 * u), radius=7.5 * u, fill=(176, 201, 244, 255))
    canvas = Image.alpha_composite(canvas, clasp_hole)
    canvas = composite_layer(canvas, mnt_layer, mnt_mask)

    # Bold rightward arrow passing straight through the portal
    arrow_mask = Image.new("L", (px, px), 0)
    ad = ImageDraw.Draw(arrow_mask)
    shaft_y0, shaft_y1 = 488 * u, 540 * u
    ad.rounded_rectangle((376 * u, shaft_y0, 568 * u, shaft_y1), radius=22 * u, fill=255)
    head_pts = [(550 * u, 434 * u), (650 * u, 514 * u), (550 * u, 594 * u)]
    ad.polygon(head_pts, fill=255)
    stroke_w = int(round(18 * u))
    ad.line(head_pts + [head_pts[0]], fill=255, width=stroke_w, joint="curve")
    # Pillow's "curve" joint leaves a spike at each corner. Round the joins
    # so the arrowhead corners stay smooth, matching the approved icon.
    join_r = stroke_w / 2.0
    for hx, hy in head_pts:
        ad.ellipse((hx - join_r, hy - join_r, hx + join_r, hy + join_r), fill=255)

    arrow_shadow = drop_shadow_from_alpha(arrow_mask, dy=7 * u, blur=10 * u, opacity=0.28)
    canvas = Image.alpha_composite(canvas, arrow_shadow)
    arrow_grad = vertical_gradient(px, (255, 255, 255), (224, 242, 255), sheen=0.0)
    canvas = composite_layer(canvas, arrow_grad, arrow_mask)

    # Front half of the portal ring overlapping the arrow shaft for real depth
    canvas = composite_layer(canvas, portal_grad, front_portal_mask)

    # Crisp terminal prompt `>_` inside a subtle pill accent on the right
    term_mask = Image.new("L", (px, px), 0)
    td = ImageDraw.Draw(term_mask)
    chev = [(694 * u, 456 * u), (756 * u, 508 * u), (694 * u, 560 * u)]
    td.line(chev, fill=255, width=int(round(32 * u)), joint="curve")
    for ex, ey in (chev[0], chev[2]):
        r = 16 * u
        td.ellipse((ex - r, ey - r, ex + r, ey + r), fill=255)
    td.rounded_rectangle((752 * u, 574 * u, 824 * u, 604 * u), radius=15 * u, fill=255)

    term_shadow = drop_shadow_from_alpha(term_mask, dy=7 * u, blur=9 * u, opacity=0.26)
    canvas = Image.alpha_composite(canvas, term_shadow)
    term_grad = vertical_gradient(px, (255, 255, 255), (224, 244, 255), sheen=0.0)
    canvas = composite_layer(canvas, term_grad, term_mask)

    return canvas.resize((CANVAS, CANVAS), Image.Resampling.LANCZOS)


def draw_small_icon(size: int) -> Image.Image:
    """Simplified high-contrast mark for 16x16 and 32x32 slots."""
    s = size * 4
    u = s / 16.0
    sq_pts = superellipse_points(s / 2.0, s / 2.0, (14.4 / 16.0) * s / 2.0, steps=360)
    sq_mask = Image.new("L", (s, s), 0)
    ImageDraw.Draw(sq_mask).polygon(sq_pts, fill=255)

    bg = vertical_gradient(s, (42, 96, 235), (22, 48, 136), sheen=0.0)
    canvas = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    canvas = composite_layer(canvas, bg, sq_mask)

    d = ImageDraw.Draw(canvas)
    # Left white card
    d.rounded_rectangle((2.2 * u, 3.6 * u, 6.8 * u, 12.4 * u), radius=1.2 * u, fill=(255, 253, 248, 255))
    d.rounded_rectangle((3.4 * u, 2.5 * u, 5.6 * u, 4.1 * u), radius=0.6 * u, fill=(255, 253, 248, 255))
    # Inner tiny blue swatch
    d.rounded_rectangle((3.1 * u, 5.6 * u, 5.9 * u, 9.2 * u), radius=0.5 * u, fill=(64, 120, 238, 255))

    # Cyan portal bar/arc in center
    d.rounded_rectangle((7.6 * u, 3.0 * u, 9.1 * u, 13.0 * u), radius=0.75 * u, fill=CYAN_BRIGHT + (255,))

    # Bold white arrow -> chevron on right
    d.rounded_rectangle((5.5 * u, 7.1 * u, 11.4 * u, 8.9 * u), radius=0.8 * u, fill=(255, 255, 255, 255))
    d.polygon([(10.1 * u, 5.0 * u), (13.8 * u, 8.0 * u), (10.1 * u, 11.0 * u)], fill=(255, 255, 255, 255))

    return canvas.resize((size, size), Image.Resampling.LANCZOS)


def write_contact_sheet(master: Image.Image, small16: Image.Image, small32: Image.Image, out_path: Path) -> None:
    sizes = [16, 32, 64, 128, 256]
    pad = 24
    col_w = max(sizes) + pad
    row_h = 280
    width = pad + sum(max(sz, 48) + pad for sz in sizes)
    height = row_h * 2 + pad

    sheet = Image.new("RGBA", (width, height), (242, 244, 248, 255))
    d = ImageDraw.Draw(sheet)
    d.rectangle((0, row_h, width, height), fill=(26, 28, 34, 255))

    for row_idx, bg_y in enumerate((0, row_h)):
        x = pad
        for sz in sizes:
            if sz == 16:
                img = small16
            elif sz == 32:
                img = small32
            else:
                img = master.resize((sz, sz), Image.Resampling.LANCZOS)
            slot_w = max(sz, 48)
            ix = x + (slot_w - sz) // 2
            iy = bg_y + (row_h - sz) // 2
            sheet.alpha_composite(img, (ix, iy))
            x += slot_w + pad

    out_path.parent.mkdir(parents=True, exist_ok=True)
    sheet.save(out_path, "PNG")


def main() -> None:
    parser = argparse.ArgumentParser(description="Generate Pasteport AppIcon asset catalog.")
    parser.add_argument("--sheet", type=Path, help="Optional path to write light/dark size contact sheet.")
    args = parser.parse_args()

    ICONSET.mkdir(parents=True, exist_ok=True)
    DOCS_ICON.parent.mkdir(parents=True, exist_ok=True)

    master = draw_full_master()
    small16 = draw_small_icon(16)
    small32 = draw_small_icon(32)

    images_meta = []
    for filename, size_pt, scale_str, px in SLOTS:
        if px == 16:
            out_img = small16
        elif px == 32:
            out_img = small32
        elif px == CANVAS:
            out_img = master
        else:
            out_img = master.resize((px, px), Image.Resampling.LANCZOS)
        out_img.save(ICONSET / filename, "PNG", optimize=True)
        images_meta.append({
            "filename": filename,
            "idiom": "mac",
            "scale": scale_str,
            "size": size_pt,
        })

    (ICONSET / "Contents.json").write_text(
        json.dumps({"images": images_meta, "info": {"author": "xcode", "version": 1}}, indent=2) + "\n",
        encoding="utf-8",
    )
    (ASSETS_ROOT / "Contents.json").write_text(
        json.dumps({"info": {"author": "xcode", "version": 1}}, indent=2) + "\n",
        encoding="utf-8",
    )

    # Save crisp 512x512 icon for README header.
    master.resize((512, 512), Image.Resampling.LANCZOS).save(DOCS_ICON, "PNG", optimize=True)

    if args.sheet:
        write_contact_sheet(master, small16, small32, args.sheet)

    print(f"Wrote {len(SLOTS)} AppIcon slots to {ICONSET} and {DOCS_ICON}")


if __name__ == "__main__":
    main()
