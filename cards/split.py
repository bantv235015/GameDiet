
from PIL import Image
from pathlib import Path

# Chỉnh các giá trị này theo ảnh của bạn
input_file = Path(r"D:\Users\Godot_Project\sprite\asset_cards.png")
output_dir = Path(r"D:\Users\Godot_Project\sprite")
tile_w = 71
tile_h = 95

output_dir.mkdir(parents=True, exist_ok=True)
img = Image.open(input_file).convert("RGBA")
width, height = img.size

cols = width // tile_w
rows = height // tile_h

for y in range(rows):
    for x in range(cols):
        tile = img.crop((
            x * tile_w,
            y * tile_h,
            (x + 1) * tile_w,
            (y + 1) * tile_h
        ))
        tile.save(output_dir / f"sprite_{y+1:02}_{x+1:02}.png")

print(f"Done: exported {rows * cols} sprites.")
