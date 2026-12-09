#!/bin/bash
set -euo pipefail

app_path="$1"
package_cache="$2"
cli_version=1.3.4
mkdir -p "$package_cache"
scratch=$(mktemp -d "$package_cache/staging.XXXXXX")
trap 'rm -rf "$scratch"' EXIT

package_digest() {
  /usr/bin/openssl dgst -sha512 -binary "$1" | /usr/bin/openssl base64 -A
}

extract_cli() {
  local architecture="$1" expected="$2"
  local package="cli-darwin-$architecture-$cli_version.tgz"
  local archive="$package_cache/$package"
  if [[ ! -f "$archive" || "$(package_digest "$archive")" != "$expected" ]]; then
    /usr/bin/curl --fail --silent --show-error --location --proto '=https' --proto-redir '=https' \
      --retry 2 --connect-timeout 10 --max-time 60 \
      --output "$scratch/$package" "https://registry.npmjs.org/@wecom/cli-darwin-$architecture/-/$package"
    if [[ "$(package_digest "$scratch/$package")" != "$expected" ]]; then
      echo "WeCom CLI download failed integrity verification ($architecture)." >&2
      exit 1
    fi
    mv -f "$scratch/$package" "$archive"
  fi
  /usr/bin/tar -xOf "$archive" package/bin/wecom-cli > "$scratch/wecom-cli-$architecture"
  /usr/bin/tar -xOf "$archive" package/LICENSE > "$scratch/LICENSE"
}

# SHA-512 values published by the official @wecom package registry.
extract_cli arm64 'mktTGWYWqwE5exPs/vdiYcwas77G7DPEhAmj1Hl0LqQHUp6tfwplSfJQ/TaESZvmKtoqDglrywtIQeJ0ksFsWA=='
extract_cli x64 'w9TuS95c06uyqbylxNjBCtC3GvR/6Vf6WK1zvsIcif7ivUq6Gu5scssagbD6rBWwhQUJ6o2MQKufpa439mL8bg=='
/usr/bin/lipo -create "$scratch/wecom-cli-arm64" "$scratch/wecom-cli-x64" -output "$scratch/wecom-cli"
/usr/bin/lipo "$scratch/wecom-cli" -verify_arch arm64 x86_64
/usr/bin/install -m 755 "$scratch/wecom-cli" "$app_path/Contents/MacOS/wecom-cli"
/usr/bin/install -m 644 "$scratch/LICENSE" "$app_path/Contents/Resources/WeComCLI-LICENSE.txt"
/usr/bin/codesign --force --sign - --identifier com.lucasfong.nexus.wecom-cli "$app_path/Contents/MacOS/wecom-cli"
