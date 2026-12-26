#!/usr/bin/env python3
"""
Fetch official Muse icon at build time and generate Assets.xcassets:
  - AppIcon.appiconset (1024x1024, opaque)
  - LaunchIcon.imageset (96/192/288, rounded corners)
  - LaunchBackground.colorset (adaptive light/dark)

Pure standard library only. On macOS, uses built-in Swift/CoreGraphics
for high-quality resize/crop; falls back to sips, Pillow, then stdlib PNG.
No binary assets are committed to the repository.
"""

import argparse
import json
import math
import os
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import urllib.parse
import urllib.request
import zlib
from html.parser import HTMLParser
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
ASSETS = ROOT / "Assets.xcassets"
USER_AGENT = (
    "Mozilla/5.0 (iPhone; CPU iPhone OS 16_6 like Mac OS X) "
    "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/16.6 "
    "Mobile/15E148 Safari/604.1"
)


def fetch(url, timeout=20):
    req = urllib.request.Request(url, headers={"User-Agent": USER_AGENT, "Accept": "*/*"})
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return resp.read(), resp.headers.get_content_type(), resp.geturl()


class IconLinkParser(HTMLParser):
    def __init__(self):
        super().__init__()
        self.icons = []

    def handle_starttag(self, tag, attrs):
        data = dict(attrs)
        if tag == "link":
            rel = (data.get("rel") or "").lower()
            href = data.get("href")
            if href and "apple-touch-icon" in rel:
                sizes = data.get("sizes") or ""
                score = 0
                if "apple-touch-icon" in rel:
                    score += 1000
                m = re.search(r"(\d+)x(\d+)", sizes)
                if m:
                    score += int(m.group(1))
                if href.lower().endswith(".svg"):
                    score -= 500
                self.icons.append((score, href))
        # NOTE: og:image / twitter:image are social-share artwork, not the
        # app icon. They must never be used as the icon source.


def discover_site_icons():
    urls = []
    try:
        raw, _, final_url = fetch("https://muse.ai")
        html = raw.decode("utf-8", errors="ignore")
        parser = IconLinkParser()
        parser.feed(html)
        for _, href in sorted(parser.icons, reverse=True):
            urls.append(urllib.parse.urljoin(final_url, href))
    except Exception as exc:
        print(f"[icon] muse.ai discovery failed: {exc}")
    urls.extend([
        "https://muse.ai/apple-touch-icon.png",
        "https://muse.ai/apple-touch-icon-precomposed.png",
    ])
    return urls


def discover_app_store_icon():
    urls = []
    queries = [
        "https://itunes.apple.com/search?term=Muse%20from%20Meta&entity=software&limit=10",
        "https://itunes.apple.com/search?term=Muse&entity=software&limit=20",
    ]
    for query in queries:
        try:
            raw, _, _ = fetch(query)
            data = json.loads(raw.decode("utf-8", errors="ignore"))
            for item in data.get("results", []):
                name = (item.get("trackName") or "").lower()
                seller = (item.get("sellerName") or item.get("artistName") or "").lower()
                if "muse" not in name:
                    continue
                if seller and "meta" not in seller and "facebook" not in seller:
                    continue
                for key in ("artworkUrl512", "artworkUrl100", "artworkUrl60"):
                    url = item.get(key)
                    if url:
                        urls.append(re.sub(r"/\d+x\d+bb\.(png|jpg|jpeg)$", r"/1024x1024bb.\1", url))
                        urls.append(url)
                if urls:
                    return urls
        except Exception as exc:
            print(f"[icon] App Store lookup failed: {exc}")
    return urls


def looks_like_image(data):
    if len(data) < 100:
        return False
    signatures = [
        b"\x89PNG\r\n\x1a\n",
        b"\xff\xd8\xff",
        b"GIF87a",
        b"GIF89a",
        b"\x00\x00\x01\x00",
        b"\x00\x00\x02\x00",
    ]
    if any(data.startswith(sig) for sig in signatures):
        return True
    if data[:4] == b"RIFF" and data[8:12] == b"WEBP":
        return True
    head = data[:512].lstrip().lower()
    return head.startswith(b"<svg") or (head.startswith(b"<?xml") and b"<svg" in data[:2048].lower())


def download_first(urls):
    seen = set()
    for url in urls:
        if not url or url in seen:
            continue
        seen.add(url)
        try:
            print(f"[icon] trying {url}")
            data, content_type, final_url = fetch(url)
            if looks_like_image(data):
                print(f"[icon] downloaded {len(data)} bytes from {final_url} ({content_type})")
                return data
            print(f"[icon] not an image: {final_url} ({content_type}, {len(data)} bytes)")
        except Exception as exc:
            print(f"[icon] download failed {url}: {exc}")
    return None



