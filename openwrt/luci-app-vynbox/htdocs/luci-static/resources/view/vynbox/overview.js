'use strict';
'require view';
'require rpc';
'require ui';

const callStatus = rpc.declare({ object: 'luci.vynbox', method: 'status' });
const callSysInfo = rpc.declare({ object: 'luci.vynbox', method: 'system_info' });
const callListCores = rpc.declare({ object: 'luci.vynbox', method: 'list_cores' });
const callStart = rpc.declare({ object: 'luci.vynbox', method: 'start' });
const callStop = rpc.declare({ object: 'luci.vynbox', method: 'stop' });
const callRestart = rpc.declare({ object: 'luci.vynbox', method: 'restart' });
const callSetCore = rpc.declare({ object: 'luci.vynbox', method: 'set_core', params: ['core'] });

return view.extend({
  load: function() {
    return Promise.all([callStatus(), callSysInfo(), callListCores()]);
  },

  render: function(data) {
    const status = data[0] || {};
    const sys = data[1] || {};
    const cores = (data[2] && data[2].cores) || [];
    const mem = sys.memory || {};
    const memText = mem.total_kb
      ? `${Math.round((mem.used_kb || 0) / 1024)} MiB / ${Math.round(mem.total_kb / 1024)} MiB`
      : '-';

    const runAction = (fn, label) => () => fn().then(() => {
      ui.addNotification(null, E('p', `${label} 已执行`), 'info');
      window.location.reload();
    }).catch((err) => {
      ui.addNotification(null, E('p', `${label} 失败: ${err.message}`), 'error');
    });

    const coreRows = cores.map((c) => E('tr', { class: 'tr' }, [
      E('td', { class: 'td' }, c.name),
      E('td', { class: 'td' }, c.license),
      E('td', { class: 'td' }, c.active ? '当前主核' : (c.installed ? '已安装' : '未安装')),
      E('td', { class: 'td' }, c.selectable && c.installed && !c.active
        ? E('button', {
            class: 'btn cbi-button cbi-button-apply',
            click: runAction(() => callSetCore(c.id), `切换 ${c.name}`)
          }, '切换')
        : E('span', {}, c.selectable ? '-' : '阶段六只读'))
    ]));

    return E('div', { class: 'cbi-map' }, [
      E('h2', {}, 'VynBox（灵枢）— One Box. Multiple Cores.'),
      E('div', { class: 'cbi-map-descr' },
        'OpenWrt 原生 LuCI 管理入口（遵循最小权限 rpcd ACL），完整 Bettbox 风格独立面板请点击下方按钮进入。'),
      E('div', { class: 'cbi-section' }, [
        E('h3', {}, '运行状态与快捷控制'),
        E('p', {}, `运行状态：${status.running ? '运行中' : '已停止'} · 当前内核：${status.core || '-'} · 内存：${memText} · fw4：${status.fw4_available ? '可用' : '未检测到'}`),
        E('div', { class: 'cbi-page-actions' }, [
          E('button', { class: 'btn cbi-button cbi-button-positive', click: runAction(callStart, '启动服务') }, '启动'),
          E('button', { class: 'btn cbi-button cbi-button-negative', click: runAction(callStop, '停止服务') }, '停止'),
          E('button', { class: 'btn cbi-button cbi-button-action', click: runAction(callRestart, '重启服务') }, '重启')
        ])
      ]),
      E('div', { class: 'cbi-section' }, [
        E('h3', {}, '多内核管理'),
        E('table', { class: 'table' }, [
          E('tr', { class: 'tr table-titles' }, [
            E('th', { class: 'th' }, '内核'),
            E('th', { class: 'th' }, '许可证'),
            E('th', { class: 'th' }, '状态'),
            E('th', { class: 'th' }, '操作')
          ]),
          ...coreRows
        ])
      ])
    ]);
  },

  handleSaveApply: null,
  handleSave: null,
  handleReset: null
});
