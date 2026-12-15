#!/usr/bin/env python3
"""Validate the generated release feed against the exact signed app archive."""
import base64
import plistlib
import subprocess
import sys
import xml.etree.ElementTree as ET
from pathlib import Path


def validate(feed, archive, info, verifier, download_url):
    namespace = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"
    with open(info, "rb") as stream:
        metadata = plistlib.load(stream)
    items = ET.parse(feed).findall("./channel/item")
    if len(items) != 1:
        raise ValueError("发布目录必须只包含一个应用更新包")
    item = items[0]
    enclosure = item.find("enclosure")
    if enclosure is None or enclosure.get("url") != download_url or not download_url.startswith("https://"):
        raise ValueError("更新包下载地址不一致或未使用 HTTPS")
    if item.findtext(namespace + "version") != metadata["CFBundleVersion"]:
        raise ValueError("更新构建号与应用不一致")
    if item.findtext(namespace + "shortVersionString") != metadata["CFBundleShortVersionString"]:
        raise ValueError("显示版本与应用不一致")
    if int(enclosure.get("length", "-1")) != Path(archive).stat().st_size:
        raise ValueError("更新包大小不一致")
    if item.findtext(namespace + "minimumSystemVersion") != metadata["LSMinimumSystemVersion"]:
        raise ValueError("最低系统版本不一致")
    signature = enclosure.get(namespace + "edSignature", "")
    if len(base64.b64decode(signature, validate=True)) != 64:
        raise ValueError("更新包缺少有效的 Ed25519 签名")
    subprocess.run([verifier, archive, metadata["SUPublicEDKey"], signature], check=True)


if __name__ == "__main__":
    try:
        if len(sys.argv) != 6:
            raise ValueError("用法：validate_appcast.py feed archive Info.plist verifier download-url")
        validate(*sys.argv[1:])
    except (ValueError, KeyError, OSError, ET.ParseError, subprocess.CalledProcessError) as error:
        print("发布校验失败：" + str(error), file=sys.stderr)
        sys.exit(1)