SWIFT_RENDERER = r'''
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

let args = CommandLine.arguments
guard args.count == 5,
      let size = Int(args[3]),
      let radius = Double(args[4]) else { exit(2) }
let input = URL(fileURLWithPath: args[1])
let output = URL(fileURLWithPath: args[2])

guard let source = CGImageSourceCreateWithURL(input as CFURL, nil) else { exit(3) }
let count = CGImageSourceGetCount(source)
var best: CGImage?
var bestArea = 0
for i in 0..<count {
    guard let image = CGImageSourceCreateImageAtIndex(source, i, nil) else { continue }
    let area = image.width * image.height
    if area > bestArea {
        bestArea = area
        best = image
    }
}
guard let image = best else { exit(4) }

let width = size
let height = size
let colorSpace = CGColorSpaceCreateDeviceRGB()
guard let context = CGContext(
    data: nil,
    width: width,
    height: height,
    bitsPerComponent: 8,
    bytesPerRow: 0,
    space: colorSpace,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
) else { exit(5) }

context.interpolationQuality = .high
context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
context.fill(CGRect(x: 0, y: 0, width: width, height: height))

if radius > 0 {
    let rect = CGRect(x: 0, y: 0, width: width, height: height)
    let path = CGPath(roundedRect: rect, cornerWidth: CGFloat(radius), cornerHeight: CGFloat(radius), transform: nil)
    context.addPath(path)
    context.clip()
}

let scale = max(CGFloat(width) / CGFloat(image.width), CGFloat(height) / CGFloat(image.height))
let drawWidth = CGFloat(image.width) * scale
let drawHeight = CGFloat(image.height) * scale
let drawRect = CGRect(
    x: (CGFloat(width) - drawWidth) / 2,
    y: (CGFloat(height) - drawHeight) / 2,
    width: drawWidth,
    height: drawHeight
)
context.draw(image, in: drawRect)

guard let rendered = context.makeImage(),
      let destination = CGImageDestinationCreateWithURL(output as CFURL, UTType.png.identifier as CFString, 1, nil) else { exit(6) }
CGImageDestinationAddImage(destination, rendered, nil)
guard CGImageDestinationFinalize(destination) else { exit(7) }
'''


def render_with_swift(source_path, output_path, size, radius):
    swift = shutil.which("swift")
    if not swift:
        return False
    with tempfile.TemporaryDirectory() as tmp:
        script = Path(tmp) / "render.swift"
        script.write_text(SWIFT_RENDERER, encoding="utf-8")
        result = subprocess.run(
            [swift, str(script), str(source_path), str(output_path), str(size), str(radius)],
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            timeout=120,
        )
        if result.returncode != 0:
            print(f"[icon] swift renderer failed: {result.stderr.strip()}")
            return False
    return output_path.exists() and output_path.stat().st_size > 0


def render_with_sips(source_path, output_path, size):
    sips = shutil.which("sips")
    if not sips:
        return False
    result = subprocess.run(
        [sips, "-s", "format", "png", "-z", str(size), str(size), str(source_path), "--out", str(output_path)],
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
        timeout=60,
    )
    return result.returncode == 0 and output_path.exists()


def render_with_pillow(source_path, output_path, size, radius):
    try:
        from PIL import Image, ImageDraw
    except Exception:
        return False
    try:
        image = Image.open(source_path)
        if getattr(image, "is_animated", False):
            best = None
            best_area = 0
            for frame in range(getattr(image, "n_frames", 1)):
                image.seek(frame)
                area = image.width * image.height
                if area > best_area:
                    best_area = area
                    best = image.copy()
            image = best or image
        image = image.convert("RGBA")
        scale = max(size / image.width, size / image.height)
        resized = image.resize((round(image.width * scale), round(image.height * scale)), Image.LANCZOS)
        left = (resized.width - size) // 2
        top = (resized.height - size) // 2
        resized = resized.crop((left, top, left + size, top + size))
        background = Image.new("RGBA", (size, size), (255, 255, 255, 255))
        background.alpha_composite(resized)
        if radius > 0:
            mask = Image.new("L", (size, size), 0)
            draw = ImageDraw.Draw(mask)
            draw.rounded_rectangle((0, 0, size, size), radius=radius, fill=255)
            background.putalpha(mask)
        else:
            background = background.convert("RGB")
        background.save(output_path, "PNG")
        return True
    except Exception as exc:
        print(f"[icon] Pillow renderer failed: {exc}")
        return False


