#!/bin/sh
# Trusted tarballs produced by build_openwrt_packages.py --stage-apk.
# Run in a disposable Linux container as root so ownership is recorded correctly.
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

build_package() (
  label=$1
  mkdir "$tmp/$label"
  cd "$tmp/$label"
  tar -xzf "$stage/$label.tar.gz"
  version=$(cat VERSION)
  echo "$version" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$'
  package="VynBox-OpenWrt-25.12-v$version-$label.apk"
  name=vynbox
  arch=$label
  description="VynBox router daemon and Web UI"
  depends=libc
  set -- --script post-install:post-install
  if [ "$label" = LuCI-all ]; then
    name=luci-app-vynbox
    arch=noarch
    description="LuCI integration for VynBox"
    depends="luci-base ucode rpcd-mod-ucode"
    set -- "$@" --script post-upgrade:post-install
  else
    set -- "$@" --script pre-deinstall:pre-deinstall
  fi
  (cd files && sha256sum -c ../SHA256SUMS)
  apk mkpkg --info "name:$name" --info "version:$version-r1" \
    --info "arch:$arch" --info "depends:$depends" --info "description:$description" \
    --info "license:GPL-3.0-only" --info "url:https://github.com/Lcy040109/VynBox" \
    --info "maintainer:VynBox Project" --info "origin:$name" \
    "$@" --files files --output "$package"
  # Packages are deliberately unsigned. Verify the complete payload by extraction.
  apk verify --allow-untrusted "$package"
  apk adbdump --allow-untrusted "$package" > metadata
  grep -F "name: $name" metadata
  grep -F "arch: $arch" metadata
  grep -F "version: $version-r1" metadata
  mkdir extracted
  apk extract --allow-untrusted --destination extracted "$package"
  (cd extracted && sha256sum -c ../SHA256SUMS)
  if [ "$name" = vynbox ]; then
    test -x extracted/usr/bin/vynbox-router
    test -x extracted/etc/init.d/vynbox
    test "$(stat -c %a extracted/etc/config/vynbox)" = 600
  fi
  cp "$package" "$out/$package"
  sha256sum "$out/$package"
)
for label in aarch64_cortex-a53 aarch64_generic x86_64 LuCI-all; do
  build_package "$label"
done
