#!/bin/zsh
# Build a side-by-side, unsigned iSurface P2P receiver IPA. Runs on a Mac
# with Xcode (not Command Line Tools alone), XcodeGen, zip and ditto.
set -euo pipefail

root=${0:A:h:h}
cd "$root"

command -v xcodegen >/dev/null || {
  echo "xcodegen is required (brew install xcodegen)" >&2
  exit 2
}
command -v xcodebuild >/dev/null || {
  echo "Xcode is required; xcode-select points at: $(xcode-select -p)" >&2
  exit 2
}

xcodegen generate

derived="$root/build/p2p-derived"
ipa="$root/build/iSurface-P2P-unsigned.ipa"
mkdir -p "$root/build"

xcodebuild \
  -project OpenSidecar.xcodeproj \
  -scheme OpenSidecariOS \
  -configuration Release \
  -sdk iphoneos \
  -destination 'generic/platform=iOS' \
  -derivedDataPath "$derived" \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  DEVELOPMENT_TEAM= \
  MARKETING_VERSION='1.37.1-120.14-p2p.2' \
  CURRENT_PROJECT_VERSION=1 \
  build

apps=("$derived"/Build/Products/Release-iphoneos/*.app(N))
(( ${#apps} == 1 )) || { echo "cannot identify built .app in $derived/Build/Products/Release-iphoneos" >&2; exit 1; }
app="${apps[1]}"

stage=$(mktemp -d "${TMPDIR:-/tmp}/isurface-p2p-ipa.XXXXXX")
trap 'rm -rf "$stage"' EXIT
mkdir -p "$stage/Payload"
ditto "$app" "$stage/Payload/${app:t}"
rm -f "$ipa"
(cd "$stage" && ditto -c -k --sequesterRsrc Payload "$ipa")

echo "IPA: $ipa"
shasum -a 256 "$ipa"
echo "Install only this separate receiver on the TrollStore iPad. The existing OpenDisplay receiver is not replaced."
