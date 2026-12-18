"""ClangNotch.ico for the installer and its shortcuts, from the Mac app's assets/icon.png.

Run on a Mac (it resizes with sips): python3 -I tools/make-ico.py
Each size is stored as PNG inside the .ico, which Windows reads since Vista.
"""
import pathlib, struct, subprocess, tempfile

root = pathlib.Path(__file__).resolve().parent.parent
source = root / "external" / "clangnotch" / "assets" / "icon.png"
target = root / "installer" / "ClangNotch.ico"
sizes = [16, 20, 24, 32, 40, 48, 64, 128, 256]

images = []
with tempfile.TemporaryDirectory() as folder:
    for size in sizes:
        out = pathlib.Path(folder) / f"{size}.png"
        subprocess.run(["sips", "-z", str(size), str(size), str(source), "--out", str(out)], check=True, capture_output=True)
        images.append(out.read_bytes())

offset = 6 + 16 * len(sizes)
entries = b""
for size, data in zip(sizes, images):
    side = 0 if size == 256 else size
    entries += struct.pack("<BBBBHHII", side, side, 0, 0, 1, 32, len(data), offset)
    offset += len(data)
target.write_bytes(struct.pack("<HHH", 0, 1, len(sizes)) + entries + b"".join(images))
print(target, target.stat().st_size, "bytes")
