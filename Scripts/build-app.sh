#!/bin/bash
set -euo pipefail

project_dir=$(cd "$(dirname "$0")/.." && pwd)
binary_path="$project_dir/.build/release/NotchUsage"
bundle_name=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleName' "$project_dir/Resources/Info.plist")
app_path="${CODEX_NOTCH_APP_PATH:-$HOME/Applications/$bundle_name.app}"

swift build --package-path "$project_dir" -c release

if [[ ! -x "$binary_path" ]]; then
  echo "Release binary not found: $binary_path" >&2
  exit 1
fi

mkdir -p "$app_path/Contents/MacOS" "$app_path/Contents/Resources"

cp "$binary_path" "$app_path/Contents/MacOS/NotchUsage"
cp "$project_dir/Resources/Info.plist" "$app_path/Contents/Info.plist"
cp "$project_dir/Resources/AppIcon.icns" "$app_path/Contents/Resources/AppIcon.icns"
cp "$project_dir/Resources/FloatingBallIcon.png" "$app_path/Contents/Resources/FloatingBallIcon.png"
cp "$project_dir/Resources/PicGoCoreWorker.cjs" "$app_path/Contents/Resources/PicGoCoreWorker.cjs"
bash "$project_dir/Scripts/bundle-wecom-cli.sh" "$app_path" "$project_dir/.build/wecom-cli"
if [[ -d "$project_dir/Resources/SidebarIcons" ]]; then
  mkdir -p "$app_path/Contents/Resources/SidebarIcons"
  cp -R "$project_dir/Resources/SidebarIcons/." "$app_path/Contents/Resources/SidebarIcons"
fi

# Documents may be backed by a file provider that writes Finder metadata while
# this bundle is being assembled. Those attributes invalidate strict signature
# checks, so clear the exact output bundle immediately before and after signing.
xattr -cr "$app_path"
# A plain ad-hoc signature derives its designated requirement from the binary
# CDHash. That hash changes on every local rebuild, so macOS Accessibility/TCC
# treats the freshly built bundle as a different app and drops the previously
# granted permission. Pin the requirement to Nexus's stable bundle identifier
# instead; users only need to approve accessibility once after this migration.
bundle_identifier=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app_path/Contents/Info.plist")
designated_requirement="designated => identifier \"$bundle_identifier\""
# The embedded CLI is signed separately. Apply Nexus's requirement only to Nexus.
codesign --force --sign - -r="$designated_requirement" \
  --entitlements "$project_dir/Resources/Nexus.entitlements" "$app_path"
xattr -cr "$app_path"
codesign --verify --deep --strict "$app_path"

echo "Built: $app_path"
