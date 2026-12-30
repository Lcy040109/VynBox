import test from 'node:test'
import assert from 'node:assert/strict'
import { buildFeedFromRelease, classifyVynBoxAsset } from './generate_vynbox_feed.mjs'

test('classifyVynBoxAsset distinguishes Android APK, OpenWrt 25.12 APK, and OpenWrt 24.10 IPK', () => {
  assert.equal(classifyVynBoxAsset('VynBox-Android-v2.0.0-arm64-v8a.apk'), 'android-arm64-apk')
  assert.equal(classifyVynBoxAsset('VynBox-OpenWrt-25.12-v2.0.0-aarch64_cortex-a53.apk'), 'openwrt-2512-a53-apk')
  assert.equal(classifyVynBoxAsset('VynBox-OpenWrt-24.10-v2.0.0-aarch64_cortex-a53.ipk'), 'openwrt-2410-a53-ipk')
  assert.equal(classifyVynBoxAsset('vynbox-core-concord-OpenWrt-25.12-v0.1.1.3-aarch64_cortex-a53.apk'), 'concord-2512-a53-apk')
  assert.equal(classifyVynBoxAsset('VynBox-Windows-v2.0.0-x64.exe'), 'windows-exe')
  assert.equal(classifyVynBoxAsset('VynBox-macOS-v2.0.0-arm64.dmg'), 'macos-arm64-dmg')
  assert.equal(classifyVynBoxAsset('VynBox-iOS-iPadOS-v2.0.0-unsigned.ipa'), 'ios-unsigned-ipa')
  assert.equal(classifyVynBoxAsset('SHA256SUMS.txt'), 'sha256sums')
  assert.equal(classifyVynBoxAsset('random-file.txt'), '')
})

test('buildFeedFromRelease maps published assets cleanly', () => {
  const feed = buildFeedFromRelease({
    tag_name: 'v2.0.0',
    name: 'VynBox v2.0.0',
    body: '## Highlights\n- All-platform in-app update prompt\n- Five-core stability',
    draft: false,
    prerelease: false,
    published_at: '2026-12-29T13:05:09Z',
    html_url: 'https://github.com/Lcy040109/VynBox/releases/tag/v2.0.0',
    assets: [
      {
        name: 'VynBox-Android-v2.0.0-arm64-v8a.apk',
        size: 128501389,
        state: 'uploaded',
        browser_download_url: 'https://github.com/Lcy040109/VynBox/releases/download/v2.0.0/VynBox-Android-v2.0.0-arm64-v8a.apk'
      },
      {
        name: 'VynBox-OpenWrt-25.12-v2.0.0-aarch64_cortex-a53.apk',
        size: 21724015,
        state: 'uploaded',
        browser_download_url: 'https://github.com/Lcy040109/VynBox/releases/download/v2.0.0/VynBox-OpenWrt-25.12-v2.0.0-aarch64_cortex-a53.apk'
      }
    ]
  })
  assert.equal(feed.schemaVersion, 1)
  assert.equal(feed.tag, 'v2.0.0')
  assert.equal(feed.releaseName, 'VynBox v2.0.0')
  assert.match(feed.releaseNotes, /All-platform in-app update prompt/)
  assert.equal(feed.assetCount, 2)
  assert.equal(feed.packages['android-arm64-apk'].name, 'VynBox-Android-v2.0.0-arm64-v8a.apk')
  assert.equal(feed.packages['openwrt-2512-a53-apk'].name, 'VynBox-OpenWrt-25.12-v2.0.0-aarch64_cortex-a53.apk')
})
