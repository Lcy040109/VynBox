import { ACKNOWLEDGEMENTS, CORES, HIGHLIGHTS, PALETTES, PROTOCOLS, RELEASES } from './data.js'
import { initShowcaseAndGuide } from './showcase-guide.js'
import { detectPlatform, primaryPackageFor, syncLatestRelease } from './downloads.js'

const I18N = {
  zh: {
    pageTitle: 'VynBox（灵枢）— 跨平台五内核网络代理客户端',
    navCores: '五大内核',
    navGallery: '界面实拍',
    navHighlights: '核心特性',
    navProtocols: '协议支持',
    navDocs: '使用文档',
    navDownload: '下载中心',
    platformDesktop: '桌面端',
    platformAndroid: 'Android',
    accentTitle: '强调色',
    themeLight: '浅色',
    themeDark: '深色',
    themeOled: 'OLED',
    heroTagline: 'One Box. Multiple Cores. · 一软多核，自由连接',
    heroSubDesktop: '融合四套现代主页风格与真 OLED 纯黑主题，一套界面统一驾驭 <strong>Concord · Mihomo · Smart · sing-box · Xray-core</strong> 五大开源内核。',
    heroSubAndroid: 'Android 单 VPN 统一接管 + 16 KB 对齐进程内 <strong>libconcord.so</strong>，免 Root 随包内置五大内核与四套主页风格。',
    heroDocsBtn: '阅读使用文档',
    chooseDownload: '下载最新版本',
    dlWindows: '下载 Windows 版',
    dlAndroid: '下载 Android APK',
    dlMacos: '下载 macOS 版',
    dlIos: '下载 iOS / iPadOS IPA',
    otherPlatforms: '查看全部平台',
    coresTitle: '五大开源内核，自由切换',
    coresLead: '默认首选 Rust 内核 Concord，按需一键切换 Mihomo / Mihomo Smart / sing-box / Xray-core；所有功能依据当前内核真实能力动态呈现。',
    galleryTitle: 'v2.0 新版界面实拍',
    galleryLead: '来自 VynBox v2.0.0 客户端真实渲染界面。点击右上角主题按钮可实时预览浅色 / 深色 / OLED 纯黑效果，点击图片支持放大查看。',
    highlightsTitle: '专为真实网络场景打造',
    highlightsLead: '从多核切换、融合视觉、链式前置中转、无订阅手动节点到 OpenWrt 路由器控制台，一软打通全链路。',
    protocolsTitle: '协议与传输覆盖',
    proxy: '代理协议',
    vpn: 'VPN 与透明接管',
    transport: '传输层与安全 DNS',
    legacy: '手动节点与订阅',
    changelogTitle: '更新日志',
    clShowMore: '展开历史版本',
    clShowLess: '收起',
    dlTitle: '下载中心',
    dlLead: '自动同步 GitHub Releases 最新正式发行包。请先核对 SHA256SUMS.txt 摘要，并注意区分 Android APK、OpenWrt 25.12 APK 与 OpenWrt 24.10 IPK。',
    dlSyncedLabel: '当前最新正式版',
    dlShaTipTitle: 'SHA-256 校验与安装注意（强烈建议下载后核对）',
    dlShaTipBody: 'Android 手机仅安装 VynBox-Android 开头的 APK；OpenWrt 25.12 使用 apk-tools 格式（.apk），不可装到 Android；OpenWrt 24.10 使用 opkg 格式（.ipk）。Windows 安装包未配置商业代码签名，macOS 为临时签名，iOS IPA 需自行重签。',
    copyBtn: '复制校验命令',
    copiedBtn: '已复制',
    copyFailed: '请手动复制',
    ackLabel: '致谢与上游项目',
    docsLink: '使用文档'
  },
  en: {
    pageTitle: 'VynBox — Cross-Platform Five-Core Proxy Client',
    navCores: 'Five Cores',
    navGallery: 'Gallery',
    navHighlights: 'Features',
    navProtocols: 'Protocols',
    navDocs: 'Docs',
    navDownload: 'Download',
    platformDesktop: 'Desktop',
    platformAndroid: 'Android',
    accentTitle: 'Accent color',
    themeLight: 'Light',
    themeDark: 'Dark',
    themeOled: 'OLED',
    heroTagline: 'One Box. Multiple Cores.',
    heroSubDesktop: 'Four unified dashboard styles and true OLED pure black powering <strong>Concord · Mihomo · Smart · sing-box · Xray-core</strong> in one cross-platform client.',
    heroSubAndroid: 'Single Android VpnService + in-process 16 KB aligned <strong>libconcord.so</strong> — all five cores bundled with zero root required.',
    heroDocsBtn: 'Read Docs',
    chooseDownload: 'Download Latest',
    dlWindows: 'Download for Windows',
    dlAndroid: 'Download Android APK',
    dlMacos: 'Download for macOS',
    dlIos: 'Download iOS / iPadOS IPA',
    otherPlatforms: 'All platforms',
    coresTitle: 'Five Open-Source Cores, One Interface',
    coresLead: 'Powered by Concord (Rust) by default with instant switching to Mihomo, Mihomo Smart, sing-box, and Xray-core. UI controls adapt strictly to each core’s verified capabilities.',
    galleryTitle: 'v2.0 Real Interface Gallery',
    galleryLead: 'Real screenshots captured directly from VynBox v2.0.0. Toggle Light / Dark / OLED in the top bar or click any image to zoom.',
    highlightsTitle: 'Engineered for Real-World Networking',
    highlightsLead: 'Multi-core switching, 4 fused home styles, chained dialer-proxy relays, subscription-free manual nodes, and unified OpenWrt router packages.',
    protocolsTitle: 'Protocols & Transports',
    proxy: 'Proxy Protocols',
    vpn: 'VPN & Transparent Capture',
    transport: 'Transport & Encrypted DNS',
    legacy: 'Manual Nodes & Parsers',
    changelogTitle: 'Changelog',
    clShowMore: 'Show earlier versions',
    clShowLess: 'Show less',
    dlTitle: 'Download Center',
    dlLead: 'Auto-synced with GitHub Releases. Verify SHA256SUMS.txt before installing and distinguish Android APK from OpenWrt 25.12 APK and OpenWrt 24.10 IPK.',
    dlSyncedLabel: 'Latest Stable Release',
    dlShaTipTitle: 'SHA-256 Verification & Package Notes',
    dlShaTipBody: 'Install only VynBox-Android-*.apk on phones. OpenWrt 25.12 uses apk-tools (.apk) and is NOT for Android; OpenWrt 24.10 uses opkg (.ipk). Windows builds are unsigned, macOS DMG is ad-hoc signed, and iOS IPA requires self-signing.',
    copyBtn: 'Copy Command',
    copiedBtn: 'Copied',
    copyFailed: 'Copy manually',
    ackLabel: 'Credits',
    docsLink: 'Docs'
  }
}

