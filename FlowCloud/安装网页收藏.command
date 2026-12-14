#!/bin/bash
set -eu
cd "$(dirname "$0")"
if pgrep -x FlowCloud >/dev/null; then
    echo "请先从菜单栏退出正在运行的流体云，再重新运行此安装脚本。"
    exit 1
fi
source_app="$PWD/FlowCloud.app"
if [[ ! -d "$source_app" ]]; then source_app="$PWD/Release/FlowCloud.app"; fi
[[ -d "$source_app" && -d BrowserExtension ]] || { echo "请先完整解压安装包。"; exit 1; }
destination="$HOME/Applications/FlowCloud.app"
extension_dir="$HOME/Library/Application Support/FlowCloud/BrowserExtension"
mkdir -p "$HOME/Applications" "$extension_dir"
/usr/bin/ditto "$source_app" "$destination"
/usr/bin/ditto BrowserExtension "$extension_dir"
"$destination/Contents/Resources/FlowCloudBrowserHost" --register
echo "打开 Chrome / Edge 的扩展管理页，开启开发者模式，加载以下目录："
echo "$extension_dir"
open "$extension_dir"
open "$destination"
