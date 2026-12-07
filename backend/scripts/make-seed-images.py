"""Generate 3 small solid-colour JPEG placeholders for seeded demo posts."""
import os
from PIL import Image, ImageDraw

OUT = os.path.join(os.path.dirname(__file__), "..", "uploads")
SPECS = [
    ("seed-1.jpg", (255, 183, 77), "Sunrise"),
    ("seed-2.jpg", (129, 199, 132), "Coffee"),
    ("seed-3.jpg", (255, 138, 101), "Golden hour"),
]
os.makedirs(OUT, exist_ok=True)
for name, color, label in SPECS:
    img = Image.new("RGB", (800, 600), color)
    d = ImageDraw.Draw(img)
    d.text((30, 270), label, fill=(255, 255, 255))
    d.text((30, 300), "Private Insta demo image", fill=(255, 255, 255))
    img.save(os.path.join(OUT, name), "JPEG", quality=85)
    print("wrote", name)
