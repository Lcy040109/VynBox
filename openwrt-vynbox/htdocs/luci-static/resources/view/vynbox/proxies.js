'use strict';
'require view';
'require ui';
'require uci';
'require tools.vynbox as vynbox';

return view.extend({
  _tab: 'groups',
  _groups: [],
  _activeGroup: '',
  _search: '',
  _sort: 'default',
  _proxyProviders: [],
  _ruleProviders: [],
  _provSearch: '',
  _coreType: '',
  _busyTest: false,
  _busyProv: {},

  load: function () {
    return Promise.all([
      L.resolveDefault(vynbox.status(), {}),
      L.resolveDefault(vynbox.proxiesList(), { ok: false, groups: [] }),
      L.resolveDefault(vynbox.providersList(), { ok: false, proxy_providers: [], rule_providers: [] })
    ]);
  },

  _getUiPref: function (key, fallback) {
    try {
      return (window.localStorage && localStorage.getItem(key)) || fallback;
    } catch (e) { return fallback; }
  },

  _applyTheme: function () {
    if (!this._rootEl) return;
    var pref = this._getUiPref('vynbox_owrt_theme', 'auto');
    var accent = this._getUiPref('vynbox_owrt_accent', 'ocean');
    var autoDark = document.documentElement.classList.contains('dark') ||
      document.body.classList.contains('dark') ||
      (document.documentElement.getAttribute('data-theme') === 'dark') ||
      (window.matchMedia && window.matchMedia('(prefers-color-scheme: dark)').matches);
    var dark = pref === 'dark' || pref === 'oled' || (pref === 'auto' && autoDark);
    this._rootEl.setAttribute('data-vb-accent', accent);
    this._rootEl.classList.toggle('cl-theme-dark', !!dark);
    this._rootEl.classList.toggle('cl-theme-oled', pref === 'oled');
    this._rootEl.classList.toggle('cl-theme-light', !dark);
  },

  _formatBytes: function (n) {
    n = Number(n) || 0;
    if (n <= 0) return '0 B';
    var units = ['B', 'KB', 'MB', 'GB', 'TB'];
    var i = 0;
    while (n >= 1024 && i < units.length - 1) { n /= 1024; i++; }
    return (n >= 100 ? n.toFixed(0) : n.toFixed(2)) + ' ' + units[i];
  },

  _formatDate: function (v) {
    if (!v) return '';
    try {
      var d = typeof v === 'number' ? new Date(v * 1000) : new Date(v);
      if (isNaN(d.getTime())) return String(v);
      return d.getFullYear() + '-' + String(d.getMonth() + 1).padStart(2, '0') + '-' + String(d.getDate()).padStart(2, '0');
    } catch (e) { return String(v); }
  },

  _groupTypeLabel: function (t) {
    var m = {
      Selector: '手动',
      Smart: 'Smart',
      URLTest: '自动',
      Fallback: '故障转移',
      LoadBalance: '负载均衡',
      Relay: '链式'
    };
    return m[t] || t || '';
  },

  _delayClass: function (ms) {
    ms = parseInt(ms, 10) || 0;
    if (ms <= 0) return '';
    if (ms < 120) return 'd-g';
    if (ms < 320) return 'd-y';
    return 'd-r';
  },

  render: function (res) {
    var st = (res && res[0]) || {};
    var pxRes = (res && res[1]) || {};
    var pvRes = (res && res[2]) || {};

    if (!document.getElementById('cl-css-ext')) {
      var link = document.createElement('link');
      link.id = 'cl-css-ext';
      link.rel = 'stylesheet';
      link.href = L.resource('view/vynbox/vynbox.css') + '?v=20261231v230';
      document.head.appendChild(link);
    }

    this._status = st;
    this._pxRes = pxRes;
    this._pvRes = pvRes;
    this._coreType = pxRes.core_type || st.core_type || '';
    this._groups = (pxRes && pxRes.ok && pxRes.groups) ? pxRes.groups : [];
    this._proxyProviders = (pvRes && pvRes.ok && pvRes.proxy_providers) ? pvRes.proxy_providers : [];
    this._ruleProviders = (pvRes && pvRes.ok && pvRes.rule_providers) ? pvRes.rule_providers : [];
    if (!this._activeGroup && this._groups.length)
      this._activeGroup = this._groups[0].name;

    var root = E('div', { 'class': 'cl-wrap vynbox-container cl-proxies-page' }, [
      this._renderHeader(),
      E('div', { id: 'vb-px-body' })
    ]);
    this._rootEl = root;
    this._applyTheme();
    this._renderBody();
    return root;
  },

  _renderHeader: function () {
    var self = this;
    var overviewUrl = L.url('admin/services/vynbox/overview');
    var dashPort = (this._status && this._status.dash_port) || '19090';
    var dashPass = (this._status && this._status.dash_pass) || '';
    var webUiUrl = '/vynbox/?port=' + encodeURIComponent(dashPort) + (dashPass ? ('&secret=' + encodeURIComponent(dashPass)) : '');

    return E('div', { 'class': 'vb-px-header' }, [
      E('div', { style: 'display:flex;align-items:center;gap:12px;flex-wrap:wrap' }, [
        E('div', { 'class': 'vb-px-tabs', id: 'vb-px-tabs' }, [
          E('button', {
            type: 'button',
            'class': 'vb-px-tab' + (this._tab === 'groups' ? ' is-active' : ''),
            'data-tab': 'groups',
            click: function () { self._switchTab('groups'); }
          }, '策略组与节点 (' + this._groups.length + ')'),
          E('button', {
            type: 'button',
            'class': 'vb-px-tab' + (this._tab === 'providers' ? ' is-active' : ''),
            'data-tab': 'providers',
            click: function () { self._switchTab('providers'); }
          }, '代理与规则提供者 (' + (this._proxyProviders.length + this._ruleProviders.length) + ')')
        ]),
        E('span', { style: 'font-size:12px;opacity:.75', id: 'vb-px-meta' },
          '当前内核：' + (this._coreType || '未知') + ' · 共 ' + ((this._pxRes && this._pxRes.total_nodes) || 0) + ' 节点')
      ]),
      E('div', { style: 'display:flex;align-items:center;gap:7px;flex-wrap:wrap' }, [
        E('button', {
          type: 'button',
          'class': 'vb-btn',
          click: function () { self._reloadAll(); }
        }, '↻ 刷新'),
        E('a', { 'class': 'vb-btn', href: webUiUrl, target: '_blank', rel: 'noopener noreferrer' }, '独立 WebUI ↗'),
        E('a', { 'class': 'vb-btn', href: overviewUrl }, '返回总览')
      ])
    ]);
  },

  _switchTab: function (tab) {
    this._tab = tab;
    if (this._rootEl) {
      this._rootEl.querySelectorAll('[data-tab]').forEach(function (b) {
        b.classList.toggle('is-active', b.getAttribute('data-tab') === tab);
      });
    }
    this._renderBody();
  },

  _reloadAll: function () {
    var self = this;
    return Promise.all([
      L.resolveDefault(vynbox.status(), {}),
      L.resolveDefault(vynbox.proxiesList(), { ok: false, groups: [] }),
      L.resolveDefault(vynbox.providersList(), { ok: false, proxy_providers: [], rule_providers: [] })
    ]).then(function (res) {
      self._status = res[0] || {};
      self._pxRes = res[1] || {};
      self._pvRes = res[2] || {};
      self._coreType = self._pxRes.core_type || self._status.core_type || '';
      self._groups = (self._pxRes.ok && self._pxRes.groups) ? self._pxRes.groups : [];
      self._proxyProviders = (self._pvRes.ok && self._pvRes.proxy_providers) ? self._pvRes.proxy_providers : [];
      self._ruleProviders = (self._pvRes.ok && self._pvRes.rule_providers) ? self._pvRes.rule_providers : [];
      if (self._groups.length && !self._groups.some(function (g) { return g.name === self._activeGroup; }))
        self._activeGroup = self._groups[0].name;
      var meta = document.getElementById('vb-px-meta');
      if (meta) meta.textContent = '当前内核：' + (self._coreType || '未知') + ' · 共 ' + (self._pxRes.total_nodes || 0) + ' 节点';
      if (self._rootEl) {
        var gTab = self._rootEl.querySelector('[data-tab="groups"]');
        var pTab = self._rootEl.querySelector('[data-tab="providers"]');
        if (gTab) gTab.textContent = '策略组与节点 (' + self._groups.length + ')';
        if (pTab) pTab.textContent = '代理与规则提供者 (' + (self._proxyProviders.length + self._ruleProviders.length) + ')';
      }
      self._renderBody();
    });
  },

  _renderBody: function () {
    var body = document.getElementById('vb-px-body');
    if (!body) return;
    body.innerHTML = '';

    if (!this._status || !this._status.running) {
      body.appendChild(E('div', { 'class': 'cl-card', style: 'text-align:center;padding:32px' }, [
        E('div', { style: 'font-size:15px;font-weight:700;margin-bottom:6px' }, '代理内核当前未运行'),
        E('div', { style: 'font-size:12.5px;opacity:.75;margin-bottom:14px' }, '请先在总览页启动 VynBox 服务后再切换节点、测速或更新提供者。'),
        E('a', { 'class': 'vb-btn vb-btn-primary', href: L.url('admin/services/vynbox/overview') }, '前往总览启动')
      ]));
      return;
    }

    if (this._tab === 'providers') {
      this._renderProvidersTab(body);
    } else {
      this._renderGroupsTab(body);
    }
  },

  _renderGroupsTab: function (body) {
    var self = this;
    if (!this._pxRes || !this._pxRes.ok) {
      var reason = (this._pxRes && this._pxRes.reason === 'core_no_clash_api')
        ? '当前内核（Xray-core）不提供 Clash 策略组控制 API；可在「配置管理」切换或编辑出站节点。'
        : '暂时无法连接到内核控制 API，请确认内核已就绪后点击右上角「刷新」。';
      body.appendChild(E('div', { 'class': 'cl-card', style: 'text-align:center;padding:28px;opacity:.85' }, reason));
      return;
    }

    if (!this._groups.length) {
      body.appendChild(E('div', { 'class': 'cl-card', style: 'text-align:center;padding:28px;opacity:.8' }, '当前配置未包含策略组。'));
      return;
    }

    var strip = E('div', { 'class': 'vb-group-strip' },
      this._groups.map(function (g) {
        var active = g.name === self._activeGroup;
        return E('button', {
          type: 'button',
          'class': 'vb-group-pill' + (active ? ' is-active' : ''),
          click: function () {
            self._activeGroup = g.name;
            self._renderBody();
          }
        }, [
          E('div', { 'class': 'vb-group-pill-top' }, [
            E('span', { 'class': 'vb-group-pill-name', title: g.name }, g.name),
            E('span', { 'class': 'vb-group-pill-type' + (g.type === 'Smart' ? ' vb-tag-smart' : '') }, self._groupTypeLabel(g.type))
          ]),
          E('div', { 'class': 'vb-group-pill-now', title: g.now || '' }, (g.now || '—') + ' · ' + ((g.members && g.members.length) || 0) + ' 项')
        ]);
      })
    );
    body.appendChild(strip);

    var cur = this._groups.filter(function (g) { return g.name === self._activeGroup; })[0] || this._groups[0];

    var searchInput = E('input', {
      type: 'text',
      'class': 'vb-px-search',
      placeholder: '搜索节点名称、协议或提供者…',
      value: this._search,
      input: function (ev) {
        self._search = ev.target.value || '';
        self._paintNodeGrid(cur);
      }
    });

    var sortSel = E('select', {
      'class': 'vb-px-select',
      change: function (ev) {
        self._sort = ev.target.value;
        self._paintNodeGrid(cur);
      }
    }, [
      E('option', { value: 'default', selected: this._sort === 'default' ? '' : null }, '默认顺序'),
      E('option', { value: 'delay', selected: this._sort === 'delay' ? '' : null }, '延迟从低到高'),
      E('option', { value: 'name', selected: this._sort === 'name' ? '' : null }, '按名称排序')
    ]);

    var testAllBtn = E('button', {
      type: 'button',
      'class': 'vb-btn vb-btn-primary',
      disabled: this._busyTest ? '' : null,
      click: function () { self._testGroupDelay(cur, testAllBtn); }
    }, this._busyTest ? '测速中…' : '⚡ 整组测速');

    body.appendChild(E('div', { 'class': 'vb-px-toolbar' }, [
      searchInput,
      sortSel,
      testAllBtn,
      E('span', { style: 'font-size:12px;opacity:.75' },
        cur.selectable ? '点击卡片即可切换节点' : ('自动策略组（' + this._groupTypeLabel(cur.type) + '），当前：' + (cur.now || '—')))
    ]));

    var grid = E('div', { 'class': 'vb-node-grid', id: 'vb-node-grid' });
    body.appendChild(grid);
    this._paintNodeGrid(cur);
  },

  _paintNodeGrid: function (group) {
    var self = this;
    var grid = document.getElementById('vb-node-grid');
    if (!grid || !group) return;
    grid.innerHTML = '';

    var q = String(this._search || '').trim().toLowerCase();
    var list = (group.members || []).slice();
    if (q) {
      list = list.filter(function (m) {
        return String(m.name || '').toLowerCase().indexOf(q) >= 0 ||
          String(m.type || '').toLowerCase().indexOf(q) >= 0 ||
          String(m.provider || '').toLowerCase().indexOf(q) >= 0;
      });
    }
    if (this._sort === 'delay') {
      list.sort(function (a, b) {
        var da = a.delay > 0 ? a.delay : 999999;
        var db = b.delay > 0 ? b.delay : 999999;
        return da - db;
      });
    } else if (this._sort === 'name') {
      list.sort(function (a, b) { return String(a.name).localeCompare(String(b.name)); });
    }

    if (!list.length) {
      grid.appendChild(E('div', { style: 'opacity:.65;padding:18px' }, '没有匹配的节点。'));
      return;
    }

    list.forEach(function (m) {
      var selected = m.name === group.now;
      var tags = [];
      if (m.type) tags.push(E('span', { 'class': 'vb-tag' }, m.type));
      if (m.udp) tags.push(E('span', { 'class': 'vb-tag' }, 'UDP'));
      if (m.provider) tags.push(E('span', { 'class': 'vb-tag' }, m.provider));

      var dBtn = E('button', {
        type: 'button',
        'class': 'vb-delay-btn ' + self._delayClass(m.delay),
        title: '点击单节点测速',
        click: function (ev) {
          ev.stopPropagation();
          self._testSingleNode(m, dBtn);
        }
      }, m.delay > 0 ? (m.delay + 'ms') : '测速');

      var card = E('div', {
        'class': 'vb-node-card' + (selected ? ' is-selected' : ''),
        click: function () {
          if (!group.selectable || selected) return;
          vynbox.proxySelect(group.name, m.name).then(function (r) {
            if (r && r.ok) {
              group.now = m.name;
              vynbox.toast('已将「' + group.name + '」切换至 ' + m.name, { kind: 'ok' });
              self._renderBody();
            } else {
              vynbox.toast('切换失败：' + ((r && r.message) || '未知错误'), { kind: 'err' });
            }
          });
        }
      }, [
        E('div', { 'class': 'vb-node-name' }, (selected ? '✓ ' : '') + m.name),
        E('div', { 'class': 'vb-node-foot' }, [
          E('div', { 'class': 'vb-node-tags' }, tags),
          dBtn
        ])
      ]);
      grid.appendChild(card);
    });
  },

  _testGroupDelay: function (group, btn) {
    var self = this;
    if (this._busyTest || !group) return;
    this._busyTest = true;
    if (btn) { btn.disabled = true; btn.textContent = '测速中…'; }
    vynbox.proxyDelay(group.name).then(function (r) {
      if (r && r.ok && r.delays) {
        (group.members || []).forEach(function (m) {
          if (r.delays[m.name] != null) m.delay = r.delays[m.name];
        });
        vynbox.toast('「' + group.name + '」整组测速完成', { kind: 'ok' });
      } else {
        vynbox.toast('整组测速失败：' + ((r && r.message) || '超时'), { kind: 'err' });
      }
    }).catch(function () {
      vynbox.toast('整组测速请求异常', { kind: 'err' });
    }).then(function () {
      self._busyTest = false;
      self._renderBody();
    });
  },

  _testSingleNode: function (member, btn) {
    var self = this;
    if (!member || !btn || btn.disabled) return;
    btn.disabled = true;
    btn.textContent = '…';
    vynbox.proxyNodeDelay(member.name, member.provider || '').then(function (r) {
      if (r && r.ok && r.delay >= 0) {
        member.delay = r.delay;
        btn.className = 'vb-delay-btn ' + self._delayClass(r.delay);
        btn.textContent = r.delay + 'ms';
      } else {
        btn.className = 'vb-delay-btn d-r';
        btn.textContent = '超时';
      }
    }).catch(function () {
      btn.className = 'vb-delay-btn d-r';
      btn.textContent = '失败';
    }).then(function () {
      btn.disabled = false;
    });
  },

  _renderProvidersTab: function (body) {
    var self = this;
    if (!this._pvRes || !this._pvRes.ok) {
      var msg = (this._pvRes && this._pvRes.message) || '当前内核未返回提供者列表（仅 Mihomo / Mihomo Smart / Concord 原生支持 Clash 提供者接口）。';
      body.appendChild(E('div', { 'class': 'cl-card', style: 'text-align:center;padding:28px;opacity:.85' }, msg));
      return;
    }

    var toolbar = E('div', { 'class': 'vb-px-toolbar' }, [
      E('input', {
        type: 'text',
        'class': 'vb-px-search',
        placeholder: '筛选代理提供者或规则提供者名称…',
        value: this._provSearch,
        input: function (ev) {
          self._provSearch = ev.target.value || '';
          self._renderBody();
        }
      }),
      E('button', {
        type: 'button',
        'class': 'vb-btn vb-btn-primary',
        click: function () { self._updateAllProviders('proxy'); }
      }, '全部更新代理提供者 (' + this._proxyProviders.length + ')'),
      E('button', {
        type: 'button',
        'class': 'vb-btn',
        click: function () { self._updateAllProviders('rule'); }
      }, '全部更新规则提供者 (' + this._ruleProviders.length + ')')
    ]);
    body.appendChild(toolbar);

    var q = String(this._provSearch || '').trim().toLowerCase();
    var pList = this._proxyProviders.filter(function (p) {
      return !q || String(p.name || '').toLowerCase().indexOf(q) >= 0;
    });
    var rList = this._ruleProviders.filter(function (r) {
      return !q || String(r.name || '').toLowerCase().indexOf(q) >= 0;
    });

    body.appendChild(E('h4', { style: 'margin:8px 0 10px;font-size:14px;font-weight:700' }, '代理提供者 (Proxy Providers · ' + pList.length + ')'));
    if (!pList.length) {
      body.appendChild(E('div', { 'class': 'cl-card', style: 'opacity:.7;margin-bottom:14px' }, '暂无代理提供者。'));
    } else {
      body.appendChild(E('div', { 'class': 'vb-prov-grid' },
        pList.map(function (p) {
          var key = 'proxy:' + p.name;
          var busy = !!self._busyProv[key];
          var sub = p.subscriptionInfo || {};
          var used = (Number(sub.Upload) || 0) + (Number(sub.Download) || 0);
          var total = Number(sub.Total) || 0;
          var pct = total > 0 ? Math.min(100, Math.round((used / total) * 100)) : 0;
          var children = [
            E('div', { 'class': 'vb-prov-head' }, [
              E('div', { 'class': 'vb-prov-name' }, p.name),
              E('button', {
                type: 'button',
                'class': 'vb-btn',
                disabled: busy ? '' : null,
                click: function () { self._updateSingleProvider('proxy', p.name); }
              }, busy ? '更新中…' : '更新')
            ]),
            E('div', { 'class': 'vb-prov-meta' }, [
              E('span', { 'class': 'vb-tag' }, p.vehicleType || 'HTTP'),
              E('span', {}, (p.count || 0) + ' 个节点'),
              p.updatedAt ? E('span', {}, '更新：' + self._formatDate(p.updatedAt)) : null
            ].filter(Boolean))
          ];
          if (total > 0) {
            children.push(E('div', { 'class': 'vb-progress' }, [
              E('div', { 'class': 'vb-progress-bar', style: 'width:' + pct + '%' })
            ]));
            children.push(E('div', { 'class': 'vb-prov-meta' }, [
              E('span', {}, '流量：' + self._formatBytes(used) + ' / ' + self._formatBytes(total) + ' (' + pct + '%)'),
              sub.Expire ? E('span', {}, '到期：' + self._formatDate(sub.Expire)) : null
            ].filter(Boolean)));
          }
          return E('div', { 'class': 'vb-prov-card' }, children);
        })
      ));
    }

    body.appendChild(E('h4', { style: 'margin:10px 0 10px;font-size:14px;font-weight:700' }, '规则提供者 (Rule Providers · ' + rList.length + ')'));
    if (!rList.length) {
      body.appendChild(E('div', { 'class': 'cl-card', style: 'opacity:.7' }, '暂无规则提供者。'));
    } else {
      body.appendChild(E('div', { 'class': 'vb-prov-grid' },
        rList.map(function (r) {
          var key = 'rule:' + r.name;
          var busy = !!self._busyProv[key];
          return E('div', { 'class': 'vb-prov-card' }, [
            E('div', { 'class': 'vb-prov-head' }, [
              E('div', { 'class': 'vb-prov-name' }, r.name),
              E('button', {
                type: 'button',
                'class': 'vb-btn',
                disabled: busy ? '' : null,
                click: function () { self._updateSingleProvider('rule', r.name); }
              }, busy ? '更新中…' : '更新')
            ]),
            E('div', { 'class': 'vb-prov-meta' }, [
              r.behavior ? E('span', { 'class': 'vb-tag' }, r.behavior) : null,
              r.format ? E('span', { 'class': 'vb-tag' }, r.format) : null,
              E('span', {}, (r.ruleCount || 0) + ' 条规则'),
              r.updatedAt ? E('span', {}, '更新：' + self._formatDate(r.updatedAt)) : null
            ].filter(Boolean))
          ]);
        })
      ));
    }
  },

  _updateSingleProvider: function (kind, name) {
    var self = this;
    var key = kind + ':' + name;
    if (this._busyProv[key]) return Promise.resolve();
    this._busyProv[key] = true;
    this._renderBody();
    return vynbox.providerUpdate(kind, name).then(function (r) {
      if (r && r.ok) vynbox.toast('已更新 ' + name, { kind: 'ok' });
      else vynbox.toast('更新失败 ' + name + '：' + ((r && r.message) || ''), { kind: 'err' });
    }).catch(function () {
      vynbox.toast('更新请求失败：' + name, { kind: 'err' });
    }).then(function () {
      delete self._busyProv[key];
      return self._reloadAll();
    });
  },

  _updateAllProviders: function (kind) {
    var self = this;
    var list = kind === 'rule' ? this._ruleProviders : this._proxyProviders;
    if (!list.length) return;
    vynbox.toast('开始批量更新 ' + list.length + ' 个提供者…');
    var chain = Promise.resolve();
    list.forEach(function (item) {
      chain = chain.then(function () { return self._updateSingleProvider(kind, item.name); });
    });
    return chain.then(function () {
      vynbox.toast('批量更新完成', { kind: 'ok' });
    });
  },

  handleSaveApply: null,
  handleSave: null,
  handleReset: null
});
