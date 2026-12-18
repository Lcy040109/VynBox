(() => {
  'use strict';

  const SCHEMA = 'vynbox.theme.v1';
  const STORAGE_THEME = 'vynbox.openwrt.theme.v1';
  const STORAGE_TOKEN = 'vynbox.openwrt.token';
  const FORBIDDEN_KEYS = [
    'password', 'secret', 'token', 'uuid', 'privatekey',
    'subscription', 'script', 'javascript', 'html'
  ];

  const PRESETS = [
    { id: 'vynbox-classic', name: 'VynBox Classic', nameZh: 'VynBox 经典', appearance: 'system', primaryColor: '#1F6FEB', accentColor: '#0EA5E9', cardRadius: 24, cardOpacity: 1.0, cardShadow: true, cardGap: 14, density: 'standard', animationsEnabled: true, animationScale: 1.0, glassEffect: false },
    { id: 'vynbox-minimal', name: 'VynBox Minimal', nameZh: 'VynBox 极简', appearance: 'light', primaryColor: '#18181B', accentColor: '#52525B', cardRadius: 18, cardOpacity: 1.0, cardShadow: false, cardGap: 12, density: 'compact', animationsEnabled: true, animationScale: 1.0, glassEffect: false },
    { id: 'vynbox-pure-black', name: 'VynBox Pure Black', nameZh: 'VynBox 纯黑', appearance: 'pure-black', primaryColor: '#60A5FA', accentColor: '#38BDF8', cardRadius: 22, cardOpacity: 1.0, cardShadow: false, cardGap: 14, density: 'standard', animationsEnabled: true, animationScale: 1.0, glassEffect: false },
    { id: 'vynbox-glass', name: 'VynBox Glass', nameZh: 'VynBox 玻璃', appearance: 'system', primaryColor: '#4F46E5', accentColor: '#06B6D4', cardRadius: 24, cardOpacity: 0.82, cardShadow: true, cardGap: 16, density: 'standard', animationsEnabled: true, animationScale: 1.0, glassEffect: true },
    { id: 'vynbox-tech', name: 'VynBox Tech', nameZh: 'VynBox 科技', appearance: 'dark', primaryColor: '#00B8A9', accentColor: '#22D3EE', cardRadius: 20, cardOpacity: 0.96, cardShadow: true, cardGap: 14, density: 'standard', animationsEnabled: true, animationScale: 1.0, glassEffect: false },
    { id: 'vynbox-fresh', name: 'VynBox Fresh', nameZh: 'VynBox 清新', appearance: 'light', primaryColor: '#0F9D8A', accentColor: '#34D399', cardRadius: 24, cardOpacity: 1.0, cardShadow: true, cardGap: 14, density: 'standard', animationsEnabled: true, animationScale: 1.0, glassEffect: false },
    { id: 'classic-bettbox', name: 'Classic Layout', nameZh: '经典布局', appearance: 'system', primaryColor: '#6750A4', accentColor: '#625B71', cardRadius: 24, cardOpacity: 1.0, cardShadow: true, cardGap: 14, density: 'standard', animationsEnabled: true, animationScale: 1.0, glassEffect: false }
  ];

  const MATRIX_ROWS = [
    { cat: 'protocols', name: 'SOCKS5 / HTTP / SS / VMess / VLESS / Trojan', cells: ['支持', '变体支持', '支持', '支持（HTTP 拒 TLS 降级）', '实验待测'] },
    { cat: 'protocols', name: 'Hysteria2 / TUIC', cells: ['支持', '变体支持', '支持', '不支持（显式告警）', '实验待测'] },
    { cat: 'protocols', name: 'WireGuard / AnyTLS / SSH', cells: ['支持', '变体支持', '原生 JSON', 'WireGuard 原生 JSON', '实验待测'] },
    { cat: 'transport', name: 'TLS / uTLS / REALITY', cells: ['支持', '变体支持', '支持（防证书固定误转）', '支持（防证书固定误转）', '实验待测'] },
    { cat: 'transport', name: 'XHTTP (SplitHTTP)', cells: ['待实测', '待实测', '不支持', '支持（统一+原生）', '不支持'] },
    { cat: 'routing',   name: 'Smart 策略组 (LightGBM)', cells: ['不支持（预检拦截）', '独有支持', '不支持', '不支持', '不支持'] },
    { cat: 'routing',   name: 'REJECT 防泄漏门禁与规则集', cells: ['完整支持', '同步缓存 + 门控暂停', '防 REJECT 漏直连', '防 REJECT 漏直连', '实验待测'] },
    { cat: 'platform',  name: 'OpenWrt / Android / Windows', cells: ['全平台（含 OpenWrt）', 'Win + Android 16KB', 'Win + Android 4KB', 'Win + Android 16KB', '阶段六只读'] }
  ];

  const CORE_CARDS = [
    { id: 'mihomo', name: 'Mihomo', ver: 'v1.19.35', license: 'GPL-3.0', role: '默认主力稳定内核（OpenWrt / Android / Windows）', tag: '默认内置', tone: 'ok' },
    { id: 'mihomo-smart', name: 'Mihomo Smart', ver: 'alpha-smart-1348c4d', license: 'GPL-3.0', role: 'Mihomo 衍生变体，原生支持 LightGBM 智能策略组', tag: '衍生变体', tone: 'info' },
    { id: 'sing-box', name: 'sing-box', ver: 'v1.14.9', license: 'GPL-3.0-or-later', role: '现代化多协议内核，支持统一转换与原生 JSON', tag: '可选内核', tone: 'ok' },
    { id: 'xray', name: 'Xray-core', ver: 'v26.11.9', license: 'MPL-2.0', role: 'VLESS / REALITY / XHTTP 专业协议内核', tag: '可选内核', tone: 'ok' },
    { id: 'concord', name: 'Concord', ver: 'v0.1.0+3', license: 'GPL-3.0-or-later', role: 'Rust 实验内核，阶段六验证前保持只读锁定', tag: '实验·只读', tone: 'exp' }
  ];

  const state = {
    view: 'dashboard',
    status: null,
    logs: [],
    logPage: 0,
    logPageSize: 40,
    matrixCat: 'all',
    theme: loadTheme(),
    pollTimer: null
  };

  const $ = (id) => document.getElementById(id);

  function showToast(text) {
    const el = $('vxToast');
    el.textContent = text;
    el.classList.add('show');
    clearTimeout(el._t);
    el._t = setTimeout(() => el.classList.remove('show'), 2600);
  }

  function isHexColor(v) {
    return typeof v === 'string' && /^#[0-9a-fA-F]{6}$/.test(v.trim());
  }

  function clamp(num, lo, hi, fallback) {
    if (typeof num !== 'number' || Number.isNaN(num) || !Number.isFinite(num)) return fallback;
    return Math.min(hi, Math.max(lo, num));
  }

  function loadTheme() {
    try {
      const raw = localStorage.getItem(STORAGE_THEME);
      if (raw) {
        const res = validateThemeJson(raw);
        if (res.ok) return res.theme;
      }
    } catch (_) {}
    return { ...PRESETS[0] };
  }

  function saveTheme(theme) {
    state.theme = { ...theme };
    applyTheme(state.theme);
    try {
      localStorage.setItem(STORAGE_THEME, JSON.stringify({ schema: SCHEMA, ...state.theme }));
    } catch (_) {}
    renderPersonalization();
  }

  function applyTheme(t) {
    const root = document.documentElement;
    root.dataset.appearance = t.appearance || 'system';
    root.dataset.density = t.density || 'standard';
    root.dataset.shadow = String(t.cardShadow !== false);
    root.dataset.animations = String(t.animationsEnabled !== false);
    root.dataset.glass = String(t.glassEffect === true);
    root.style.setProperty('--vx-primary', isHexColor(t.primaryColor) ? t.primaryColor : '#1F6FEB');
    root.style.setProperty('--vx-accent', isHexColor(t.accentColor) ? t.accentColor : '#0EA5E9');
    root.style.setProperty('--vx-radius-card', clamp(t.cardRadius, 8, 32, 24) + 'px');
    root.style.setProperty('--vx-card-opacity', String(clamp(t.cardOpacity, 0.55, 1.0, 1.0)));
    root.style.setProperty('--vx-card-gap', clamp(t.cardGap, 8, 24, 14) + 'px');
  }

  function validateThemeJson(raw) {
    if (typeof raw !== 'string' || raw.trim() === '') {
      return { ok: false, error: '主题 JSON 不能为空' };
    }
    if (raw.length > 65536) {
      return { ok: false, error: '主题文件超出 64 KiB 安全限制' };
    }
    let obj;
    try {
      obj = JSON.parse(raw);
    } catch (_) {
      return { ok: false, error: 'JSON 语法无效' };
    }
    if (!obj || typeof obj !== 'object' || Array.isArray(obj)) {
      return { ok: false, error: '主题根结构必须为 JSON 对象' };
    }
    for (const k of Object.keys(obj)) {
      const low = k.toLowerCase();
      if (FORBIDDEN_KEYS.some((f) => low.includes(f))) {
        return { ok: false, error: '拒绝导入包含敏感或脚本字段的主题: ' + k };
      }
    }
    if (obj.schema !== SCHEMA) {
      return { ok: false, error: '不支持的主题协议版本，需要 ' + SCHEMA };
    }
    const appearances = ['system', 'light', 'dark', 'pure-black'];
    const densities = ['standard', 'compact', 'low-resource'];
    return {
      ok: true,
      theme: {
        id: String(obj.id || 'custom').replace(/[^a-zA-Z0-9_-]/g, '-').slice(0, 48),
        name: String(obj.name || 'Custom Theme').replace(/[<>]/g, '').slice(0, 48),
        nameZh: String(obj.nameZh || obj.name || '自定义主题').replace(/[<>]/g, '').slice(0, 48),
        appearance: appearances.includes(obj.appearance) ? obj.appearance : 'system',
        primaryColor: isHexColor(obj.primaryColor) ? obj.primaryColor.toUpperCase() : '#1F6FEB',
        accentColor: isHexColor(obj.accentColor) ? obj.accentColor.toUpperCase() : '#0EA5E9',
        cardRadius: clamp(obj.cardRadius, 8, 32, 24),
        cardOpacity: clamp(obj.cardOpacity, 0.55, 1.0, 1.0),
        cardShadow: typeof obj.cardShadow === 'boolean' ? obj.cardShadow : true,
        cardGap: clamp(obj.cardGap, 8, 24, 14),
        density: densities.includes(obj.density) ? obj.density : 'standard',
        animationsEnabled: typeof obj.animationsEnabled === 'boolean' ? obj.animationsEnabled : true,
        animationScale: clamp(obj.animationScale, 0.5, 2.0, 1.0),
        glassEffect: typeof obj.glassEffect === 'boolean' ? obj.glassEffect : false
      }
    };
  }

  function authHeaders() {
    const tok = ($('vxToken').value || '').trim();
    const h = { 'Content-Type': 'application/json' };
    if (tok) h.Authorization = 'Bearer ' + tok;
    return h;
  }

  async function api(path, opts = {}) {
    const res = await fetch(path, { ...opts, headers: authHeaders() });
    const data = await res.json().catch(() => ({ error: res.statusText }));
    if (!res.ok) throw new Error(data.error || ('HTTP ' + res.status));
    return data;
  }

  function formatUptime(iso) {
    if (!iso) return '00:00:00';
    const ms = Date.now() - Date.parse(iso);
    if (!Number.isFinite(ms) || ms < 0) return '00:00:00';
    const sec = Math.floor(ms / 1000);
    const h = String(Math.min(999, Math.floor(sec / 3600))).padStart(2, '0');
    const m = String(Math.floor((sec % 3600) / 60)).padStart(2, '0');
    const s = String(sec % 60).padStart(2, '0');
    return `${h}:${m}:${s}`;
  }

  function renderStatus(s) {
    state.status = s;
    const pill = $('dashRunPill');
    pill.textContent = s.running ? `运行中 · PID ${s.pid}` : '已停止';
    pill.className = 'vx-pill ' + (s.running ? 'ok' : 'err');
    $('dashUptime').textContent = s.running ? formatUptime(s.started_at) : '待机就绪';
    $('dashCoreName').textContent = s.core_type || '-';
    $('dashCorePath').textContent = s.binary_path || '-';
    $('dashCoreHash').textContent = s.binary_sha256 ? ('SHA-256: ' + s.binary_sha256.slice(0, 16) + '…') : '未检测到内核二进制文件';
    $('dashCfgPath').textContent = s.config_path || '-';
    $('dashBackupBadge').textContent = s.has_backup ? '存在可回滚备份' : '尚无历史备份';
    $('dashBackupBadge').className = 'vx-pill ' + (s.has_backup ? 'ok' : 'warn');
    $('dashLastErr').textContent = s.last_error || '运行正常，无近期错误';
    $('btnStart').disabled = Boolean(s.running);
    $('btnStop').disabled = !s.running;
    renderCoreCards();
  }

  function renderLogs() {
    const total = state.logs.length;
    const pages = Math.max(1, Math.ceil(total / state.logPageSize));
    state.logPage = Math.min(state.logPage, pages - 1);
    const start = state.logPage * state.logPageSize;
    const slice = state.logs.slice(start, start + state.logPageSize);
    $('logOutput').textContent = slice.length ? slice.join('\n') : '（暂无运行日志）';
    $('logPageInfo').textContent = `第 ${state.logPage + 1} / ${pages} 页 · 共 ${total} 条`;
    $('btnLogPrev').disabled = state.logPage <= 0;
    $('btnLogNext').disabled = state.logPage >= pages - 1;
  }

  function renderCoreCards() {
    const wrap = $('coreListWrap');
    wrap.textContent = '';
    const active = state.status ? state.status.core_type : '';
    for (const c of CORE_CARDS) {
      const item = document.createElement('div');
      item.className = 'vx-list-item';

      const body = document.createElement('div');
      body.className = 'vx-list-body';

      const title = document.createElement('div');
      title.className = 'vx-list-title';
      title.textContent = `${c.name} · ${c.ver}`;

      const sub = document.createElement('div');
      sub.className = 'vx-list-sub';
      sub.textContent = `${c.license} · ${c.role}`;

      body.append(title, sub);

      const badge = document.createElement('span');
      const isActive = active && active === c.id;
      badge.className = 'vx-pill ' + (isActive ? 'ok' : c.tone);
      badge.textContent = isActive ? '当前守护内核' : c.tag;

      item.append(body, badge);
      wrap.appendChild(item);
    }
  }

  function renderMatrix() {
    const wrap = $('matrixListWrap');
    wrap.textContent = '';
    const coreNames = ['Mihomo', 'Smart', 'sing-box', 'Xray', 'Concord'];
    const filtered = state.matrixCat === 'all'
      ? MATRIX_ROWS
      : MATRIX_ROWS.filter((r) => r.cat === state.matrixCat);

    for (const row of filtered) {
      const item = document.createElement('div');
      item.className = 'vx-list-item';

      const body = document.createElement('div');
      body.className = 'vx-list-body';

      const title = document.createElement('div');
      title.className = 'vx-list-title';
      title.textContent = row.name;

      const chips = document.createElement('div');
      chips.className = 'vx-row';
      chips.style.marginTop = '6px';

      row.cells.forEach((txt, i) => {
        const pill = document.createElement('span');
        let cls = 'info';
        if (txt.startsWith('支持') || txt.startsWith('独有') || txt.startsWith('完整') || txt.startsWith('全平台')) cls = 'ok';
        else if (txt.startsWith('不支持')) cls = 'err';
        else if (txt.includes('实验') || txt.includes('待测') || txt.includes('阶段六')) cls = 'exp';
        else if (txt.includes('原生') || txt.includes('防') || txt.includes('4KB') || txt.includes('待实测')) cls = 'warn';
        pill.className = 'vx-pill ' + cls;
        pill.textContent = `${coreNames[i]}: ${txt}`;
        chips.appendChild(pill);
      });

      body.append(title, chips);
      item.appendChild(body);
      wrap.appendChild(item);
    }
  }

  function renderPersonalization() {
    const grid = $('presetGrid');
    grid.textContent = '';
    for (const p of PRESETS) {
      const btn = document.createElement('button');
      btn.type = 'button';
      btn.className = 'vx-preset-card' + (state.theme.id === p.id ? ' active' : '');
      btn.addEventListener('click', () => {
        saveTheme(p);
        showToast('已应用主题：' + p.nameZh);
      });

      const sw = document.createElement('div');
      sw.className = 'vx-swatch';
      sw.style.background = `linear-gradient(90deg, ${p.primaryColor}, ${p.accentColor})`;

      const title = document.createElement('div');
      title.style.fontWeight = '700';
      title.style.fontSize = '13px';
      title.textContent = p.nameZh;

      const meta = document.createElement('div');
      meta.style.fontSize = '11px';
      meta.style.color = 'var(--vx-fg-muted)';
      meta.textContent = `${p.appearance} · 圆角 ${p.cardRadius}px`;

      btn.append(sw, title, meta);
      grid.appendChild(btn);
    }

    $('selAppearance').value = state.theme.appearance;
    $('selDensity').value = state.theme.density;
    $('inpPrimary').value = state.theme.primaryColor;
    $('inpRadius').value = String(state.theme.cardRadius);
    $('lblRadius').textContent = state.theme.cardRadius + 'px';
    $('chkShadow').checked = state.theme.cardShadow;
    $('chkAnim').checked = state.theme.animationsEnabled;
    $('themeJsonArea').value = JSON.stringify({ schema: SCHEMA, ...state.theme }, null, 2);
  }

  async function refreshAll(includeConfig = false) {
    try {
      const s = await api('/api/status');
      renderStatus(s);
      const l = await api('/api/logs');
      state.logs = Array.isArray(l.logs) ? l.logs : [];
      renderLogs();
      if (includeConfig) {
        const c = await api('/api/config');
        $('cfgEditor').value = c.content || '';
      }
    } catch (err) {
      showToast('连接后端失败：' + err.message);
    }
  }

  function switchView(name) {
    state.view = name;
    document.querySelectorAll('[data-view-panel]').forEach((el) => {
      el.classList.toggle('vx-hidden', el.dataset.viewPanel !== name);
    });
    document.querySelectorAll('[data-nav]').forEach((btn) => {
      btn.classList.toggle('active', btn.dataset.nav === name);
    });
    const titles = {
      dashboard: ['仪表盘', 'VynBox OpenWrt · 实时运行状态与快捷控制'],
      cores: ['内核与能力矩阵', '四大内核与 Concord 实验边界（与桌面/手机端统一口径）'],
      config: ['配置管理', '校验后原子保存，自动备份上一可用版本'],
      logs: ['运行日志', '客户端分页渲染，降低低内存路由器渲染开销'],
      themes: ['个性化中心', '7 套官方预设与跨平台 vynbox.theme.v1 主题导入/导出'],
      more: ['OpenWrt 扩展能力', '诚实标注当前实装能力与 ClashOO rpcd 接入路线']
    };
    const [t, sub] = titles[name] || titles.dashboard;
    $('pageTitle').textContent = t;
    $('pageSub').textContent = sub;
    if (name === 'config' && !$('cfgEditor').value) {
      refreshAll(true);
    }
  }

  function schedulePolling() {
    clearInterval(state.pollTimer);
    if (document.visibilityState === 'hidden') return;
    state.pollTimer = setInterval(() => {
      if (document.visibilityState === 'visible') refreshAll(false);
    }, 5000);
  }

  function bindEvents() {
    document.querySelectorAll('[data-nav]').forEach((btn) => {
      btn.addEventListener('click', () => switchView(btn.dataset.nav));
    });

    const tokEl = $('vxToken');
    try {
      tokEl.value = sessionStorage.getItem(STORAGE_TOKEN) || '';
    } catch (_) {}
    tokEl.addEventListener('change', () => {
      try { sessionStorage.setItem(STORAGE_TOKEN, tokEl.value.trim()); } catch (_) {}
      refreshAll(true);
    });

    $('btnStart').addEventListener('click', async () => {
      try {
        renderStatus(await api('/api/core/start', { method: 'POST' }));
        showToast('代理内核已启动');
      } catch (e) { showToast('启动失败：' + e.message); }
    });

    $('btnStop').addEventListener('click', async () => {
      try {
        renderStatus(await api('/api/core/stop', { method: 'POST' }));
        showToast('代理内核已停止');
      } catch (e) { showToast('停止失败：' + e.message); }
    });

    $('btnRefresh').addEventListener('click', () => refreshAll(true));

    $('btnSaveCfg').addEventListener('click', async () => {
      try {
        await api('/api/config', {
          method: 'PUT',
          body: JSON.stringify({ content: $('cfgEditor').value })
        });
        showToast('配置已校验并保存（旧版已自动备份）');
        await refreshAll(false);
      } catch (e) { showToast('保存失败：' + e.message); }
    });

    $('btnRollbackCfg').addEventListener('click', async () => {
      try {
        await api('/api/config/rollback', { method: 'POST' });
        showToast('已回滚至上一备份配置');
        await refreshAll(true);
      } catch (e) { showToast('回滚失败：' + e.message); }
    });

    $('btnLogPrev').addEventListener('click', () => {
      if (state.logPage > 0) { state.logPage--; renderLogs(); }
    });
    $('btnLogNext').addEventListener('click', () => {
      state.logPage++; renderLogs();
    });

    document.querySelectorAll('[data-mcat]').forEach((btn) => {
      btn.addEventListener('click', () => {
        state.matrixCat = btn.dataset.mcat;
        document.querySelectorAll('[data-mcat]').forEach((b) =>
          b.classList.toggle('active', b === btn)
        );
        renderMatrix();
      });
    });

    $('selAppearance').addEventListener('change', (e) =>
      saveTheme({ ...state.theme, id: 'custom', appearance: e.target.value })
    );
    $('selDensity').addEventListener('change', (e) =>
      saveTheme({ ...state.theme, id: 'custom', density: e.target.value })
    );
    $('inpPrimary').addEventListener('input', (e) =>
      saveTheme({ ...state.theme, id: 'custom', primaryColor: e.target.value.toUpperCase() })
    );
    $('inpRadius').addEventListener('input', (e) =>
      saveTheme({ ...state.theme, id: 'custom', cardRadius: Number(e.target.value) })
    );
    $('chkShadow').addEventListener('change', (e) =>
      saveTheme({ ...state.theme, id: 'custom', cardShadow: e.target.checked })
    );
    $('chkAnim').addEventListener('change', (e) =>
      saveTheme({ ...state.theme, id: 'custom', animationsEnabled: e.target.checked })
    );

    $('btnImportTheme').addEventListener('click', () => {
      const res = validateThemeJson($('themeJsonArea').value);
      if (!res.ok) {
        showToast(res.error);
        return;
      }
      saveTheme(res.theme);
      showToast('主题 JSON 校验通过并已生效');
    });

    $('btnResetTheme').addEventListener('click', () => {
      saveTheme(PRESETS[0]);
      showToast('已恢复默认主题（VynBox 经典）');
    });

    document.addEventListener('visibilitychange', schedulePolling);
  }

  applyTheme(state.theme);
  renderCoreCards();
  renderMatrix();
  renderPersonalization();
  bindEvents();
  switchView('dashboard');
  refreshAll(true);
  schedulePolling();
})();
