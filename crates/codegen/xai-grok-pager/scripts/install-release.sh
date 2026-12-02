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

path_has_dir() {
    [[ ":$PATH:" == *":$1:"* ]]
}

add_path_line() {
    local file=$1 line=$2
    mkdir -p "$(dirname "$file")" || return 1
    if ! grep -Fqx -- "$line" "$file" 2>/dev/null; then
        printf '\n%s\n' "$line" >> "$file" || return 1
    fi
}

if [[ "$grok_dir" = "$HOME/.grok" ]]; then
    shell=${SHELL:-}
    path_line='export PATH="$HOME/.grok/bin:$PATH"'
    config=
    case "${shell##*/}" in
        zsh) config="${ZDOTDIR:-$HOME}/.zshrc" ;;
        bash) config="$HOME/.bashrc" ;;
        fish)
            config="${XDG_CONFIG_HOME:-$HOME/.config}/fish/config.fish"
            path_line='fish_add_path $HOME/.grok/bin'
            ;;
    esac
    configured=false
    if [[ -n "$config" ]] && add_path_line "$config" "$path_line"; then
        configured=true
        if [[ "${shell##*/}" = bash && "$os" = macos ]]; then
            login_config="$HOME/.bash_profile"
            for file in "$HOME/.bash_profile" "$HOME/.bash_login" "$HOME/.profile"; do
                if [[ -f "$file" ]]; then
                    login_config=$file
                    break
                fi
            done
            add_path_line "$login_config" "$path_line" || configured=false
        fi
    fi

    if ! path_has_dir "$grok_dir/bin" && ! command -v grok >/dev/null 2>&1; then
        for directory in "$HOME/.local/bin" /usr/local/bin; do
            if path_has_dir "$directory" && [[ -d "$directory" && -w "$directory" ]]; then
                for name in grok agent; do
                    if [[ ! -e "$directory/$name" && ! -L "$directory/$name" ]]; then
                        ln -s "$grok_dir/bin/$name" "$directory/$name" || true
                    fi
                done
                break
            fi
        done
    fi
    if path_has_dir "$grok_dir/bin" || [[ "$(command -v grok || true)" -ef "$grok_dir/bin/grok" ]]; then
        echo "Run 'grok' to get started."
        exit 0
    elif [[ "$configured" = true ]]; then
        echo "Open a new terminal, then run 'grok'."
        exit 0
    fi
fi
echo "Run $grok_dir/bin/grok, or add $grok_dir/bin to PATH."
