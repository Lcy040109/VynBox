#!/bin/bash
# Run from the repository root on macOS with Xcode selected.
set -euo pipefail
tags=with_gvisor,with_utls,no_easytier,no_tailscale,no_zerotier,no_fake_tcp,no_naive,with_low_memory
(
  cd core
  go test -mod=readonly -modfile=apple.mod -count=1 -tags "$tags" apple_flow.go apple_sing.go nodes_import.go apple_flow_test.go
)
if [[ "${1:-}" == --host-test ]]; then exit 0; fi
sdk=$(xcrun --sdk iphoneos --show-sdk-path)
export CC="$(xcrun --sdk iphoneos --find clang)"
export CGO_ENABLED=1 GOOS=ios GOARCH=arm64
export CGO_CFLAGS="-isysroot $sdk -arch arm64 -miphoneos-version-min=15.0"
export CGO_LDFLAGS="$CGO_CFLAGS"
(
  cd core
  go build -mod=readonly -modfile=apple.mod -trimpath -tags "$tags" -ldflags '-s -w' -buildmode=c-archive \
    -o ../ios/VynCore.a apple_exports.go apple_flow.go apple_sing.go nodes_import.go
)
lipo ios/VynCore.a -verify_arch arm64
for symbol in VBParse VBProbe VBCheck VBStart VBInput VBOutput VBStop; do
  grep -w "$symbol" ios/VynCore.h
done
