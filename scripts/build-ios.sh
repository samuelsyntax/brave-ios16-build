#!/usr/bin/env bash
set -euo pipefail

workspace="$(cd "$(dirname "$0")/.." && pwd)"
patch="$workspace/patches/brave-1.101.65-ios16-backport-wip.patch"
artifacts="$workspace/artifacts"
mkdir -p "$artifacts"
exec > >(tee "$artifacts/build.log" | python3 -u "$workspace/scripts/show_build_progress.py") 2>&1

if [[ -d /Applications/Xcode_27.2.app/Contents/Developer ]]; then
  export DEVELOPER_DIR=/Applications/Xcode_27.2.app/Contents/Developer
fi
xcodebuild -version
xcrun --sdk iphoneos --show-sdk-version
df -h "${RUNNER_TEMP:-$workspace}"

if [[ "${BRAVE_IOS_LEAN_BUILD:-false}" == "true" ]]; then
  build_root="$RUNNER_TEMP/brave-ios-build"
  mkdir "$build_root"
else
  build_root="$(mktemp -d "${RUNNER_TEMP:-$workspace}/brave-ios-build.XXXXXX")"
fi
core="$build_root/src/brave"
git clone --depth 1 --branch v1.101.65 https://github.com/brave/brave-core.git "$core"
cd "$core"
test "$(git rev-parse HEAD)" = 484fba21b2efdb19dd9318760bcfa0650394555f

# Large batches of patch metadata requests can exhaust macOS process slots.
python3 - <<'PY'
from pathlib import Path

patcher = Path("build/commands/lib/gitPatcher.js")
text = patcher.read_text()
changes = {
    "    const prepOps = []\n": "    const patchSets = []\n",
    "      prepOps.push(\n        this.getAppliesTo(patchData.patchPath)\n":
        "      patchSets.push(\n        await this.getAppliesTo(patchData.patchPath)\n",
    "    const patchSets = await Promise.all(prepOps)\n": "",
}
for before, after in changes.items():
    assert text.count(before) == 1
    text = text.replace(before, after)
patcher.write_text(text)
PY

echo "[build] Syncing Chromium and applying Brave's upstream patches"
pnpm run init --target_os=ios --no-history
test "$(git rev-parse HEAD)" = 484fba21b2efdb19dd9318760bcfa0650394555f
df -h "$build_root"
git apply --check "$patch"
git apply "$patch"
git -C "$build_root/src" apply --check "$workspace/patches/chromium-ios16.patch"
git -C "$build_root/src" apply "$workspace/patches/chromium-ios16.patch"

native_output="$build_root/src/out/ios_Release_arm64"
if [[ "${BRAVE_IOS_LEAN_BUILD:-false}" == "true" ]]; then
  python3 - <<'PY'
from pathlib import Path

