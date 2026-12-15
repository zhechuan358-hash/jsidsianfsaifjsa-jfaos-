"""Quality-first local compression; publish only verified, smaller outputs."""
import argparse
import hashlib
import json
from pathlib import Path
import sys
import zipfile
from PIL import Image, ImageChops, ImageStat


def digest(stream):
    value = hashlib.sha256()
    while chunk := stream.read(1024 * 1024):
        value.update(chunk)
    return value.digest()


def compress_image(source, output):
    with Image.open(source) as original:
        if getattr(original, "n_frames", 1) != 1 or original.mode not in ("RGB", "RGBA", "L", "LA", "P"):
            raise ValueError("暂不压缩多帧或高位深图片，避免损失质量")
        if original.width * original.height > 40_000_000:
            raise ValueError("单张图片上限为 4000 万像素")
        original.load()
        metadata = {}
        if original.info.get("icc_profile"):
            metadata["icc_profile"] = original.info["icc_profile"]
        if original.getexif():
            metadata["exif"] = original.getexif().tobytes()
        if original.format == "PNG":
            original.save(output, "PNG", optimize=True, compress_level=9, **metadata)
        elif original.format == "JPEG":
            original.save(output, "JPEG", quality=95, subsampling=0, optimize=True, **metadata)
        else:
            raise ValueError("图片压缩支持 PNG / JPEG")
        with Image.open(output) as actual:
            actual.load()
            if actual.size != original.size or actual.getexif() != original.getexif():
                raise ValueError("尺寸或方向校验失败")
            if actual.info.get("icc_profile") != original.info.get("icc_profile"):
                raise ValueError("色彩配置校验失败")
            if original.format == "PNG":
                if actual.convert("RGBA").tobytes() != original.convert("RGBA").tobytes():
                    raise ValueError("无损像素校验失败")
            else:
                difference = ImageChops.difference(actual.convert("RGB"), original.convert("RGB"))
                # High quality only: no resizing and tightly bounded decoding error.
                if max(ImageStat.Stat(difference).rms) > 2.0:
                    raise ValueError("未达到高质量阈值，原文件已保留")


def compress_archive(source, output):
    with zipfile.ZipFile(output, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=9) as archive:
        archive.write(source, arcname=source.name)
    with zipfile.ZipFile(output) as archive:
        if archive.namelist() != [source.name] or archive.testzip():
            raise ValueError("压缩包完整性校验失败")
        with source.open("rb") as original, archive.open(source.name) as actual:
            if digest(original) != digest(actual):
                raise ValueError("解压后的文件与原文件不一致")


def compress(source, output, mode):
    if mode == "image":
        compress_image(source, output)
    else:
        compress_archive(source, output)
    if not 0 < output.stat().st_size < source.stat().st_size:
        raise ValueError("在当前质量要求下无法进一步缩小，原文件已保留")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--source", required=True)
    parser.add_argument("--output", required=True)
    parser.add_argument("--mode", choices=("image", "archive"), required=True)
    args = parser.parse_args()
    output = Path(args.output)
    try:
        compress(Path(args.source), output, args.mode)
        print(json.dumps({"ok": True}))
    except Exception as error:
        output.unlink(missing_ok=True)
        print(json.dumps({"ok": False, "message": str(error)}, ensure_ascii=False))
        sys.exit(1)


if __name__ == "__main__":
    main()
