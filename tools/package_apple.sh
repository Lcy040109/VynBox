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
  echo "[package_apple] staging macOS cores..."
  python3 -u tools/stage_macos_cores.py "$app" "$CPU"
  echo "[package_apple] ad-hoc signing..."
  codesign --force --sign - "$app/Contents/MacOS/VynBoxCore"
  codesign --force --sign - --entitlements macos/Runner/Release.entitlements "$app"
  codesign --verify --deep --strict --verbose=2 "$app"
  codesign -dv --verbose=4 "$app" 2>&1 | grep -i adhoc
  ln -s /Applications "$stage/Applications"
  echo "[package_apple] creating DMG $name..."
  hdiutil create -volname VynBox -srcfolder "$stage" -format UDZO "$out/$name" </dev/null
  echo "[package_apple] verifying DMG..."
  hdiutil verify "$out/$name" </dev/null
  echo "[package_apple] attaching DMG..."
  hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$mount" "$out/$name" </dev/null
  trap 'hdiutil detach "$mount" -quiet || hdiutil detach "$mount" -force -quiet || true' EXIT
  app="$RUNNER_TEMP/installed/VynBox.app"
  echo "[package_apple] copying app from mounted DMG..."
  ditto "$mount/VynBox.app" "$app"
  echo "[package_apple] verifying copied signature and cores..."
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
print('Mach-O files verified',count,arch,flush=True)
PY
  # Smoke check the copied release on a clean, disposable runner with no profiles.
  echo "[package_apple] running 12s startup smoke check..."
  python3 - "$app/Contents/MacOS/VynBox" <<'PY'
import os, signal, subprocess, sys, time
proc = subprocess.Popen(
    [sys.argv[1]],
    stdin=subprocess.DEVNULL,
    stdout=subprocess.DEVNULL,
    stderr=subprocess.DEVNULL,
    start_new_session=True,
)
try:
    time.sleep(12)
    if proc.poll() is not None:
        raise SystemExit('Application quit during startup')
    print('Copied app remained running for 12s', flush=True)
finally:
    if proc.poll() is None:
        try:
            os.killpg(proc.pid, signal.SIGTERM)
        except ProcessLookupError:
            pass
        try:
            proc.wait(timeout=8)
        except subprocess.TimeoutExpired:
            try:
                os.killpg(proc.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
            proc.wait(timeout=8)
PY
  echo "[package_apple] done smoke check, detaching..."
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