def png_chunk(kind, data):
    return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data) & 0xFFFFFFFF)


def write_png(path, size, pixel_fn):
    rows = []
    for y in range(size):
        row = bytearray([0])
        for x in range(size):
            row.extend(pixel_fn(x, y))
        rows.append(bytes(row))
    raw = b"".join(rows)
    png = b"\x89PNG\r\n\x1a\n"
    png += png_chunk(b"IHDR", struct.pack(">IIBBBBB", size, size, 8, 6, 0, 0, 0))
    png += png_chunk(b"IDAT", zlib.compress(raw, 9))
    png += png_chunk(b"IEND", b"")
    path.write_bytes(png)


def inside_rounded_rect(x, y, size, radius):
    if radius <= 0:
        return True
    cx = min(max(x, radius), size - radius - 1)
    cy = min(max(y, radius), size - radius - 1)
    return (x - cx) ** 2 + (y - cy) ** 2 <= radius ** 2


def fallback_pixel(x, y, size, radius):
    if not inside_rounded_rect(x, y, size, radius):
        return (255, 255, 255, 0)
    nx = x / size
    ny = y / size
    r = int(37 + 80 * nx)
    g = int(99 + 60 * (1 - ny))
    b = int(235 - 70 * nx)
    cx, cy = size / 2, size / 2
    ring = abs(math.hypot(x - cx, y - cy) - size * 0.27)
    dot = math.hypot(x - cx, y - cy)
    if ring < size * 0.045 or dot < size * 0.075:
        return (255, 255, 255, 255)
    return (r, g, b, 255)


def render_fallback(output_path, size, radius):
    write_png(output_path, size, lambda x, y: fallback_pixel(x, y, size, radius))
    return True


def render(source_path, output_path, size, radius):
    output_path.parent.mkdir(parents=True, exist_ok=True)
    if source_path is not None:
        if render_with_swift(source_path, output_path, size, radius):
            return True
        if render_with_pillow(source_path, output_path, size, radius):
            return True
        if radius == 0 and render_with_sips(source_path, output_path, size):
            return True
        print(f"[icon] all renderers failed for {output_path.name}, using fallback")
    return render_fallback(output_path, size, radius)


