#!/bin/bash
set -euo pipefail
version=2.11.0
checksum=34940e60a4f8a0b1c3bcbb8a6ecc15a0708b55d0b667e9a3bfc732df354bb89e
cache="${SPARKLE_CACHE_DIR:-$HOME/Library/Caches/FlowCloud/Sparkle}"
archive="$cache/Sparkle-$version.tar.xz"
framework="$cache/Sparkle-$version"
mkdir -p "$cache"
staging=$(mktemp -d "$cache/sparkle.XXXXXX")
trap 'rm -rf "$staging"' EXIT
if [[ ! -f "$archive" ]]; then
    curl --fail --silent --show-error --location --retry 3 --connect-timeout 20 --max-time 180 \
        "https://github.com/sparkle-project/Sparkle/releases/download/$version/Sparkle-$version.tar.xz" -o "$staging/archive.tar.xz"
    mv "$staging/archive.tar.xz" "$archive"
fi
actual=$(shasum -a 256 "$archive" | cut -d ' ' -f 1)
[[ "$actual" == "$checksum" ]] || { echo "Sparkle 下载校验失败，请移走 $archive 后重试。" >&2; exit 1; }
if [[ ! -f "$framework/.complete" ]]; then
    mkdir "$staging/framework"
    tar -xf "$archive" -C "$staging/framework"
    [[ -x "$staging/framework/bin/generate_appcast" && -f "$staging/framework/Sparkle.framework/Sparkle" ]]
    touch "$staging/framework/.complete"
    if [[ -d "$framework" ]]; then mv "$framework" "$staging/previous"; fi
    mv "$staging/framework" "$framework"
fi
printf '%s\n' "$framework"