function pref(key) {
  try { return localStorage.getItem(key) } catch { return null }
}
function savePref(key, val) {
  try { localStorage.setItem(key, val) } catch {}
}

const detectedPlatform = detectPlatform(navigator)
const state = {
  lang: pref('vb_site_lang') === 'en' ? 'en' : 'zh',
  theme: pref('vb_site_theme') || (window.matchMedia('(prefers-color-scheme: dark)').matches ? 'dark' : 'light'),
  accentIdx: Number(preferenceAccent()),
  platform: detectedPlatform,
  viewPlatform: detectedPlatform === 'android' ? 'android' : 'desktop',
  activeCoreId: 'concord',
  changelogExpanded: false,
  latestTag: 'v2.0.0',
  latestDate: '2026-12-29'
}

function preferenceAccent() {
  const v = Number(pref('vb_site_accent'))
  return Number.isFinite(v) && v >= 0 && v < PALETTES.length ? v : 0
}

const $ = (sel) => document.querySelector(sel)
const $$ = (sel) => Array.from(document.querySelectorAll(sel))
const t = (key) => I18N[state.lang][key]

function hexToRgb(hex) {
  const n = parseInt(hex.replace('#', ''), 16)
  return [(n >> 16) & 255, (n >> 8) & 255, n & 255]
}

function openLightbox(src, caption) {
  const dlg = $('#siteLightbox')
  if (!dlg) return
  $('#siteLightboxImg').src = src
  $('#siteLightboxImg').alt = caption || ''
  $('#siteLightboxCap').textContent = caption || ''
  dlg.showModal()
}

