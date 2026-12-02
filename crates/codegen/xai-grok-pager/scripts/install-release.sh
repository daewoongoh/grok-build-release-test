#!/usr/bin/env bash
# Usage: bash install-release.sh [https://HOST/OWNER/REPO] [VERSION]
set -euo pipefail

repo=${1:-https://github.com/daewoongoh/grok-build-release-test}
repo=${repo%/}
version=${2:-}
grok_dir=${GROK_HOME:-"$HOME/.grok"}

if [[ ! "$repo" =~ ^https://[A-Za-z0-9.-]+(:[0-9]+)?/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]]; then
    echo "Expected an HTTPS repository URL: https://HOST/OWNER/REPO" >&2
    exit 1
fi

case "$(uname -s)" in
    Darwin) os=macos ;;
    Linux) os=linux ;;
    *) echo "This release installer supports macOS and Linux." >&2; exit 1 ;;
esac
case "$(uname -m)" in
    arm64|aarch64) arch=aarch64 ;;
    x86_64) arch=x86_64 ;;
    *) echo "Unsupported architecture: $(uname -m)" >&2; exit 1 ;;
esac
if [[ "$os" = macos && "$arch" = x86_64 ]] &&
   [[ "$(sysctl -n hw.optional.arm64 2>/dev/null || true)" = 1 ]]; then
    arch=aarch64
fi

fetch() {
    curl --proto '=https' --proto-redir '=https' --connect-timeout 15 -fsSL "$@"
}

if [[ -z "$version" ]]; then
    version=$(fetch "$repo/releases/latest/download/stable" | tr -d '\r')
fi
if [[ ! "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "Invalid stable version: $version" >&2
    exit 1
fi

mkdir -p "$grok_dir/downloads" "$grok_dir/bin"
staging=$(mktemp -d "$grok_dir/downloads/.release.XXXXXXXX")
trap 'rm -rf -- "$staging"' EXIT
asset="grok-$version-$os-$arch"
url="$repo/releases/download/v$version/$asset"
expected=$(fetch "$url.sha256" | awk 'NR == 1 {print tolower($1)}')
if [[ ! "$expected" =~ ^[0-9a-f]{64}$ ]]; then
    echo "Invalid SHA-256 checksum for $asset" >&2
    exit 1
fi
fetch "$url" -o "$staging/$asset"
if command -v sha256sum >/dev/null; then
    actual=$(sha256sum "$staging/$asset" | awk '{print $1}')
else
    actual=$(shasum -a 256 "$staging/$asset" | awk '{print $1}')
fi
if [[ "$actual" != "$expected" ]]; then
    echo "SHA-256 mismatch for $asset" >&2
    exit 1
fi
chmod 755 "$staging/$asset"
GROK_HOME="$grok_dir" "$staging/$asset" --version

for name in grok agent; do
    if [[ -e "$grok_dir/bin/$name" && ! -L "$grok_dir/bin/$name" ]]; then
        echo "Existing file at $grok_dir/bin/$name. Use a separate GROK_HOME for this release." >&2
        exit 1
    fi
done
mv -f "$staging/$asset" "$grok_dir/downloads/$asset"
for name in grok agent; do
    ln -s "../downloads/$asset" "$staging/$name"
    if [[ "$os" = macos ]]; then
        mv -fh "$staging/$name" "$grok_dir/bin/$name"
    else
        mv -fT "$staging/$name" "$grok_dir/bin/$name"
    fi
done
echo "Installed: $grok_dir/bin/grok"
echo "Use that path for grok update, or add $grok_dir/bin to PATH."
