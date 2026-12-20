#!/bin/bash
set -euo pipefail
: "${VERSION:?}" "${CPU:?}" "${RUNNER_TEMP:?}"
out="$RUNNER_TEMP/apple"
mkdir -p "$out"
if [[ "$1" == macOS ]]; then
  arch=$CPU
  if [[ "$CPU" == x86_64 ]]; then arch=x64; fi
  name=VynBox-macOS-v$VERSION-$arch.dmg
  src=build/macos/Build/Products/Release/VynBox.app
  stage="$RUNNER_TEMP/dmg"
  mount="$RUNNER_TEMP/mounted"
  mkdir "$stage" "$mount" "$RUNNER_TEMP/installed"
  ditto "$src" "$stage/VynBox.app"
  app="$stage/VynBox.app"
  # Optional cores ship inside the bundle as unmodified, hash-pinned upstream files.
  python3 tools/stage_macos_cores.py "$app" "$CPU"
  codesign --force --sign - "$app/Contents/MacOS/VynBoxCore"
  codesign --force --sign - --entitlements macos/Runner/Release.entitlements "$app"
  codesign --verify --deep --strict --verbose=2 "$app"
  codesign -dv --verbose=4 "$app" 2>&1 | grep -i adhoc
  ln -s /Applications "$stage/Applications"
  hdiutil create -volname VynBox -srcfolder "$stage" -format UDZO "$out/$name"
  hdiutil verify "$out/$name"
  hdiutil attach -readonly -nobrowse -mountpoint "$mount" "$out/$name"
  trap 'hdiutil detach "$mount"' EXIT
  app="$RUNNER_TEMP/installed/VynBox.app"
  ditto "$mount/VynBox.app" "$app"
  codesign --verify --deep --strict --verbose=2 "$app"
  for core in mihomo-smart sing-box xray; do
    test -x "$app/Contents/Resources/cores/$core"
    grep -q "$(shasum -a 256 "$app/Contents/Resources/cores/$core" | cut -d' ' -f1)" lib/cores/bundled_cores.dart
  done
  /usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "$app/Contents/Info.plist"
  # Walk all real dependencies, including nested plugin frameworks.
  python3 - "$app" "$CPU" <<'PY'
import pathlib, subprocess, sys
app, arch = sys.argv[1:]
count = 0
for path in pathlib.Path(app).rglob('*'):
    if path.is_symlink() or not path.is_file():
        continue
    with path.open('rb') as f:
        if f.read(4).hex() not in ('cffaedfe','cafebabe','cafebabf','feedfacf'):
            continue
    if 'Mach-O' in subprocess.check_output(['file','-b',str(path)],text=True):
        subprocess.run(['lipo',str(path),'-verify_arch',arch],check=True)
        count += 1
assert count >= 4
print('Mach-O files verified',count,arch)
PY
  # Smoke check the copied release on a clean, disposable runner with no profiles.
  python3 - "$app/Contents/MacOS/VynBox" <<'PY'
import subprocess, sys, time
with subprocess.Popen([sys.argv[1]],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL) as proc:
    try:
        time.sleep(12)
        if proc.poll() is not None:
            raise SystemExit('Application quit during startup')
        print('Copied app remained running for 12s')
    finally:
        if proc.poll() is None:
            proc.terminate()
            try: proc.wait(timeout=8)
            except subprocess.TimeoutExpired: proc.kill()
PY
else
  name=VynBox-iOS-iPadOS-v$VERSION-unsigned.ipa
  app="$RUNNER_TEMP/VynBoxDerived/Build/Products/Release-iphoneos/Runner.app"
  provider="$app/PlugIns/PacketTunnel.appex"
  for bundle in "$app" "$provider"; do
    test ! -e "$bundle/embedded.mobileprovision"
    if codesign -dv "$bundle" 2>/dev/null; then echo "Unexpected signature"; exit 1; fi
    test "$(plutil -extract CFBundleShortVersionString raw "$bundle/Info.plist")" = "$VERSION"
    plutil -extract MinimumOSVersion raw "$bundle/Info.plist"
  done
  test "$(plutil -extract CFBundleIdentifier raw "$app/Info.plist")" = com.vynbox.client
  test "$(plutil -extract CFBundleIdentifier raw "$provider/Info.plist")" = com.vynbox.client.PacketTunnel
  payload="$RUNNER_TEMP/Payload"
  mkdir "$payload"
  ditto "$app" "$payload/Runner.app"
  ditto -c -k --keepParent --norsrc "$payload" "$out/$name"
  unzip -tq "$out/$name"
  unzip -Z1 "$out/$name" > "$RUNNER_TEMP/entries.txt"
  grep -Fx Payload/Runner.app/PlugIns/PacketTunnel.appex/PacketTunnel "$RUNNER_TEMP/entries.txt"
  grep -Fx Payload/Runner.app/Runner "$RUNNER_TEMP/entries.txt"
fi
(cd "$out" && shasum -a 256 "$name" | tee "$name.sha256" && shasum -a 256 -c "$name.sha256")
