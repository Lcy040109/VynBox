(function () {
  'use strict';

  var PREFS = {
    theme: 'vynbox_owrt_theme',
    accent: 'vynbox_owrt_accent',
    home: 'vynbox_owrt_home_style',
    host: 'vynbox_webui_host',
    port: 'vynbox_webui_port',
    secret: 'vynbox_webui_secret'
  };

  var ACCENTS = [
    ['ocean', '#007aff', '蔚蓝'],
    ['teal', '#14b8a6', '青碧'],
    ['violet', '#7c3aed', '紫晶'],
    ['emerald', '#10b981', '翠绿'],
    ['amber', '#f59e0b', '琥珀'],
    ['slate', '#64748b', '石墨']
  ];

  var PAGE_TITLES = {
    home: '全景首页',
    proxies: '代理与节点',
    providers: '提供者管理',
    connections: '连接与日志',
    settings: '外观与系统'
  };

  var state = {
    page: 'home',
    host: '',
    port: '19090',
    secret: '',
    mode: 'rule',
    groups: [],
    activeGroup: '',
    nodeProviderMap: {},
    proxyProviders: [],
    ruleProviders: [],
    connections: [],
    maskIp: false,
    exitData: null,
    sparkUp: [],
    sparkDown: [],
    lastUp: null,
    lastDown: null,
    lastPollTs: 0
  };

  function getPref(k, def) {
    try { return localStorage.getItem(k) || def; } catch (e) { return def; }
  }
  function setPref(k, v) {
    try { localStorage.setItem(k, v); } catch (e) {}
  }

  function initApiFromUrlOrStorage() {
    var qs = new URLSearchParams(location.search || '');
    var qHost = qs.get('host');
    var qPort = qs.get('port');
    var qSecret = qs.get('secret');
    if (qHost) setPref(PREFS.host, qHost);
    if (qPort) setPref(PREFS.port, qPort);
    if (qSecret !== null) setPref(PREFS.secret, qSecret);

    state.host = getPref(PREFS.host, location.hostname || '127.0.0.1');
    state.port = getPref(PREFS.port, '19090');
    state.secret = getPref(PREFS.secret, '');
  }

  function apiBase() {
    var h = state.host || location.hostname || '127.0.0.1';
    var p = state.port || '19090';
    return 'http://' + h + ':' + p;
  }

  function apiFetch(path, opts) {
    opts = opts || {};
    var headers = Object.assign({}, opts.headers || {});
    if (state.secret) headers['Authorization'] = 'Bearer ' + state.secret;
    var ctrl = typeof AbortController !== 'undefined' ? new AbortController() : null;
    var timer = ctrl ? setTimeout(function () { ctrl.abort(); }, opts.timeout || 9000) : null;
    return fetch(apiBase() + path, {
      method: opts.method || 'GET',
      headers: headers,
      body: opts.body,
      signal: ctrl ? ctrl.signal : undefined
    }).finally(function () { if (timer) clearTimeout(timer); });
  }

  function toast(msg, kind) {
    var stack = document.getElementById('toast-stack');
    if (!stack) return;
    var el = document.createElement('div');
    el.className = 'toast' + (kind ? (' ' + kind) : '');
    el.textContent = msg;
    stack.appendChild(el);
    setTimeout(function () {
      if (el.parentNode) el.parentNode.removeChild(el);
    }, 3200);
  }

  function fmtBytes(n) {
    n = Number(n) || 0;
    if (n <= 0) return '0 B';
    var u = ['B', 'KB', 'MB', 'GB', 'TB'];
    var i = 0;
    while (n >= 1024 && i < u.length - 1) { n /= 1024; i++; }
    return (n >= 100 ? n.toFixed(0) : n.toFixed(1)) + ' ' + u[i];
  }

  function maskIp(ip) {
    var s = String(ip || '');
    if (s.indexOf('.') >= 0) {
      var p = s.split('.');
      if (p.length === 4) return p[0] + '.' + p[1] + '.*.*';
    }
    if (s.indexOf(':') >= 0) {
      var q = s.split(':');
      if (q.length >= 3) return q[0] + ':' + q[1] + ':****:****';
    }
    return '***';
  }

  function flagOf(cc) {
    var s = String(cc || '').toUpperCase();
    if (!/^[A-Z]{2}$/.test(s)) return '🌐';
    return String.fromCodePoint(127397 + s.charCodeAt(0), 127397 + s.charCodeAt(1));
  }

  function skylineSvg(cc) {
    var paths = {
      HK: 'M0,118 L0,86 L24,86 L24,52 L38,34 L52,52 L52,86 L72,86 L72,40 L94,20 L116,40 L116,86 L142,86 L142,58 L168,58 L168,86 L195,86 L195,28 L208,12 L221,28 L221,86 L252,86 L252,48 L280,48 L280,86 L310,86 L310,64 L344,64 L344,118 Z',
      JP: 'M0,118 L0,90 L38,90 L70,58 L102,90 L132,90 L152,66 L159,16 L166,66 L186,90 L225,90 L225,52 L254,52 L254,90 L290,90 L290,72 L344,72 L344,118 Z',
      SG: 'M0,118 L0,86 L34,86 L34,44 L62,44 L62,86 L88,86 L88,44 L116,44 L116,86 L142,86 L142,44 L170,44 L170,86 L205,86 L205,62 L248,62 L248,86 L284,86 L284,50 L318,50 L318,86 L344,86 L344,118 Z M22,40 L186,34 L186,44 L22,44 Z',
      US: 'M0,118 L0,88 L26,88 L26,42 L48,42 L48,88 L74,88 L74,24 L84,10 L94,24 L94,88 L124,88 L138,54 L152,88 L184,88 L198,54 L212,88 L244,88 L244,48 L278,48 L278,88 L314,88 L314,66 L344,66 L344,118 Z',
      TW: 'M0,118 L0,88 L46,88 L46,58 L84,58 L84,88 L132,88 L138,70 L132,70 L140,52 L134,52 L144,34 L138,34 L150,14 L156,14 L168,34 L162,34 L172,52 L166,52 L174,70 L168,70 L174,88 L224,88 L224,62 L268,62 L268,88 L312,88 L312,72 L344,72 L344,118 Z',
      GB: 'M0,118 L0,88 L36,88 L36,36 L48,18 L60,36 L60,88 L96,88 L96,62 L134,62 L134,88 L188,88 C188,52 246,52 246,88 L278,88 L278,46 L306,46 L306,88 L344,88 L344,118 Z'
    };
    var d = paths[String(cc || '').toUpperCase()] ||
      'M0,118 L0,86 L28,86 L28,54 L56,54 L56,86 L84,86 L84,38 L114,38 L114,86 L144,86 L144,24 L162,14 L180,24 L180,86 L212,86 L212,48 L244,48 L244,86 L276,86 L276,62 L310,62 L310,86 L344,86 L344,118 Z';
    return '<svg viewBox="0 0 344 118" preserveAspectRatio="xMaxYMax meet" aria-hidden="true"><path fill="currentColor" d="' + d + '"/></svg>';
  }

  function applyAppearance() {
    var t = getPref(PREFS.theme, 'dark');
    if (t === 'auto') t = (window.matchMedia && window.matchMedia('(prefers-color-scheme: dark)').matches) ? 'dark' : 'light';
    var a = getPref(PREFS.accent, 'ocean');
    var h = getPref(PREFS.home, 'panorama');
    document.body.setAttribute('data-theme', t);
    document.body.setAttribute('data-accent', a);
    document.body.setAttribute('data-home', h);
    document.querySelectorAll('[data-theme]').forEach(function (b) {
      if (b.tagName === 'BUTTON') b.classList.toggle('is-active', b.getAttribute('data-theme') === t);
    });
    document.querySelectorAll('[data-home]').forEach(function (b) {
      if (b.tagName === 'BUTTON') b.classList.toggle('is-active', b.getAttribute('data-home') === h);
    });
    document.querySelectorAll('[data-accent-id]').forEach(function (b) {
      b.classList.toggle('is-active', b.getAttribute('data-accent-id') === a);
    });
  }

  function switchPage(page) {
    state.page = page;
    document.querySelectorAll('.page').forEach(function (s) {
      s.classList.toggle('is-active', s.id === 'page-' + page);
    });
    document.querySelectorAll('[data-page]').forEach(function (b) {
      b.classList.toggle('is-active', b.getAttribute('data-page') === page);
    });
    document.getElementById('page-title').textContent = PAGE_TITLES[page] || 'VynBox';
    document.getElementById('sidebar').classList.remove('is-open');
    if (page === 'proxies') loadProxies();
    if (page === 'providers') loadProviders();
    if (page === 'connections') loadConnections();
  }

  function setConnStatus(ok, verText) {
    var dot = document.getElementById('conn-dot');
    var txt = document.getElementById('conn-text');
    var pill = document.getElementById('core-version-pill');
    var hPill = document.getElementById('hero-status-pill');
    dot.className = 'dot ' + (ok ? 'ok' : 'err');
    txt.textContent = ok ? (state.host + ':' + state.port) : 'API 未连接';
    pill.textContent = ok ? (verText || '已连接') : '未连接 · 请检查端口/密钥';
    pill.className = 'pill ' + (ok ? 'is-ok' : 'is-err');
    hPill.textContent = ok ? ('● 运行中 · ' + (verText || 'Core')) : '○ 未连接到内核 API';
    hPill.className = 'pill ' + (ok ? 'is-ok' : 'is-err');
  }

  function loadCoreInfo() {
    return Promise.all([
      apiFetch('/version').then(function (r) { return r.ok ? r.json() : null; }).catch(function () { return null; }),
      apiFetch('/configs').then(function (r) { return r.ok ? r.json() : null; }).catch(function () { return null; })
    ]).then(function (arr) {
      var ver = arr[0];
      var cfg = arr[1];
      if (!ver && !cfg) {
        setConnStatus(false);
        return false;
      }
      var verText = (ver && ver.version) ? ver.version : 'Clash API';
      setConnStatus(true, verText);
      if (cfg && cfg.mode) {
        state.mode = String(cfg.mode).toLowerCase();
        paintMode();
      }
      return true;
    });
  }

  function paintMode() {
    document.querySelectorAll('#mode-seg button').forEach(function (b) {
      b.classList.toggle('is-active', b.getAttribute('data-mode') === state.mode);
    });
    var mp = document.getElementById('hero-mode-pill');
    if (mp) mp.textContent = '模式：' + state.mode.toUpperCase();
  }

  function setMode(mode) {
    apiFetch('/configs', {
      method: 'PATCH',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ mode: mode })
    }).then(function (r) {
      if (r.ok) {
        state.mode = mode;
        paintMode();
        toast('已切换代理模式为 ' + mode.toUpperCase(), 'ok');
      } else {
        toast('切换模式失败 (HTTP ' + r.status + ')', 'err');
      }
    }).catch(function () { toast('无法连接内核 API', 'err'); });
  }

  function updateSparkline() {
    var draw = function (id, arr) {
      var el = document.getElementById(id);
      if (!el || !arr.length) return;
      var max = Math.max.apply(null, arr.concat([1024]));
      var step = 360 / Math.max(1, arr.length - 1);
      var pts = arr.map(function (v, i) {
        var x = Math.round(i * step);
        var y = Math.round(84 - (v / max) * 76);
        return x + ',' + y;
      }).join(' ');
      el.setAttribute('points', pts);
    };
    draw('spark-down', state.sparkDown);
    draw('spark-up', state.sparkUp);
  }

  function pollMetrics() {
    if (document.hidden) return;
    apiFetch('/connections', { timeout: 4000 })
      .then(function (r) { return r.ok ? r.json() : null; })
      .then(function (data) {
        if (!data) return;
        var now = Date.now();
        var up = Number(data.uploadTotal) || 0;
        var down = Number(data.downloadTotal) || 0;
        var upRate = 0, downRate = 0;
        if (state.lastPollTs > 0 && now > state.lastPollTs) {
          var dt = (now - state.lastPollTs) / 1000;
          upRate = Math.max(0, (up - state.lastUp) / dt);
          downRate = Math.max(0, (down - state.lastDown) / dt);
        }
        state.lastUp = up;
        state.lastDown = down;
        state.lastPollTs = now;
        state.connections = data.connections || [];

        document.getElementById('m-up').textContent = fmtBytes(upRate) + '/s';
        document.getElementById('m-down').textContent = fmtBytes(downRate) + '/s';
        document.getElementById('m-up-total').textContent = '总计 ' + fmtBytes(up);
        document.getElementById('m-down-total').textContent = '总计 ' + fmtBytes(down);
        document.getElementById('m-conns').textContent = String(state.connections.length);
        if (data.memory != null) {
          document.getElementById('m-mem').textContent = '内存 ' + fmtBytes(data.memory);
        }

        state.sparkUp.push(upRate);
        state.sparkDown.push(downRate);
        if (state.sparkUp.length > 30) state.sparkUp.shift();
        if (state.sparkDown.length > 30) state.sparkDown.shift();
        updateSparkline();

        if (state.page === 'connections') renderConnectionsTable();
      })
      .catch(function () {});
  }

  function loadExitIp() {
    var titleEl = document.getElementById('hero-exit-title');
    var subEl = document.getElementById('hero-exit-sub');
    var detEl = document.getElementById('exit-detail');
    if (titleEl) titleEl.textContent = '正在核验当前实际公网出口…';

    fetch('https://ip.040130.xyz/api/ip', { cache: 'no-store' })
      .then(function (r) { return r.ok ? r.json() : null; })
      .then(function (d) {
        if (!d || !d.ip) throw new Error('empty');
        state.exitData = d;
        paintExitIp();
      })
      .catch(function () {
        fetch('https://ip.040130.xyz/cdn-cgi/trace', { cache: 'no-store' })
          .then(function (r) { return r.ok ? r.text() : ''; })
          .then(function (txt) {
            var mIp = txt.match(/^ip=(.+)$/m);
            var mLoc = txt.match(/^loc=(.+)$/m);
            if (mIp) {
              state.exitData = { ip: mIp[1].trim(), country_code: mLoc ? mLoc[1].trim() : '' };
              paintExitIp();
            } else {
              if (titleEl) titleEl.textContent = '出口检测暂不可达（不影响代理运行）';
              if (subEl) subEl.textContent = '可点击「VynIP 官网」在浏览器直接核验。';
              if (detEl) detEl.textContent = '未能从浏览器直连 VynIP 接口（可能受跨域或离线环境限制），请前往 LuCI 总览查看路由器端实时检测结果。';
            }
          })
          .catch(function () {
            if (titleEl) titleEl.textContent = '离线或无法访问检测源';
            if (detEl) detEl.textContent = '当前路由器内网可正常管理节点与提供者；完整出口 IP 核验可在 LuCI 总览页查看。';
          });
      });
  }

  function paintExitIp() {
    var d = state.exitData;
    var sky = document.getElementById('hero-skyline');
    if (!d) return;
    var cc = d.country_code || d.countryCode || '';
    if (sky) sky.innerHTML = skylineSvg(cc);
    var ipShown = state.maskIp ? maskIp(d.ip) : d.ip;
    var loc = [d.country, d.region, d.city].filter(Boolean).join(' · ') || cc || '未知地区';
    document.getElementById('hero-exit-title').textContent = flagOf(cc) + ' ' + loc + ' · ' + ipShown;
    document.getElementById('hero-exit-sub').textContent = (d.asn ? ('AS' + d.asn + ' ') : '') + (d.isp || d.org || '未知运营商') + ' · 检测源 https://ip.040130.xyz/';
    document.getElementById('exit-detail').innerHTML =
      '<div><strong>公网 IP：</strong>' + ipShown + '</div>' +
      '<div><strong>归属地：</strong>' + loc + '</div>' +
      '<div><strong>ASN / 运营商：</strong>' + (d.asn ? ('AS' + d.asn + ' ') : '') + (d.isp || d.org || '未知') + '</div>';
  }

  function loadProxies() {
    return Promise.all([
      apiFetch('/proxies').then(function (r) { return r.ok ? r.json() : null; }).catch(function () { return null; }),
      apiFetch('/providers/proxies').then(function (r) { return r.ok ? r.json() : null; }).catch(function () { return null; })
    ]).then(function (arr) {
      var pdata = arr[0];
      var pvdata = arr[1];
      if (!pdata || !pdata.proxies) {
        document.getElementById('node-grid').innerHTML = '<div class="card muted">无法加载节点列表，请确认内核已运行且端口/密钥正确。</div>';
        return;
      }
      var map = {};
      if (pvdata && pvdata.providers) {
        Object.keys(pvdata.providers).forEach(function (pn) {
          var pv = pvdata.providers[pn];
          (pv && pv.proxies || []).forEach(function (n) { if (n && n.name) map[n.name] = pn; });
        });
      }
      state.nodeProviderMap = map;

      var proxies = pdata.proxies;
      var switchable = { Selector: 1 };
      var groupTypes = { Selector: 1, URLTest: 1, Fallback: 1, LoadBalance: 1, Relay: 1, Smart: 1 };
      var order = [];
      var seen = {};
      var gbl = proxies.GLOBAL;
      if (gbl && Array.isArray(gbl.all)) {
        gbl.all.forEach(function (n) { if (n !== 'GLOBAL' && !seen[n]) { seen[n] = 1; order.push(n); } });
      }
      Object.keys(proxies).forEach(function (n) { if (n !== 'GLOBAL' && !seen[n]) { seen[n] = 1; order.push(n); } });

      var groups = [];
      order.forEach(function (gn) {
        var g = proxies[gn];
        if (!g || !groupTypes[g.type]) return;
        var members = (g.all || []).map(function (mn) {
          var mp = proxies[mn] || {};
          var hist = mp.history || [];
          var d = hist.length ? (hist[hist.length - 1].delay || 0) : 0;
          return { name: mn, type: mp.type || '', udp: !!mp.udp, delay: d, provider: map[mn] || '' };
        });
        groups.push({ name: gn, type: g.type, now: g.now || '', selectable: !!switchable[g.type], members: members });
      });

      state.groups = groups;
      if (!state.activeGroup || !groups.some(function (g) { return g.name === state.activeGroup; })) {
        state.activeGroup = groups.length ? groups[0].name : '';
      }
      document.getElementById('m-groups').textContent = String(groups.length);
      renderProxies();
    });
  }

  function delayCls(ms) {
    if (!ms || ms <= 0) return '';
    if (ms < 120) return 'd-g';
    if (ms < 320) return 'd-y';
    return 'd-r';
  }

  function renderProxies() {
    var strip = document.getElementById('group-strip');
    var grid = document.getElementById('node-grid');
    var meta = document.getElementById('group-meta');
    if (!strip || !grid) return;
    strip.innerHTML = '';
    grid.innerHTML = '';

    state.groups.forEach(function (g) {
      var btn = document.createElement('button');
      btn.type = 'button';
      btn.className = 'group-pill' + (g.name === state.activeGroup ? ' is-active' : '');
      btn.innerHTML =
        '<div class="group-pill-top">' +
          '<span class="group-pill-name"></span>' +
          '<span class="tag' + (g.type === 'Smart' ? ' tag-smart' : '') + '"></span>' +
        '</div>' +
        '<div class="group-pill-now"></div>';
      btn.querySelector('.group-pill-name').textContent = g.name;
      btn.querySelector('.tag').textContent = g.type;
      btn.querySelector('.group-pill-now').textContent = (g.now || '—') + ' · ' + g.members.length + ' 项';
      btn.addEventListener('click', function () {
        state.activeGroup = g.name;
        renderProxies();
      });
      strip.appendChild(btn);
    });

    var cur = state.groups.filter(function (g) { return g.name === state.activeGroup; })[0];
    if (!cur) return;
    meta.textContent = (cur.selectable ? '手动策略组 · 点击节点切换' : ('自动策略组 (' + cur.type + ')')) + ' · 当前出口：' + (cur.now || '—');

    var q = (document.getElementById('proxy-search').value || '').trim().toLowerCase();
    var sort = document.getElementById('proxy-sort').value || 'default';
    var list = cur.members.filter(function (m) {
      return !q || m.name.toLowerCase().indexOf(q) >= 0 || m.type.toLowerCase().indexOf(q) >= 0 || m.provider.toLowerCase().indexOf(q) >= 0;
    });
    if (sort === 'delay') {
      list.sort(function (a, b) { return (a.delay > 0 ? a.delay : 999999) - (b.delay > 0 ? b.delay : 999999); });
    } else if (sort === 'name') {
      list.sort(function (a, b) { return a.name.localeCompare(b.name); });
    }

    list.forEach(function (m) {
      var selected = m.name === cur.now;
      var card = document.createElement('div');
      card.className = 'node-card' + (selected ? ' is-selected' : '');

      var nm = document.createElement('div');
      nm.className = 'node-name';
      nm.textContent = (selected ? '✓ ' : '') + m.name;

      var foot = document.createElement('div');
      foot.className = 'node-foot';

      var tags = document.createElement('div');
      tags.style.cssText = 'display:flex;gap:5px;flex-wrap:wrap';
      if (m.type) {
        var t1 = document.createElement('span'); t1.className = 'tag'; t1.textContent = m.type; tags.appendChild(t1);
      }
      if (m.provider) {
        var t2 = document.createElement('span'); t2.className = 'tag'; t2.textContent = m.provider; tags.appendChild(t2);
      }

      var dBtn = document.createElement('button');
      dBtn.type = 'button';
      dBtn.className = 'delay-btn ' + delayCls(m.delay);
      dBtn.textContent = m.delay > 0 ? (m.delay + 'ms') : '测速';
      dBtn.addEventListener('click', function (ev) {
        ev.stopPropagation();
        testSingleNode(m, dBtn);
      });

      foot.appendChild(tags);
      foot.appendChild(dBtn);
      card.appendChild(nm);
      card.appendChild(foot);

      card.addEventListener('click', function () {
        if (!cur.selectable || selected) return;
        apiFetch('/proxies/' + encodeURIComponent(cur.name), {
          method: 'PUT',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({ name: m.name })
        }).then(function (r) {
          if (r.ok || r.status === 204) {
            cur.now = m.name;
            toast('已切换「' + cur.name + '」→ ' + m.name, 'ok');
            renderProxies();
          } else {
            toast('切换失败 (HTTP ' + r.status + ')', 'err');
          }
        });
      });
      grid.appendChild(card);
    });
  }

  function testSingleNode(m, btn) {
    btn.disabled = true;
    btn.textContent = '…';
    var qs = '?url=' + encodeURIComponent('https://www.gstatic.com/generate_204') + '&timeout=3000';
    apiFetch('/proxies/' + encodeURIComponent(m.name) + '/delay' + qs)
      .then(function (r) {
        if (r.ok) return r.json();
        if (r.status === 404 && m.provider) {
          return apiFetch('/providers/proxies/' + encodeURIComponent(m.provider) + '/' + encodeURIComponent(m.name) + '/healthcheck' + qs)
            .then(function (r2) { return r2.ok ? r2.json() : null; });
        }
        return null;
      })
      .then(function (d) {
        if (d && typeof d.delay === 'number' && d.delay >= 0) {
          m.delay = d.delay;
          btn.className = 'delay-btn ' + delayCls(d.delay);
          btn.textContent = d.delay + 'ms';
        } else {
          btn.className = 'delay-btn d-r';
          btn.textContent = '超时';
        }
      })
      .catch(function () {
        btn.className = 'delay-btn d-r';
        btn.textContent = '失败';
      })
      .finally(function () { btn.disabled = false; });
  }

  function testCurrentGroupDelay() {
    var cur = state.groups.filter(function (g) { return g.name === state.activeGroup; })[0];
    if (!cur) return;
    var btn = document.getElementById('btn-group-delay');
    btn.disabled = true;
    btn.textContent = '测速中…';
    var qs = '?url=' + encodeURIComponent('https://www.gstatic.com/generate_204') + '&timeout=3000';
    apiFetch('/group/' + encodeURIComponent(cur.name) + '/delay' + qs, { timeout: 15000 })
      .then(function (r) { return r.ok ? r.json() : null; })
      .then(function (delays) {
        if (delays && typeof delays === 'object') {
          cur.members.forEach(function (m) {
            if (delays[m.name] != null) m.delay = delays[m.name];
          });
          toast('「' + cur.name + '」测速完成', 'ok');
          renderProxies();
        } else {
          toast('整组测速超时或不支持', 'err');
        }
      })
      .catch(function () { toast('测速请求失败', 'err'); })
      .finally(function () {
        btn.disabled = false;
        btn.textContent = '⚡ 整组测速';
      });
  }

  function loadProviders() {
    return Promise.all([
      apiFetch('/providers/proxies').then(function (r) { return r.ok ? r.json() : null; }).catch(function () { return null; }),
      apiFetch('/providers/rules').then(function (r) { return r.ok ? r.json() : null; }).catch(function () { return null; })
    ]).then(function (arr) {
      var pp = [];
      if (arr[0] && arr[0].providers) {
        Object.keys(arr[0].providers).forEach(function (k) {
          var v = arr[0].providers[k];
          if (v && v.vehicleType !== 'Compatible') pp.push(Object.assign({ name: k }, v));
        });
      }
      var rp = [];
      if (arr[1] && arr[1].providers) {
        Object.keys(arr[1].providers).forEach(function (k) {
          var v = arr[1].providers[k];
          if (v) rp.push(Object.assign({ name: k }, v));
        });
      }
      state.proxyProviders = pp;
      state.ruleProviders = rp;
      document.getElementById('m-provs').textContent = '代理 ' + pp.length + ' · 规则 ' + rp.length;
      renderProviders();
    });
  }

  function renderProviders() {
    var q = (document.getElementById('prov-search').value || '').trim().toLowerCase();
    var pp = state.proxyProviders.filter(function (p) { return !q || p.name.toLowerCase().indexOf(q) >= 0; });
    var rp = state.ruleProviders.filter(function (r) { return !q || r.name.toLowerCase().indexOf(q) >= 0; });

    document.getElementById('proxy-prov-title').textContent = '代理提供者 (' + pp.length + ')';
    document.getElementById('rule-prov-title').textContent = '规则提供者 (' + rp.length + ')';

    var pGrid = document.getElementById('proxy-prov-grid');
    pGrid.innerHTML = '';
    if (!pp.length) pGrid.innerHTML = '<div class="card muted">暂无代理提供者。</div>';
    pp.forEach(function (p) {
      var sub = p.subscriptionInfo || {};
      var used = (Number(sub.Upload) || 0) + (Number(sub.Download) || 0);
      var total = Number(sub.Total) || 0;
      var pct = total > 0 ? Math.min(100, Math.round(used / total * 100)) : 0;
      var card = document.createElement('div');
      card.className = 'prov-card';
      card.innerHTML =
        '<div class="prov-head"><strong></strong><button type="button" class="btn btn-ghost">更新</button></div>' +
        '<div class="muted"></div>' +
        (total > 0 ? ('<div class="progress"><div class="progress-bar" style="width:' + pct + '%"></div></div><div class="muted">流量：' + fmtBytes(used) + ' / ' + fmtBytes(total) + ' (' + pct + '%)</div>') : '');
      card.querySelector('strong').textContent = p.name;
      card.querySelector('.muted').textContent = (p.vehicleType || 'HTTP') + ' · ' + ((p.proxies && p.proxies.length) || 0) + ' 个节点';
      var btn = card.querySelector('button');
      btn.addEventListener('click', function () { updateProvider('proxy', p.name, btn); });
      pGrid.appendChild(card);
    });

    var rGrid = document.getElementById('rule-prov-grid');
    rGrid.innerHTML = '';
    if (!rp.length) rGrid.innerHTML = '<div class="card muted">暂无规则提供者。</div>';
    rp.forEach(function (r) {
      var card = document.createElement('div');
      card.className = 'prov-card';
      card.innerHTML = '<div class="prov-head"><strong></strong><button type="button" class="btn btn-ghost">更新</button></div><div class="muted"></div>';
      card.querySelector('strong').textContent = r.name;
      card.querySelector('.muted').textContent = (r.behavior || 'domain') + ' · ' + (r.ruleCount || 0) + ' 条规则';
      var btn = card.querySelector('button');
      btn.addEventListener('click', function () { updateProvider('rule', r.name, btn); });
      rGrid.appendChild(card);
    });
  }

  function updateProvider(kind, name, btn) {
    if (btn) { btn.disabled = true; btn.textContent = '更新中…'; }
    var path = (kind === 'rule' ? '/providers/rules/' : '/providers/proxies/') + encodeURIComponent(name);
    return apiFetch(path, { method: 'PUT', timeout: 20000 })
      .then(function (r) {
        if (r.ok || r.status === 204) toast('已更新 ' + name, 'ok');
        else toast('更新失败 ' + name + ' (HTTP ' + r.status + ')', 'err');
      })
      .catch(function () { toast('更新失败：' + name, 'err'); })
      .finally(function () {
        if (btn) { btn.disabled = false; btn.textContent = '更新'; }
        loadProviders();
        loadProxies();
      });
  }

  function loadConnections() {
    apiFetch('/connections').then(function (r) { return r.ok ? r.json() : null; }).then(function (d) {
      if (d && Array.isArray(d.connections)) {
        state.connections = d.connections;
        renderConnectionsTable();
      }
    }).catch(function () {});
  }

  function renderConnectionsTable() {
    var tbody = document.getElementById('conn-tbody');
    if (!tbody) return;
    var q = (document.getElementById('conn-search').value || '').trim().toLowerCase();
    var list = state.connections.filter(function (c) {
      var m = c.metadata || {};
      var host = (m.host || m.destinationIP || '') + ':' + (m.destinationPort || '');
      var chains = (c.chains || []).join(' → ');
      return !q || host.toLowerCase().indexOf(q) >= 0 || chains.toLowerCase().indexOf(q) >= 0 || String(c.rule || '').toLowerCase().indexOf(q) >= 0;
    }).slice(0, 120);

    tbody.innerHTML = '';
    if (!list.length) {
      tbody.innerHTML = '<tr><td colspan="5" class="muted" style="text-align:center;padding:20px">暂无活跃连接</td></tr>';
      return;
    }
    list.forEach(function (c) {
      var m = c.metadata || {};
      var tr = document.createElement('tr');
      var cells = [
        (m.host || m.destinationIP || '-') + ':' + (m.destinationPort || ''),
        String(m.network || '').toUpperCase(),
        (c.rule || '') + (c.rulePayload ? (' · ' + c.rulePayload) : ''),
        (c.chains || []).slice().reverse().join(' → '),
        '↑' + fmtBytes(c.upload) + ' ↓' + fmtBytes(c.download)
      ];
      cells.forEach(function (txt) {
        var td = document.createElement('td');
        td.textContent = txt;
        tr.appendChild(td);
      });
      tbody.appendChild(tr);
    });
  }

  function syncSettingsInputs() {
    ['cfg-host', 'm-host'].forEach(function (id) { document.getElementById(id).value = state.host; });
    ['cfg-port', 'm-port'].forEach(function (id) { document.getElementById(id).value = state.port; });
    ['cfg-secret', 'm-secret'].forEach(function (id) { document.getElementById(id).value = state.secret; });
  }

  function saveApiConfig(host, port, secret) {
    state.host = (host || location.hostname || '127.0.0.1').trim();
    state.port = (port || '19090').trim();
    state.secret = (secret || '').trim();
    setPref(PREFS.host, state.host);
    setPref(PREFS.port, state.port);
    setPref(PREFS.secret, state.secret);
    syncSettingsInputs();
    toast('已保存内核 API 配置，正在重连…');
    bootData();
  }

  function bootData() {
    loadCoreInfo().then(function (ok) {
      if (ok) {
        loadProxies();
        loadProviders();
        pollMetrics();
      }
    });
  }

  function bindEvents() {
    document.querySelectorAll('[data-page]').forEach(function (b) {
      b.addEventListener('click', function () { switchPage(b.getAttribute('data-page')); });
    });
    document.getElementById('menu-btn').addEventListener('click', function () {
      document.getElementById('sidebar').classList.toggle('is-open');
    });
    document.querySelectorAll('#mode-seg button').forEach(function (b) {
      b.addEventListener('click', function () { setMode(b.getAttribute('data-mode')); });
    });
    document.querySelectorAll('[data-home]').forEach(function (b) {
      if (b.tagName !== 'BUTTON') return;
      b.addEventListener('click', function () {
        setPref(PREFS.home, b.getAttribute('data-home'));
        applyAppearance();
      });
    });
    document.querySelectorAll('[data-theme]').forEach(function (b) {
      if (b.tagName !== 'BUTTON') return;
      b.addEventListener('click', function () {
        setPref(PREFS.theme, b.getAttribute('data-theme'));
        applyAppearance();
      });
    });

    var dotBox = document.getElementById('accent-dots');
    ACCENTS.forEach(function (a) {
      var d = document.createElement('button');
      d.type = 'button';
      d.className = 'accent-dot';
      d.setAttribute('data-accent-id', a[0]);
      d.title = a[2];
      d.style.background = a[1];
      d.addEventListener('click', function () {
        setPref(PREFS.accent, a[0]);
        applyAppearance();
      });
      dotBox.appendChild(d);
    });

    document.getElementById('btn-refresh-exit').addEventListener('click', loadExitIp);
    document.getElementById('btn-mask-ip').addEventListener('click', function () {
      state.maskIp = !state.maskIp;
      paintExitIp();
    });
    document.getElementById('proxy-search').addEventListener('input', renderProxies);
    document.getElementById('proxy-sort').addEventListener('change', renderProxies);
    document.getElementById('btn-group-delay').addEventListener('click', testCurrentGroupDelay);
    document.getElementById('btn-reload-proxies').addEventListener('click', loadProxies);

    document.getElementById('prov-search').addEventListener('input', renderProviders);
    document.getElementById('btn-reload-provs').addEventListener('click', loadProviders);
    document.getElementById('btn-update-all-proxy-prov').addEventListener('click', function () {
      var chain = Promise.resolve();
      state.proxyProviders.forEach(function (p) { chain = chain.then(function () { return updateProvider('proxy', p.name); }); });
    });
    document.getElementById('btn-update-all-rule-prov').addEventListener('click', function () {
      var chain = Promise.resolve();
      state.ruleProviders.forEach(function (r) { chain = chain.then(function () { return updateProvider('rule', r.name); }); });
    });

    document.getElementById('conn-search').addEventListener('input', renderConnectionsTable);
    document.getElementById('btn-refresh-conns').addEventListener('click', loadConnections);
    document.getElementById('btn-close-all-conns').addEventListener('click', function () {
      apiFetch('/connections', { method: 'DELETE' }).then(function () {
        toast('已断开全部活跃连接', 'ok');
        loadConnections();
      });
    });

    var modal = document.getElementById('api-modal');
    var closeModal = function () { modal.classList.remove('is-open'); };
    document.getElementById('btn-api-modal').addEventListener('click', function () {
      syncSettingsInputs();
      modal.classList.add('is-open');
    });
    document.getElementById('close-api-modal').addEventListener('click', closeModal);
    document.getElementById('cancel-api-modal').addEventListener('click', closeModal);
    document.getElementById('save-api-modal').addEventListener('click', function () {
      saveApiConfig(
        document.getElementById('m-host').value,
        document.getElementById('m-port').value,
        document.getElementById('m-secret').value
      );
      closeModal();
    });
    document.getElementById('btn-save-api').addEventListener('click', function () {
      saveApiConfig(
        document.getElementById('cfg-host').value,
        document.getElementById('cfg-port').value,
        document.getElementById('cfg-secret').value
      );
    });
  }

  initApiFromUrlOrStorage();
  document.getElementById('hero-skyline').innerHTML = skylineSvg('');
  bindEvents();
  applyAppearance();
  syncSettingsInputs();
  bootData();
  loadExitIp();
  setInterval(pollMetrics, 3000);
})();
