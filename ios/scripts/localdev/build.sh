#!/bin/bash
# Build the app extension's networking dependency from pinned sources.
# StikJIT (MPL-2.0) and idevice (MIT) retain their upstream licenses.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
out=$1
tmp=$(mktemp -d)
cd "$tmp"
fetch() {
    local dir=$1 repo=$2 rev=$3 sha=$4
    curl -fsSL --retry 3 "https://codeload.github.com/$repo/tar.gz/$rev" -o "$dir.tgz"
    echo "$sha  $dir.tgz" | shasum -a 256 -c -
    mkdir "$dir"
    tar -xzf "$dir.tgz" -C "$dir" --strip-components=1
    (cd "$dir" && git apply "$here/$dir.patch")
}
fetch idev SideStore/idevice 3e55c8486b2057e40c1f74aaaa1155c82341cf76 15fa01393b5dd9b77c012582f1c7f5711013185b1ddc498d38f06ea168870e8a
fetch stik StikDebug/StikJIT 32287268fa5824f9edce4cb359f5833ce0cf7b00 ed38ff2e296b1de00b7b664f8ff10b2e10c843375b9422e5cef7fb1d6b42e3d0
export IPHONEOS_DEPLOYMENT_TARGET=17.4
(cd idev && cargo build --locked -p idevice-ffi --target aarch64-apple-ios --release --features cryptexd)
grep -q 'tunnel_create_rppairing_on_interface' idev/ffi/idevice.h
cp idev/ffi/idevice.h idev/target/aarch64-apple-ios/release/libidevice_ffi.a stik/idevice/
cd stik
xcodegen generate
xcodebuild archive -quiet -project StikJIT.xcodeproj -scheme StikJIT -destination 'generic/platform=iOS' \
    -archivePath "$tmp/StikJIT" SKIP_INSTALL=NO BUILD_LIBRARY_FOR_DISTRIBUTION=NO CODE_SIGNING_ALLOWED=NO
xcodebuild -create-xcframework -allow-internal-distribution -framework "$tmp/StikJIT.xcarchive/Products/Library/Frameworks/StikJIT.framework" -output "$out"
