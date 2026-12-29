export const REPOSITORY = 'Lcy040109/VynBox'
const DOWNLOAD_PREFIX = `https://github.com/${REPOSITORY}/releases/download/`
const TAG_RE = /^v\d+\.\d+\.\d+$/

export function detectPlatform({ userAgentData, userAgent = '', platform = '', maxTouchPoints = 0 }) {
  const os = userAgentData?.platform || platform
  if (/iPhone|iPad|iPod/i.test(userAgent) || (/^Mac/i.test(os) && maxTouchPoints > 1)) return 'ios'
  if (/Android/i.test(os) || /Android/i.test(userAgent)) return 'android'
  if (/^Win/i.test(os) || /Windows NT/i.test(userAgent)) return 'windows'
  if (/^Mac/i.test(os) || /Macintosh/i.test(userAgent)) return 'macos'
  return null
}

export function primaryPackageFor(platform) {
  if (platform === 'windows') return 'windows-exe'
  if (platform === 'android') return 'android-arm64-apk'
  if (platform === 'macos') return 'macos-arm64-dmg'
  if (platform === 'ios') return 'ios-unsigned-ipa'
  return null
}

export function isTrustedUrl(url) {
  return typeof url === 'string' && url.startsWith(DOWNLOAD_PREFIX) && !url.includes('..')
}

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

function applyPackageMap(pkgMap, links) {
  let matched = 0
  for (const link of links) {
    const key = link.dataset.package
    const entry = pkgMap[key]
    if (entry && isTrustedUrl(entry.downloadUrl)) {
      link.href = entry.downloadUrl
      link.title = `${entry.name}${entry.sizeMb ? ` (${entry.sizeMb} MB)` : ''}`
      matched++
    }
  }
  return matched
}

/**
 * Fetches latest release metadata:
 * 1) Same-origin static `./updates/latest.json` built by GitHub Actions (zero rate limits).
 * 2) Falls back to live GitHub Releases API when previewed locally.
 * 3) Preserves baked verified v2.0.0 URLs if offline.
 */
export async function syncLatestRelease(links) {
  // 1. Static feed deployed alongside GitHub Pages
  try {
    const ctrl = new AbortController()
    const timer = setTimeout(() => ctrl.abort(), 2200)
    try {
      const res = await fetch('./updates/latest.json', { signal: ctrl.signal, credentials: 'omit' })
      if (res.ok) {
        const feed = await res.json()
        if (feed && feed.schemaVersion === 1 && feed.packages) {
          applyPackageMap(feed.packages, links)
          return {
            tag: feed.tag || 'v2.0.0',
            publishedAt: feed.publishedAt || '',
            htmlUrl: feed.htmlUrl || `https://github.com/${REPOSITORY}/releases/latest`,
            source: 'static-feed'
          }
        }
      }
    } finally {
      clearTimeout(timer)
    }
  } catch {
    // Fallback to live GitHub Releases API
  }

  // 2. Live GitHub Releases API fallback
  try {
    const ctrl = new AbortController()
    const timer = setTimeout(() => ctrl.abort(), 3000)
    try {
      const res = await fetch(`https://api.github.com/repos/${REPOSITORY}/releases/latest`, {
        signal: ctrl.signal,
        credentials: 'omit',
        referrerPolicy: 'no-referrer'
      })
      if (res.ok) {
        const rel = await res.json()
        if (rel && !rel.draft && !rel.prerelease && TAG_RE.test(rel.tag_name) && Array.isArray(rel.assets)) {
          const pkgMap = {}
          for (const a of rel.assets) {
            const key = classifyVynBoxAsset(a.name)
            if (!key) continue
            const url = isTrustedUrl(a.browser_download_url)
              ? a.browser_download_url
              : `${DOWNLOAD_PREFIX}${rel.tag_name}/${a.name}`
            pkgMap[key] = {
              name: a.name,
              downloadUrl: url,
              sizeMb: a.size ? (a.size / 1048576).toFixed(1) : ''
            }
          }
          applyPackageMap(pkgMap, links)
          return {
            tag: rel.tag_name,
            publishedAt: (rel.published_at || '').slice(0, 10),
            htmlUrl: rel.html_url || `https://github.com/${REPOSITORY}/releases/tag/${rel.tag_name}`,
            source: 'github-api'
          }
        }
      }
    } finally {
      clearTimeout(timer)
    }
  } catch {
    // Keep baked v2.0.0 URLs
  }

  return {
    tag: 'v2.0.0',
    publishedAt: '2026-12-29',
    htmlUrl: `https://github.com/${REPOSITORY}/releases/tag/v2.0.0`,
    source: 'baked'
  }
}
