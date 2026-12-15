from pathlib import Path
import importlib.util
import os
import subprocess
import tempfile
import zipfile
from PIL import Image

root = Path(__file__).resolve().parent.parent
spec = importlib.util.spec_from_file_location("compression", root / "OfficeConversion/compress.py")
worker = importlib.util.module_from_spec(spec)
spec.loader.exec_module(worker)
with tempfile.TemporaryDirectory(prefix="flowcloud-compression-") as folder:
    directory = Path(folder)
    for mode in ("RGBA", "P"):
        image = Image.new(mode, (500, 400))
        if mode == "RGBA":
            image.putdata([(x % 256, y % 256, 120, (x + y) % 256) for y in range(400) for x in range(500)])
        else:
            image.putpalette([value for i in range(256) for value in (i, 0, 255 - i)])
            image.info["transparency"] = 0
        source, output = directory / (mode + ".png"), directory / (mode + "-small.png")
        image.save(source, compress_level=0)
        before = source.read_bytes()
        worker.compress(source, output, "image")
        assert source.read_bytes() == before and output.stat().st_size < len(before)
        assert Image.open(source).convert("RGBA").tobytes() == Image.open(output).convert("RGBA").tobytes()
        print(mode, len(before), "→", output.stat().st_size)
    jpeg = Image.new("RGB", (600, 400), (140, 200, 230))
    exif = jpeg.getexif(); exif[274] = 6
    source, output = directory / "photo.jpg", directory / "photo-small.jpg"
    jpeg.save(source, quality=100, subsampling=0, exif=exif)
    worker.compress(source, output, "image")
    assert Image.open(output).getexif()[274] == 6
    print("JPEG", source.stat().st_size, "→", output.stat().st_size)
    source, output = directory / "data.txt", directory / "data.zip"
    source.write_text("完整文件内容 ABC\n" * 20000)
    before = source.read_bytes()
    worker.compress(source, output, "archive")
    with zipfile.ZipFile(output) as archive:
        assert archive.read(source.name) == before
    print("ZIP", len(before), "→", output.stat().st_size)
    # Incompressible inputs are rejected and leave no misleading output behind.
    source, output = directory / "random.bin", directory / "failed.zip"
    source.write_bytes(os.urandom(1024))
    result = subprocess.run(["/usr/bin/python3", str(root / "OfficeConversion/compress.py"), "--source", str(source), "--output", str(output), "--mode", "archive"], capture_output=True, text=True)
    assert result.returncode == 1 and not output.exists() and source.stat().st_size == 1024, result.stdout + result.stderr
    print("Transparency, orientation, pixel equality, hashes, smaller outputs and rejection cleanup passed")
