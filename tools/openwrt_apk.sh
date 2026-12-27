#!/bin/sh
# Build VynBox OpenWrt 25.12 APKs using apk-tools 3 inside a Linux root container.
set -eu
umask 022
[ "$#" = 2 ] || { echo "Usage: $0 STAGE OUTPUT" >&2; exit 2; }
[ "$(id -u)" = 0 ] || { echo "Use a root container or fakeroot" >&2; exit 1; }
stage=$(cd "$1" && pwd)
mkdir -p "$2"
out=$(cd "$2" && pwd)
tmp=$(mktemp -d /tmp/vynbox-apk.XXXXXXXX)
trap 'rm -rf "$tmp"' EXIT
export SOURCE_DATE_EPOCH=1766000000
apk --version

build_unified_apk() (
  label=$1
  tarball="$stage/vynbox-unified-$label.tar.gz"
  [ -f "$tarball" ] || return 1
  mkdir "$tmp/unified-$label"
  cd "$tmp/unified-$label"
  tar -xzf "$tarball"
  name=$(cat NAME)
  version=$(cat VERSION)
  depends=$(cat DEPENDS)
  echo "$version" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$'
  package="VynBox-OpenWrt-25.12-v$version-$label.apk"
  (cd files && sha256sum -c ../SHA256SUMS)
  apk mkpkg --info "name:$name" --info "version:$version-r1" \
    --info "arch:$label" --info "depends:$depends" \
    --info "description:VynBox multi-core OpenWrt proxy platform (ClashOO-based LuCI UI)" \
    --info "license:GPL-3.0-only" --info "url:https://github.com/Lcy040109/VynBox" \
    --info "maintainer:VynBox Project" --info "origin:$name" \
    --script post-install:post-install \
    --script post-upgrade:post-install \
    --script pre-deinstall:pre-deinstall \
    --files files --output "$package"
  apk verify --allow-untrusted "$package"
  apk adbdump --allow-untrusted "$package" > metadata
  grep -F "name: $name" metadata
  grep -F "arch: $label" metadata
  grep -F "version: $version-r1" metadata
  mkdir extracted
  apk extract --allow-untrusted --destination extracted "$package"
  (cd extracted && sha256sum -c ../SHA256SUMS)
  test -x extracted/etc/init.d/vynbox
  test -x extracted/usr/share/rpcd/ucode/luci.vynbox
  test "$(stat -c %a extracted/etc/config/vynbox)" = 600
  test -f extracted/www/luci-static/resources/view/vynbox/overview.js
  test -f extracted/www/luci-static/resources/view/vynbox/config.js
  test -f extracted/www/luci-static/resources/view/vynbox/system.js
  test -f extracted/usr/lib/lua/luci/i18n/vynbox.zh-cn.lmo
  cp "$package" "$out/$package"
  sha256sum "$out/$package"
)

build_concord_apk() (
  label=$1
  tarball="$stage/concord-$label.tar.gz"
  [ -f "$tarball" ] || return 0
  mkdir "$tmp/concord-$label"
  cd "$tmp/concord-$label"
  tar -xzf "$tarball"
  version=$(cat VERSION)
  name=$(cat NAME)
  depends=$(cat DEPENDS)
  license=$(cat LICENSE)
  package="$name-OpenWrt-25.12-v$version-$label.apk"
  (cd files && sha256sum -c ../SHA256SUMS)
  apk mkpkg --info "name:$name" --info "version:$version-r1" \
    --info "arch:$label" --info "depends:$depends" \
    --info "description:Concord Rust proxy core for VynBox" \
    --info "license:$license" --info "url:https://github.com/concord-net/concord" \
    --info "maintainer:VynBox Project" --info "origin:$name" \
    --script post-install:post-install \
    --script post-upgrade:post-install \
    --files files --output "$package"
  apk verify --allow-untrusted "$package"
  mkdir extracted
  apk extract --allow-untrusted --destination extracted "$package"
  (cd extracted && sha256sum -c ../SHA256SUMS)
  test -x extracted/usr/bin/concord
  cp "$package" "$out/$package"
  sha256sum "$out/$package"
)

for label in aarch64_cortex-a53 aarch64_generic x86_64; do
  build_unified_apk "$label"
  build_concord_apk "$label"
done