path = Path("build/commands/lib/buildArgs.ts")
text = path.read_text()
target = "    args.ios_deployment_target = '16.4'\n"
assert text.count(target) == 1
path.write_text(text.replace(target, target + "    args.symbol_level = 0\n"))
PY
  cache_dir="$RUNNER_TEMP/brave-ios16-native-cache"
  if [[ -d "$cache_dir" ]]; then
    mkdir -p "$(dirname "$native_output")"
    mv "$cache_dir" "$native_output"
  fi
  save_native_output() {
    if [[ -d "$native_output" ]]; then
      if [[ -f "$native_output/build.ninja" ]]; then
        (cd "$build_root/src" && gn desc "$native_output" //brave/ios:brave_ios deps --all) \
          > "$artifacts/native-dependencies.txt" || true
      fi
      mv "$native_output" "$cache_dir"
      printf 'native-cache-ready=true\n' >> "$GITHUB_OUTPUT"
    fi
  }
  trap save_native_output EXIT
fi
export PATH="$PATH:$core/vendor/depot_tools"
pnpm run ios_bootstrap

native_products_ready() {
  [[ -s "$native_output/args.xcconfig" ]] || return 1
  local framework
  for framework in BraveCore NalaAssets PartitionAllocSupport; do
    [[ -s "$native_output/$framework.xcframework/Info.plist" ]] || return 1
  done
}

# These Swift sources compile in Xcode and are not inputs to BraveCore's GN build.
native_stamp="$native_output/.brave-ios16-native-fingerprint"
native_fingerprint_for_script() {
  {
    set -e
    git rev-parse HEAD
    git -C "$build_root/src" rev-parse HEAD
    xcodebuild -version
    xcrun --sdk iphoneos --show-sdk-build-version
    node --version
    pnpm --version
    git diff --binary HEAD -- . \
      ':(exclude,glob)ios/brave-ios/Sources/**/*.swift' \
      ':(exclude,glob)ios/brave-ios/App/**/*.swift'
    shasum -a 256 "$workspace/patches/chromium-ios16.patch"
    printf '%s  %s\n' "$1" "$workspace/scripts/build-ios.sh"
  } | shasum -a 256 | cut -d ' ' -f 1
}

script_hash="$(shasum -a 256 "$workspace/scripts/build-ios.sh" | cut -d ' ' -f 1)"
native_fingerprint="$(native_fingerprint_for_script "$script_hash")"
cached_fingerprint=""
if [[ -s "$native_stamp" ]] && native_products_ready; then
  cached_fingerprint="$(cat "$native_stamp")"
  # Migrate caches from a reviewed script revision with identical native inputs.
  if [[ "$cached_fingerprint" != "$native_fingerprint" &&
        "$script_hash" == "${BRAVE_IOS_COMPATIBLE_BUILD_SCRIPT_HASH:-}" &&
        -n "${BRAVE_IOS_PREVIOUS_BUILD_SCRIPT_HASH:-}" ]]; then
    previous_fingerprint="$(native_fingerprint_for_script "$BRAVE_IOS_PREVIOUS_BUILD_SCRIPT_HASH")"
    if [[ "$cached_fingerprint" == "$previous_fingerprint" ]]; then
      cached_fingerprint="$native_fingerprint"
    fi
  fi
fi

if [[ "$cached_fingerprint" == "$native_fingerprint" ]]; then
  echo "[build] Reusing completed arm64 iOS 16.4 BraveCore frameworks"
else
  if [[ -f "$native_stamp" ]]; then
    rm -f -- "$native_stamp"
  fi
  echo "[build] Compiling BraveCore for arm64 iOS 16.4"
  pnpm run build Release --target_os=ios --target_arch=arm64 \
    --target_environment=device --ninja k:0
  native_products_ready
fi
printf '%s\n' "$native_fingerprint" > "$native_stamp"
node build/commands/scripts/iosCommands.js ios_update_current_link Release \
  --target_arch arm64 --target_environment device

# The native build and generated resources are ready before Xcode resolves SPM.
python3 - <<'PY'
from pathlib import Path

scheme = Path("ios/brave-ios/App/Client.xcodeproj/xcshareddata/xcschemes/Release.xcscheme")
text = scheme.read_text()
command = "--configuration Release&#10;"
assert text.count(command) == 1
scheme.write_text(text.replace(command, "--configuration Release --only_update_symlink&#10;"))
PY
df -h "$build_root"

derived="$build_root/derived"
echo "[build] Compiling and linking the iOS app"
xcodebuild build \
  -project ios/brave-ios/App/Client.xcodeproj \
  -scheme Release \
  -configuration Release \
  -destination 'generic/platform=iOS' \
  -derivedDataPath "$derived" \
  brave_version_build=65 \
  CODE_SIGNING_ALLOWED=NO

app="$derived/Build/Products/Release-iphoneos/Client.app"
app_min="$(/usr/libexec/PlistBuddy -c 'Print :MinimumOSVersion' "$app/Info.plist")"
test "$app_min" = 16.4
app_id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Info.plist")"
test "$app_id" = com.brave.ios.browser.ios16backport
test ! -e "$app/PlugIns/AutoFillProvider.appex"

for binary in "$app/Client" "$app/Frameworks/BraveCore.framework/BraveCore"; do
  xcrun lipo "$binary" -verify_arch arm64
  details="$(xcrun vtool -arch arm64 -show-build "$binary")"
  printf '%s\n' "$details"
  minimum="$(printf '%s\n' "$details" | awk '$1 == "minos" { print $2 }')"
  case "$minimum" in
    16.4|16.4.0) ;;
    *) printf 'Unexpected device deployment target: %s\n' "$minimum" >&2; exit 1 ;;
  esac
done

mkdir -p "$build_root/package/Payload"
echo "[build] Validating and packaging the unsigned IPA"
ditto "$app" "$build_root/package/Payload/Client.app"
device_ipa="$build_root/Brave-1.101.65-iOS16-unsigned.ipa"
ditto -c -k --keepParent "$build_root/package/Payload" \
  "$device_ipa"
python3 "$workspace/scripts/validate_device_ipa.py" "$device_ipa"
mv "$device_ipa" "$artifacts/"