function applyTheme() {
  const root = document.documentElement
  const isDark = state.theme !== 'light'
  const idx = Math.max(0, Math.min(PALETTES.length - 1, state.accentIdx))
  const pal = PALETTES[idx]
  const primary = isDark ? pal.primaryDark : pal.primaryLight
  const [r, g, b] = hexToRgb(primary)
  const lum = (0.2126 * r + 0.7152 * g + 0.0722 * b) / 255

  root.dataset.theme = state.theme
  root.style.setProperty('--hb-primary', primary)
  root.style.setProperty('--hb-primary-rgb', `${r}, ${g}, ${b}`)
  root.style.setProperty('--hb-on-primary', lum > 0.56 ? '#141416' : '#FFFFFF')

  const labels = { light: t('themeLight'), dark: t('themeDark'), oled: t('themeOled') }
  $('#themeLabel').textContent = labels[state.theme]

  const suffix = isDark ? 'dark' : 'light'
  const heroImg = $('#heroPreviewImg')
  if (heroImg) heroImg.src = `./shots/landmark-${suffix}.png`
  const phL = $('#heroPhoneLeft')
  const phC = $('#heroPhoneCenter')
  const phR = $('#heroPhoneRight')
  if (phL) phL.src = `./shots/android-cores-${suffix}.png`
  if (phC) phC.src = `./shots/android-landmark-${suffix}.png`
  if (phR) phR.src = `./shots/android-spotlight-${suffix}.png`

  savePref('vb_site_theme', state.theme)
  savePref('vb_site_accent', String(idx))
  renderSwatches()
  renderShowcaseGuide(state.lang, state.theme, state.viewPlatform)
}

function renderSwatches() {
  const isDark = state.theme !== 'light'
  const grid = $('#swatchGrid')
  grid.innerHTML = ''
  PALETTES.forEach((p, idx) => {
    const btn = document.createElement('button')
    btn.type = 'button'
    btn.className = `swatch-btn${idx === state.accentIdx ? ' active' : ''}`
    btn.title = state.lang === 'zh' ? p.labelZh : p.name
    btn.setAttribute('aria-label', btn.title)
    btn.setAttribute('aria-pressed', String(idx === state.accentIdx))
    const dot = document.createElement('span')
    dot.className = 'swatch-circle'
    dot.style.background = isDark ? p.primaryDark : p.primaryLight
    btn.appendChild(dot)
    btn.addEventListener('click', () => {
      state.accentIdx = idx
      applyTheme()
      closePalette()
    })
    grid.appendChild(btn)
  })
}

function applyPlatformView() {
  const isAndroid = state.viewPlatform === 'android'
  $$('#platformSwitch button').forEach((btn) => {
    btn.setAttribute('aria-pressed', String(btn.dataset.viewPlatform === state.viewPlatform))
  })
  $('#heroSub').innerHTML = isAndroid ? t('heroSubAndroid') : t('heroSubDesktop')
  $('#heroDesktopPreview').hidden = isAndroid
  $('#heroAndroidPreview').hidden = !isAndroid
  updateHeroDownloadButton()
  renderShowcaseGuide(state.lang, state.theme, state.viewPlatform)
}

function updateHeroDownloadButton() {
  const target = state.viewPlatform === 'android' ? 'android' : state.platform
  const pkgKey = primaryPackageFor(target)
  const link = pkgKey ? $(`#download [data-package="${pkgKey}"]`) : null
  const btn = $('#heroDownload')
  const labelMap = {
    windows: 'dlWindows',
    android: 'dlAndroid',
    macos: 'dlMacos',
    ios: 'dlIos'
  }
  if (link && link.href && target && labelMap[target]) {
    btn.href = link.href
    btn.title = link.title || ''
    $('#heroDownloadLabel').textContent = `${t(labelMap[target])} (${state.latestTag})`
  } else {
    btn.href = '#download'
    btn.title = ''
    $('#heroDownloadLabel').textContent = `${t('chooseDownload')} (${state.latestTag})`
  }
}

function renderCores() {
  const isEn = state.lang === 'en'
  const tabsEl = $('#coresTabs')
  const detailEl = $('#coreDetail')
  if (!tabsEl || !detailEl) return

  const active = CORES.find((c) => c.id === state.activeCoreId) || CORES[0]
  tabsEl.innerHTML = CORES.map((c) => `
    <button type="button" class="core-tab" data-core="${c.id}" aria-pressed="${c.id === active.id}">
      <span>${c.name}</span>
      ${c.id === 'concord' ? `<span class="core-tab-badge">${isEn ? c.badgeEn : c.badgeZh}</span>` : ''}
    </button>
  `).join('')

  tabsEl.querySelectorAll('button').forEach((btn) => {
    btn.addEventListener('click', () => {
      state.activeCoreId = btn.dataset.core
      renderCores()
    })
  })

  const caps = isEn ? active.capsEn : active.capsZh
  detailEl.innerHTML = `
    <div>
      <div class="core-detail-head">
        <h3>${active.name}</h3>
        <span class="core-meta-pill hb-mono">${active.version}</span>
        <span class="core-meta-pill">${active.lang} · ${active.license}</span>
      </div>
      <p class="core-desc">${isEn ? active.descEn : active.descZh}</p>
      <div class="core-cap-tags">
        ${caps.map((cap, idx) => `<span class="core-cap-tag${idx > 2 ? ' is-muted' : ''}">${cap}</span>`).join('')}
      </div>
    </div>
    <div class="core-specs">
      ${active.specs.map((s) => `
        <div class="core-spec-row">
          <span class="core-spec-key">${isEn ? s.kEn : s.kZh}</span>
          <span class="core-spec-val hb-mono">${s.v}</span>
        </div>
      `).join('')}
      <div class="core-spec-row">
        <span class="core-spec-key">${isEn ? 'Upstream Source' : '官方开源仓库'}</span>
        <a class="core-spec-val gallery-doc-link" href="${active.repo}" target="_blank" rel="noopener">GitHub ↗</a>
      </div>
    </div>
  `
}

