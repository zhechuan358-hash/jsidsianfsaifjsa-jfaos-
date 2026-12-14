#!/bin/bash
set -eu
cd "$(dirname "$0")"
if pgrep -x FlowCloud >/dev/null; then
    echo "请先从菜单栏退出正在运行的流体云，再重新运行此安装脚本。"
    exit 1
fi
source_app="$PWD/FlowCloud.app"
if [[ ! -x "$source_app/Contents/Resources/FlowCloudBrowserHost" ]]; then source_app="$PWD/Release/FlowCloud.app"; fi
[[ -x "$source_app/Contents/MacOS/FlowCloud" && -x "$source_app/Contents/Resources/FlowCloudBrowserHost" && -d BrowserExtension ]] || { echo "未找到新版应用，请先构建或完整解压安装包。"; exit 1; }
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
