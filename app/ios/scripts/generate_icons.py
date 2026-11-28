from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parents[3]
SOURCE = ROOT / "app" / "assets" / "logo.png"
TARGET = ROOT / "app" / "ios" / "Runner" / "Assets.xcassets" / "AppIcon.appiconset"

TARGET.mkdir(parents=True, exist_ok=True)
image = Image.open(SOURCE).convert("RGBA")
canvas = Image.new("RGB", (1024, 1024), "white")
image.thumbnail((860, 860), Image.Resampling.LANCZOS)
canvas.paste(image, ((1024 - image.width) // 2, (1024 - image.height) // 2), image)
canvas.save(TARGET / "Icon-1024.png", optimize=True)
(TARGET / "Contents.json").write_text(
    '{\n'
    '  "images" : [\n'
    '    {\n'
    '      "filename" : "Icon-1024.png",\n'
    '      "idiom" : "universal",\n'
    '      "platform" : "ios",\n'
    '      "size" : "1024x1024"\n'
    '    }\n'
    '  ],\n'
    '  "info" : {\n'
    '    "author" : "xcode",\n'
    '    "version" : 1\n'
    '  }\n'
    '}\n',
    encoding="utf-8",
)