function renderHighlights() {
  const grid = $('#featureGrid')
  if (!grid) return
  const isEn = state.lang === 'en'
  grid.innerHTML = HIGHLIGHTS.map((h) => `
    <article class="feature-card">
      <div class="feature-icon">
        <svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="${h.icon}"/></svg>
      </div>
      <h3>${isEn ? h.titleEn : h.titleZh}</h3>
      <p>${isEn ? h.descEn : h.descZh}</p>
      <a class="feature-card-link" href="${h.doc}">${isEn ? 'Read docs →' : '查看文档说明 →'}</a>
    </article>
  `).join('')
}

const protocolIcons = {
  proxy: 'M2 12h20M12 2a10 10 0 1 0 0 20 10 10 0 1 0 0-20M12 2c-6 6-6 14 0 20 6-6 6-14 0-20Z',
  vpn: 'm12 2 8 3v6c0 5-4 9-8 11-4-2-8-6-8-11V5l8-3Zm-4 9 3 3 5-5',
  transport: 'M3 7h18l-5-5m5 15H3l5 5',
  legacy: 'M3 3h7v7H3zM14 3h7v7h-7zM3 14h7v7H3zM14 17.5h7m-3.5-3.5v7'
}

function renderProtocols() {
  const grid = $('#protocolGrid')
  const open = $$('#protocolGrid details[open]').map((row) => row.dataset.group)
  grid.replaceChildren()
  for (const [group, path] of Object.entries(protocolIcons)) {
    const items = PROTOCOLS.filter((item) => item.cat === group)
    const name = (item) => (state.lang === 'en' && item.nameEn ? item.nameEn : item.name)
    const row = document.createElement('details')
    row.dataset.group = group
    row.open = open.length ? open.includes(group) : group === 'proxy'
    row.innerHTML = `
      <summary>
        <span class="group-title">
          <svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linejoin="round" stroke-linecap="round" aria-hidden="true"><path d="${path}" /></svg>
          ${t(group)}
        </span>
        <span class="protocol-names">${items.map((p) => `<span>${name(p)}</span>`).join('')}</span>
      </summary>
      <dl>${items.map((p) => `<dt>${name(p)}</dt><dd>${p[state.lang]}</dd>`).join('')}</dl>
    `
    grid.appendChild(row)
  }
}

function renderChangelog() {
  const list = $('#changelogList')
  const open = $$('#changelogList details[open]').map((row) => row.dataset.version)
  const visible = state.changelogExpanded ? RELEASES : RELEASES.slice(0, 3)
  list.replaceChildren()

  for (const rel of visible) {
    const row = document.createElement('details')
    const notes = state.lang === 'zh' ? rel.notesZh : rel.notesEn
    const title = state.lang === 'zh' ? rel.titleZh : rel.titleEn
    row.dataset.version = rel.version
    row.open = open.length ? open.includes(rel.version) : rel.version === RELEASES[0].version
    row.innerHTML = `
      <summary>
        <span class="hb-mono">${rel.version}</span>
        <span>${title}</span>
      </summary>
      <ul>${notes.map((n) => `<li>${n}</li>`).join('')}</ul>
    `
    list.appendChild(row)
  }

  const toggle = $('#changelogToggleBtn')
  toggle.textContent = state.changelogExpanded ? t('clShowLess') : t('clShowMore')
  toggle.setAttribute('aria-expanded', String(state.changelogExpanded))
}