def write_json(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(data, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")



def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--icon-url", default=os.environ.get("MUSE_ICON_URL", ""))
    args = parser.parse_args()

    candidates = []
    if args.icon_url:
        candidates.append(args.icon_url)
    candidates.extend(discover_app_store_icon())
    candidates.extend(discover_site_icons())

    image_data = download_first(candidates)

    with tempfile.TemporaryDirectory() as tmp:
        source_path = None
        if image_data:
            source_path = Path(tmp) / "source-image"
            source_path.write_bytes(image_data)
        else:
            print("[icon] no official icon downloaded, generating fallback icon")

        appicon_dir = ASSETS / "AppIcon.appiconset"
        launch_dir = ASSETS / "LaunchIcon.imageset"
        color_dir = ASSETS / "LaunchBackground.colorset"

        render(source_path, appicon_dir / "AppIcon-1024.png", 1024, 0)
        render(source_path, launch_dir / "LaunchIcon@1x.png", 96, 21)
        render(source_path, launch_dir / "LaunchIcon@2x.png", 192, 42)
        render(source_path, launch_dir / "LaunchIcon@3x.png", 288, 63)
        dark_dir = ASSETS / "AppIconDark.appiconset"
        make_dark_variant(appicon_dir / "AppIcon-1024.png", dark_dir / "AppIconDark-1024.png")
        for scale in ("1x", "2x", "3x"):
            make_dark_variant(launch_dir / f"LaunchIcon@{scale}.png",
                              launch_dir / f"LaunchIconDark@{scale}.png")

    write_json(ASSETS / "Contents.json", {
        "info": {"author": "xcode", "version": 1}
    })
    write_json(appicon_dir / "Contents.json", {
        "images": [
            {
                "filename": "AppIcon-1024.png",
                "idiom": "universal",
                "platform": "ios",
                "size": "1024x1024"
            }
        ],
        "info": {"author": "xcode", "version": 1}
    })
    write_json(ASSETS / "AppIconDark.appiconset" / "Contents.json", {
        "images": [
            {
                "filename": "AppIconDark-1024.png",
                "idiom": "universal",
                "platform": "ios",
                "size": "1024x1024"
            }
        ],
        "info": {"author": "xcode", "version": 1}
    })
    launch_images = []
    for scale in ("1x", "2x", "3x"):
        launch_images.append({"filename": f"LaunchIcon@{scale}.png", "idiom": "universal", "scale": scale})
        launch_images.append({
            "appearances": [{"appearance": "luminosity", "value": "dark"}],
            "filename": f"LaunchIconDark@{scale}.png", "idiom": "universal", "scale": scale})
    write_json(launch_dir / "Contents.json", {
        "images": launch_images,
        "info": {"author": "xcode", "version": 1}
    })
    write_json(color_dir / "Contents.json", {
        "colors": [
            {
                "color": {
                    "color-space": "srgb",
                    "components": {"alpha": "1.000", "blue": "1.000", "green": "1.000", "red": "1.000"}
                },
                "idiom": "universal"
            },
            {
                "appearances": [{"appearance": "luminosity", "value": "dark"}],
                "color": {
                    "color-space": "srgb",
                    "components": {"alpha": "1.000", "blue": "0.000", "green": "0.000", "red": "0.000"}
                },
                "idiom": "universal"
            }
        ],
        "info": {"author": "xcode", "version": 1}
    })

    print(f"[icon] generated {ASSETS}")



# --- Dark variant -----------------------------------------------------------
# The official icon is a blue "M" on white. For dark mode we recolor the
# near-white background to near-black and keep the blue mark untouched.

SWIFT_DARK = r'''
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

let args = CommandLine.arguments
guard args.count == 3 else { exit(2) }
let input = URL(fileURLWithPath: args[1])
let output = URL(fileURLWithPath: args[2])
guard let source = CGImageSourceCreateWithURL(input as CFURL, nil),
      let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { exit(3) }
let width = image.width, height = image.height
let bytesPerRow = width * 4
var pixels = [UInt8](repeating: 0, count: bytesPerRow * height)
let colorSpace = CGColorSpaceCreateDeviceRGB()
guard let context = CGContext(data: &pixels, width: width, height: height,
                              bitsPerComponent: 8, bytesPerRow: bytesPerRow,
                              space: colorSpace,
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { exit(4) }
context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
for i in stride(from: 0, to: pixels.count, by: 4) {
    let r = Int(pixels[i]), g = Int(pixels[i+1]), b = Int(pixels[i+2])
    let mx = max(r, max(g, b)), mn = min(r, min(g, b))
    if mn > 190 && mx - mn < 40 {
        // near-white background -> near-black, keep a hint of shading
        let shade = UInt8(max(10, 28 - (255 - mn) / 4))
        pixels[i] = shade; pixels[i+1] = shade; pixels[i+2] = shade + 4
    }
}
guard let rendered = context.makeImage(),
      let destination = CGImageDestinationCreateWithURL(output as CFURL, UTType.png.identifier as CFString, 1, nil) else { exit(5) }
CGImageDestinationAddImage(destination, rendered, nil)
guard CGImageDestinationFinalize(destination) else { exit(6) }
'''


def make_dark_variant(light_png, dark_png):
    """Recolor a rendered light icon PNG into its dark-mode variant."""
    dark_png.parent.mkdir(parents=True, exist_ok=True)
    swift = shutil.which("swift")
    if swift:
        with tempfile.TemporaryDirectory() as tmp:
            script = Path(tmp) / "dark.swift"
            script.write_text(SWIFT_DARK, encoding="utf-8")
            result = subprocess.run(
                [swift, str(script), str(light_png), str(dark_png)],
                stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, timeout=120)
            if result.returncode == 0 and dark_png.exists():
                return True
            print(f"[icon] swift dark variant failed: {result.stderr.strip()}")
    try:
        from PIL import Image
        image = Image.open(light_png).convert("RGBA")
        px = image.load()
        for y in range(image.height):
            for x in range(image.width):
                r, g, b, a = px[x, y]
                if a > 0 and min(r, g, b) > 190 and max(r, g, b) - min(r, g, b) < 40:
                    shade = max(10, 28 - (255 - min(r, g, b)) // 4)
                    px[x, y] = (shade, shade, shade + 4, a)
        image.save(dark_png, "PNG")
        return True
    except Exception as exc:
        print(f"[icon] Pillow dark variant failed: {exc}")
    shutil.copyfile(light_png, dark_png)
    return False


if __name__ == "__main__":
    main()
