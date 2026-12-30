#!/usr/bin/env node
/**
 * Generates VynBox's static release manifest (`_site/updates/latest.json`)
 * deployed alongside GitHub Pages so the website Download Center stays
 * auto-synced with GitHub Releases without hitting unauthenticated API limits.
 */
import { mkdirSync, writeFileSync } from 'node:fs'
import { dirname, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'

export const DEFAULT_REPOSITORY = 'Lcy040109/VynBox'
export const SCHEMA_VERSION = 1

export function classifyVynBoxAsset(name) {
  const n = String(name || '').trim()
  if (n === 'SHA256SUMS.txt') return 'sha256sums'
  if (/^VynBox-Android-v[\d.]+-arm64-v8a\.apk$/i.test(n)) return 'android-arm64-apk'
  if (/^VynBox-Windows-v[\d.]+-x64\.exe$/i.test(n)) return 'windows-exe'
  if (/^VynBox-Windows-v[\d.]+-x64-Portable\.zip$/i.test(n)) return 'windows-portable'
  if (/^VynBox-Windows-v[\d.]+-x64-Optional-Cores\.zip$/i.test(n)) return 'windows-cores'
  if (/^VynBox-macOS-v[\d.]+-arm64\.dmg$/i.test(n)) return 'macos-arm64-dmg'
  if (/^VynBox-macOS-v[\d.]+-x64\.dmg$/i.test(n)) return 'macos-x64-dmg'
  if (/^VynBox-iOS-iPadOS-v[\d.]+-unsigned\.ipa$/i.test(n)) return 'ios-unsigned-ipa'
  if (/^VynBox-OpenWrt-24\.10-v[\d.]+-aarch64_cortex-a53\.ipk$/i.test(n)) return 'openwrt-2410-a53-ipk'
  if (/^VynBox-OpenWrt-24\.10-v[\d.]+-aarch64_generic\.ipk$/i.test(n)) return 'openwrt-2410-arm64-ipk'
  if (/^VynBox-OpenWrt-24\.10-v[\d.]+-x86_64\.ipk$/i.test(n)) return 'openwrt-2410-x86-ipk'
  if (/^vynbox-core-concord-OpenWrt-24\.10-v[\d.]+-aarch64_cortex-a53\.ipk$/i.test(n)) return 'concord-2410-a53-ipk'
  if (/^vynbox-core-concord-OpenWrt-24\.10-v[\d.]+-aarch64_generic\.ipk$/i.test(n)) return 'concord-2410-arm64-ipk'
  if (/^vynbox-core-concord-OpenWrt-24\.10-v[\d.]+-x86_64\.ipk$/i.test(n)) return 'concord-2410-x86-ipk'
  if (/^VynBox-OpenWrt-25\.12-v[\d.]+-aarch64_cortex-a53\.apk$/i.test(n)) return 'openwrt-2512-a53-apk'
  if (/^VynBox-OpenWrt-25\.12-v[\d.]+-aarch64_generic\.apk$/i.test(n)) return 'openwrt-2512-arm64-apk'
  if (/^VynBox-OpenWrt-25\.12-v[\d.]+-x86_64\.apk$/i.test(n)) return 'openwrt-2512-x86-apk'
  if (/^vynbox-core-concord-OpenWrt-25\.12-v[\d.]+-aarch64_cortex-a53\.apk$/i.test(n)) return 'concord-2512-a53-apk'
  if (/^vynbox-core-concord-OpenWrt-25\.12-v[\d.]+-aarch64_generic\.apk$/i.test(n)) return 'concord-2512-arm64-apk'
  if (/^vynbox-core-concord-OpenWrt-25\.12-v[\d.]+-x86_64\.apk$/i.test(n)) return 'concord-2512-x86-apk'
  return ''
}

export function summarizeReleaseNotes(body, maxLen = 420) {
  const raw = String(body || '').replace(/\r\n/g, '\n').trim()
  if (!raw) return ''
  const lines = raw
    .split('\n')
    .map((line) => line.replace(/^#{1,6}\s*/, '').replace(/^[-*]\s+/, '• ').trim())
    .filter((line) => line && !line.startsWith('|') && !line.startsWith('```') && !/^sha256/i.test(line))
  const joined = lines.slice(0, 6).join('\n').trim()
  if (joined.length <= maxLen) return joined
  return `${joined.slice(0, maxLen - 1).trimEnd()}…`
}

export function buildFeedFromRelease(release, repository = DEFAULT_REPOSITORY) {
  if (!release || release.draft || release.prerelease || !Array.isArray(release.assets)) {
    throw new Error('Expected a published stable GitHub release with assets')
  }
  const tag = String(release.tag_name || '').trim()
  const releaseName = String(release.name || tag).trim()
  const releaseNotes = summarizeReleaseNotes(release.body)
  const prefix = `https://github.com/${repository}/releases/download/`
  const packages = {}
  for (const a of release.assets) {
    if (a.state && a.state !== 'uploaded') continue
    const key = classifyVynBoxAsset(a.name)
    if (!key) continue
    const url = typeof a.browser_download_url === 'string' && a.browser_download_url.startsWith(prefix)
      ? a.browser_download_url
      : `${prefix}${tag}/${a.name}`
    packages[key] = {
      name: a.name,
      downloadUrl: url,
      size: Number(a.size || 0),
      sizeMb: a.size ? (Number(a.size) / 1048576).toFixed(1) : '',
      digest: typeof a.digest === 'string' ? a.digest : ''
    }
  }
  return {
    schemaVersion: SCHEMA_VERSION,
    repository,
    generatedAt: new Date().toISOString(),
    tag,
    releaseName,
    releaseNotes,
    publishedAt: String(release.published_at || '').slice(0, 10),
    htmlUrl: release.html_url || `https://github.com/${repository}/releases/tag/${tag}`,
    assetCount: Object.keys(packages).length,
    packages
  }
}

async function main() {
  const outPath = resolve(process.argv[2] || '_site/updates/latest.json')
  const repo = process.env.GITHUB_REPOSITORY || DEFAULT_REPOSITORY
  const headers = {
    Accept: 'application/vnd.github+json',
    'User-Agent': 'VynBox-Site-Feed-Generator'
  }
  if (process.env.GITHUB_TOKEN) {
    headers.Authorization = `Bearer ${process.env.GITHUB_TOKEN}`
  }

  const res = await fetch(`https://api.github.com/repos/${repo}/releases/latest`, { headers })
  if (!res.ok) {
    throw new Error(`Failed to fetch latest release for ${repo}: HTTP ${res.status}`)
  }
  const release = await res.json()
  const feed = buildFeedFromRelease(release, repo)
  mkdirSync(dirname(outPath), { recursive: true })
  writeFileSync(outPath, `${JSON.stringify(feed, null, 2)}\n`, 'utf8')
  console.log(`Generated ${outPath}: tag=${feed.tag}, assets=${feed.assetCount}`)
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  main().catch((err) => {
    console.error(err)
    process.exit(1)
  })
}