function renderAcknowledgements() {
  const wrap = $('#ackWrap')
  wrap.innerHTML = ''
  ACKNOWLEDGEMENTS.forEach((a) => {
    const link = document.createElement('a')
    link.href = a.url
    link.target = '_blank'
    link.rel = 'noopener'
    link.textContent = a.name
    wrap.appendChild(link)
  })
}

function applyI18n() {
  document.documentElement.lang = state.lang === 'zh' ? 'zh-CN' : 'en'
  document.title = t('pageTitle')
  $('#langToggle').textContent = state.lang === 'zh' ? 'EN' : '中文'
  $('#accentTrigger').title = t('accentTitle')
  $('#accentTrigger').setAttribute('aria-label', t('accentTitle'))
  savePref('vb_site_lang', state.lang)

  $$('[data-i18n]').forEach((el) => {
    const val = t(el.dataset.i18n)
    if (val !== undefined) el.textContent = val
  })

  applyTheme()
  applyPlatformView()
  renderCores()
  renderHighlights()
  renderProtocols()
  renderChangelog()
}

function closePalette() {
  $('#accentPopover').classList.remove('open')
  $('#accentTrigger').setAttribute('aria-expanded', 'false')
}

function initScrollReveal() {
  const targets = $$('[data-reveal]')
  if (!('IntersectionObserver' in window)) {
    targets.forEach((el) => el.classList.add('is-visible'))
    return
  }
  const io = new IntersectionObserver(
    (entries) => {
      for (const entry of entries) {
        if (entry.isIntersecting) {
          entry.target.classList.add('is-visible')
          io.unobserve(entry.target)
        }
      }
    },
    { threshold: 0.08, rootMargin: '0px 0px -30px 0px' }
  )
  targets.forEach((el) => io.observe(el))
}

function initEvents() {
  $('#accentTrigger').addEventListener('click', () => {
    const open = $('#accentPopover').classList.toggle('open')
    $('#accentTrigger').setAttribute('aria-expanded', String(open))
  })
  document.addEventListener('click', (event) => {
    if (!event.target.closest('.accent-wrap')) closePalette()
  })
  document.addEventListener('keydown', (event) => {
    if (event.key === 'Escape' && $('#accentPopover').classList.contains('open')) {
      closePalette()
      $('#accentTrigger').focus()
    }
  })

  $('#themeToggle').addEventListener('click', () => {
    const order = ['light', 'dark', 'oled']
    state.theme = order[(order.indexOf(state.theme) + 1) % order.length]
    applyTheme()
  })

  $('#langToggle').addEventListener('click', () => {
    state.lang = state.lang === 'zh' ? 'en' : 'zh'
    applyI18n()
  })

  $('#changelogToggleBtn').addEventListener('click', () => {
    state.changelogExpanded = !state.changelogExpanded
    renderChangelog()
  })

  $$('#platformSwitch button').forEach((btn) => {
    btn.addEventListener('click', () => {
      if (state.viewPlatform === btn.dataset.viewPlatform) return
      state.viewPlatform = btn.dataset.viewPlatform
      applyPlatformView()
    })
  })

  $('#copyShaCmd')?.addEventListener('click', async () => {
    const btn = $('#copyShaCmd')
    try {
      await navigator.clipboard.writeText($('#shaCmdCode').textContent)
      btn.textContent = t('copiedBtn')
    } catch {
      btn.textContent = t('copyFailed')
    }
    setTimeout(() => { btn.textContent = t('copyBtn') }, 1500)
  })

  $('#siteLightboxClose')?.addEventListener('click', () => $('#siteLightbox').close())
  $('#siteLightbox')?.addEventListener('click', (e) => {
    if (e.target === $('#siteLightbox')) $('#siteLightbox').close()
  })
}

const renderShowcaseGuide = initShowcaseAndGuide(
  (nextPlat) => {
    if (state.viewPlatform === nextPlat) return
    state.viewPlatform = nextPlat
    applyPlatformView()
  },
  openLightbox
)

renderAcknowledgements()
initEvents()
applyI18n()
initScrollReveal()

syncLatestRelease($$('[data-package]')).then((info) => {
  state.latestTag = info.tag || 'v2.0.0'
  state.latestDate = info.publishedAt || ''
  const pill = $('#heroVersionText')
  if (pill) pill.textContent = `${state.latestTag} · Latest`
  const dlTag = $('#dlVersionValue')
  if (dlTag) dlTag.textContent = `${state.latestTag}${state.latestDate ? ` (${state.latestDate})` : ''}`
  const dlLink = $('#dlReleasePageLink')
  if (dlLink && info.htmlUrl) dlLink.href = info.htmlUrl
  updateHeroDownloadButton()
})
