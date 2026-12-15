#!/bin/bash
set -eu
cd "$(dirname "$0")"
modules="$HOME/Library/Application Support/FlowCloud/ConversionPython"
staging=$(mktemp -d)
trap 'rm -r "$staging"' EXIT
/usr/bin/python3 -m pip install --no-compile --target "$staging/modules" -r requirements.txt --index-url https://pypi.tuna.tsinghua.edu.cn/simple
PYTHONPATH="$staging/modules" PYTHONNOUSERSITE=1 /usr/bin/python3 -c 'import fitz, pdf2docx, openpyxl, PIL; assert fitz.VersionBind=="1.24.14"; print("文档转换与压缩组件已就绪")'
mkdir -p "$(dirname "$modules")"
if [[ -d "$modules" ]]; then mv "$modules" "$staging/previous"; fi
ditto "$staging/modules" "$modules"
