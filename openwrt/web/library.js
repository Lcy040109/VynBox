(() => {
  'use strict';
  const protocols = ['socks5', 'http', 'https', 'socks5h', 'socks4', 'socks4a'];
  const supported = protocols.slice(0, 3);
  const id = () => crypto.randomUUID();
  const text = (tag, content, cls = '') => {
    const el = document.createElement(tag);
    el.textContent = content;
    el.className = cls;
    return el;
  };
  function button(title, action, primary = false) {
    const el = text('button', title, primary ? 'vx-btn' : 'vx-btn sec');
    el.type = 'button';
    el.onclick = action;
    return el;
  }
  function field(title, value = '', type = 'text') {
    const el = text('input', '', 'vx-input');
    el.type = type;
    el.value = value;
    el.placeholder = title;
    el.setAttribute('aria-label', title);
    el.autocomplete = 'off';
    el.spellcheck = false;
    return el;
  }
  function select(title, values, current) {
    const el = text('select', '', 'vx-select');
    el.setAttribute('aria-label', title);
    values.forEach(([value, label]) => el.add(new Option(label, value)));
    el.value = current || '';
    return el;
  }
  function row(...children) {
    const el = text('div', '', 'vx-row');
    el.append(...children);
    return el;
  }
  function parseLine(input, fallback) {
    let raw = input.trim();
    const scheme = /^([a-z0-9]+):\/\//i.exec(raw);
    const protocol = scheme ? scheme[1].toLowerCase() : fallback;
    if (!protocols.includes(protocol)) throw Error('请选择协议，或核对链接开头');
    if (!scheme) {
      const parts = /^(\[[^\]]+\]|[^:@]+):(\d+):([^:]+):(.+)$/.exec(raw);
      if (parts) raw = parts[3] + ':' + parts[4] + '@' + parts[1] + ':' + parts[2];
    } else raw = raw.slice(scheme[0].length);
    if (!/^(?:[^/?#]*@)?(?:\[[^\]]+\]|[^\s:@/\\?#]+):\d+(?:[/?#]|$)/.test(raw)) {
      throw Error('需要服务器和端口，IPv6 请加方括号');
    }
    let u;
    try {
      // Non-special scheme keeps explicit default ports, e.g. :443.
      u = new URL('proxy://' + raw);
      if (!u.hostname || !Number(u.port) || !['', '/'].includes(u.pathname) ||
        [...u.searchParams.keys()].some(k => k !== 'sni') ||
        u.searchParams.getAll('sni').length > 1 || (u.search && protocol !== 'https')) throw Error();
      const server = u.hostname.replace(/^\[|\]$/g, '');
      if (server.includes('%') || /[\u0000-\u001f]/.test(raw)) throw Error();
      const username = decodeURIComponent(u.username);
      const secret = decodeURIComponent(u.password);
      if (!!username !== !!secret || /[\u0000-\u001f\u007f-\u009f]/.test(username + secret) ||
        (['http','https'].includes(protocol) && username.includes(':'))) throw Error();
      return { id: id(), name: decodeURIComponent(u.hash.slice(1)) || server + ':' + u.port,
        protocol, server, port: Number(u.port), username, secret, sni: u.searchParams.get('sni') || '',
        enabled: true, category: 'unknown', tags: [] };
    } catch (_) { throw Error('检查地址、端口、编码、认证及参数，仅 HTTPS 可设置 sni'); }
  }
  function parseBatch(raw, fallback) {
    if (raw.length > 131072) throw Error('每批最多 128 KiB');
    let lines = raw.split(/\r?\n/).map(s => s.trim()).filter(Boolean);
    if (/^客户端/.test(lines[0])) {
      const p = new Map();
      for (const line of lines) {
        const m = /^客户端(地址|端口|用户名|密码)\s*[:：]\s*(.*)$/.exec(line);
        if (!m || p.has(m[1])) throw Error('客户端字段重复或有误');
        p.set(m[1], m[2]);
      }
      if (!p.get('地址') || !p.get('端口')) throw Error('请提供地址与端口');
      const auth = p.has('用户名') || p.has('密码') ?
        encodeURIComponent(p.get('用户名') || '') + ':' + encodeURIComponent(p.get('密码') || '') + '@' : '';
      lines = [auth + p.get('地址') + ':' + p.get('端口')];
    }
    if (!lines.length || lines.length > 128) throw Error('每次可导入 1 至 128 个节点');
    return lines.map((line, i) => {
      try { return parseLine(line, fallback); }
      catch (e) { throw Error('第 ' + (i + 1) + ' 行 · ' + e.message); }
    });
  }

  window.mountProxyLibrary = api => {
    const body = document.getElementById('ispBody');
    const load = document.getElementById('ispLoad');
    const status = document.getElementById('ispStatus');
    const notice = msg => { status.textContent = msg; };
    let snapshot, lib, edit, tokenEpoch = 0;
    document.getElementById('vxToken').addEventListener('input', () => {
      ++tokenEpoch;
      snapshot = lib = edit = null;
      body.replaceChildren();
      notice('管理令牌已改变，请重新打开资源库');
    });
    async function sync(save, apply = false) {
      if (!window.isSecureContext || !crypto.randomUUID) return notice('请使用本机端口转发或 HTTPS 打开');
      const epoch = tokenEpoch;
      load.disabled = body.inert = true;
      try {
        const data = await api('/api/library', save ? { method: 'PUT',
          body: JSON.stringify({revision: snapshot.revision, library: lib, apply}) } : {});
        if (epoch !== tokenEpoch) return;
        snapshot = data;
        lib = data.library;
        edit = null;
        render();
        if (apply) return notice('已保存并核验内核中的策略组和出口名称。尚未检测公网出口 IP。');
        notice(save ? '已加密保存。启用的链经预检，下次启动生效。未验证出口。' :
          '编辑后请保存。仅支持 Mihomo 系列，启用的出口将加入指定策略组。');
      } catch (e) { notice(e.message); }
      finally { load.disabled = body.inert = false; }
    }
    load.onclick = () => {
      if (lib && !confirm('重新加载会丢弃未保存的编辑，继续？')) return;
      sync(false);
    };
    const sources = () => [...lib.resources, ...(snapshot.sources || [])];
    const byId = key => sources().find(r => r.id === key);
    function render() {
      const form = text('div', '');
      const cards = text('div', '');
      const chain = text('div', '');
      const search = field('搜索名称、地区、协议或标签');
      const save = button('保存资源与链', () => sync(true), true);
      const apply = button('保存并热更新', () => {
        if (confirm('将更新运行中的 Mihomo 配置，可能影响现有连接。已选出口将保留，未通过检查将尝试恢复。继续？')) sync(true, true);
      });
      const draw = () => {
        cards.replaceChildren();
        for (const r of sources()) {
          if (![r.name, r.country, r.protocol, ...(r.tags || [])].join(' ').toLowerCase()
            .includes(search.value.toLowerCase())) continue;
          if (/^(node|group):/.test(r.id)) {
            cards.append(row(text('b', r.name), text('span', '当前配置 · ' + r.protocol),
              button('加入链', () => {
                if (!edit) return create(r);
                edit.hops.push(r.id);
                render();
              })));
          } else cards.append(resourceCard(r, form));
        }
      };
      search.oninput = draw;
      body.replaceChildren(row(button('添加代理', () => importForm(form), true),
        button('手动添加', () => manual(form)), button('创建代理链', () => create(), true), save, apply),
        form, chain, text('h3', '代理资源'), search, cards);
      draw();
      if (edit) editChain(chain);
      body.append(text('h3', '已创建的链'));
      for (const c of lib.chains) body.append(row(text('b', c.name || '未命名'),
        text('span', c.hops.map(h => byId(h)?.name).join(' → ')),
        text('span', c.enabled ? '启用 · ' + c.group : '停用'),
        button('编辑', () => { edit = c; render(); }),
        button('复制', () => {
          edit = {...c, id: id(), name: c.name + ' 副本', hops: [...c.hops], enabled: false};
          lib.chains.push(edit); render();
        }), button('移除', () => {
          if (!confirm('移除这条代理链？')) return;
          lib.chains = lib.chains.filter(v => v !== c);
          if (edit === c) edit = null;
          render();
        })));
    }
    function importForm(form) {
      const input = field('在此粘贴链接或多行文本', '', 'password');
      const selectProto = select('缺省协议', [['', '无协议时请选择'], ...protocols.map(p => [p,p])]);
      const preview = text('div', '');
      let batch = '';
      let generation = 0;
      const parse = async () => {
        const request = ++generation;
        preview.replaceChildren();
        try {
          const content = (batch || input.value).trim();
          const doc = /^(?:\{|\[|#|-\s|\w+:\s)/.test(content) && !/^\[[a-f0-9:.]+\]:\d/i.test(content);
          let entries;
          if (doc) {
            if (!batch) throw Error('请直接粘贴完整 YAML / JSON 或从本地文件导入');
            entries = await api('/api/library', {method:'POST',
              body:JSON.stringify({content,protocol:selectProto.value})});
            if (request !== generation || !preview.isConnected) return;
            entries.forEach(entry => entry.id = id());
          } else entries = parseBatch(content, selectProto.value);
          for (const r of entries) preview.append(text('p', [r.name, r.protocol, r.server, r.port,
            r.secret ? '含认证' : '无认证', r.protocol === 'https' ? 'TLS · ' + (r.sni || r.server) : '',
            supported.includes(r.protocol) ? '' : '只可保存，暂不支持组链'].filter(Boolean).join(' · ')));
          preview.append(button('确认添加 ' + entries.length + ' 项', () => {
            lib.resources.push(...entries);
            if (edit && entries.length === 1) edit.hops.push(entries[0].id);
            render();
          },true));
        } catch (e) {if (request === generation) preview.textContent = e.message;}
      };
      const paste = raw => {batch = raw; input.value = '••••'; parse();};
      input.onpaste = e => {e.preventDefault(); paste(e.clipboardData.getData('text/plain'));};
      input.oninput = () => {batch = ''; parse();};
      selectProto.onchange = parse;
      const file = field('本地文本', '', 'file');
      file.onchange = async () => {
        const f = file.files[0];
        if (!f || f.size > 131072) return notice('请选择 128 KiB 以内的文本文件');
        paste(await f.text());
      };
      form.replaceChildren(text('p','每行一个链接。YAML 或 JSON 由本机路由管理服务预览。编辑链时，单个新资源将追加到链尾。'),
        row(selectProto, input, file), preview);
      input.focus();
    }
    function manual(form, r) {
      const proto = select('协议', [['', '请选择协议'], ...protocols.map(p => [p,p])], r?.protocol);
      const category = select('IP 类型', [
        ['unknown','未知类型'],['residential','住宅宽带'],['mobile','移动网络'],['commercial','商业宽带'],
        ['datacenter','数据中心'],['staticIsp','静态 ISP'],['dynamicResidential','动态住宅代理']
      ],r?.category || 'unknown');
      const expiry = field('到期时间（UTC）',r?.expiresAt?.slice(0,16) || '', 'datetime-local');
      const fields = Object.entries({name:'名称', server:'地址', port:'端口',username:'用户名',
        secret:'密码',sni:'HTTPS SNI',country:'地区',asn:'ASN',operatorName:'运营商',tags:'标签，用逗号分隔',notes:'备注'})
        .map(([key,label]) => [key, field(label, r?.[key] || '', ['secret','username'].includes(key) ? 'password' : 'text')]);
      const submit = () => {
        const vals = Object.fromEntries(fields.map(([k,f]) => [k,f.value]));
        const server = vals.server.includes(':') && !vals.server.startsWith('[') ? '['+vals.server+']' : vals.server;
        try {
          const credentials = vals.username || vals.secret ? encodeURIComponent(vals.username) + ':' +
            encodeURIComponent(vals.secret) + '@' : '';
          const parsed = parseLine(credentials + server + ':' + vals.port, proto.value);
          const obj = {...parsed,...vals,server:parsed.server,port:parsed.port,name:vals.name || parsed.name,
            tags:vals.tags.split(/[,，]/).map(v=>v.trim()).filter(Boolean)};
          obj.category = category.value;
          obj.expiresAt = expiry.value ? expiry.value + ':00Z' : '';
          if (r) Object.assign(r,obj,{id:r.id,enabled:r.enabled});
          else lib.resources.push(obj);
          render();
        } catch (e) {notice(e.message);}
      };
      const show = button('显示认证', () => {
        for (const [k,f] of fields) {
          if (k === 'secret' || k === 'username') f.type = f.type === 'password' ? 'text' : 'password';
        }
        show.textContent = show.textContent === '显示认证' ? '隐藏认证' : '显示认证';
      });
      form.replaceChildren(row(proto,...fields.map(f => f[1]),category, '到期时间（UTC）',expiry,show,button('确认修改',submit,true)));
    }
    function resourceCard(r, form) {
      const deps = lib.chains.filter(c => c.hops.includes(r.id)).map(c => c.name);
      const el = text('div', '', 'vx-card');
      el.append(text('strong',r.name),text('p',[r.protocol,r.country,r.server,r.port,
        r.secret?'已设认证':'无认证',deps.length?'关联链 · '+deps.join('、'):''].filter(Boolean).join(' · ')),
        row(button('编辑', () => manual(form, r)), button('单跳出口', () => create(r)),
          button('加入链', () => {if (!edit) return create(r);edit.hops.push(r.id);render();}),
          button('复制', () => {
            lib.resources.push({...r,id:id(),name:r.name+' 副本'});
            render();
          }),
          button(r.enabled?'停用':'启用', () => {r.enabled=!r.enabled;render();}),
          button('移除', () => {
            if (deps.length) return notice('请先解除代理链引用 · ' + deps.join('、'));
            if (!confirm('移除此资源？')) return;
            lib.resources = lib.resources.filter(v => v !== r); render();
          })));
      return el;
    }
    function create(r) {
      edit = {id:id(),name:r?.name || '',hops:r?[r.id]:[],enabled:false,group:''};
      lib.chains.push(edit);render();
    }
    function editChain(container) {
      const name = field('代理链名称',edit.name);
      name.oninput = () => { edit.name = name.value; };
      const group = select('目标策略组',[['','请选择策略组'],...(snapshot.groups||[]).map(g=>[g,g])],edit.group);
      group.onchange = () => {edit.group = group.value;};
      container.append(text('h3','本机 → 代理链 → 出口'),row(name, group,
        button(edit.enabled?'停用此链':'启用此链', () => {edit.enabled=!edit.enabled;render();}),
        button('完成编辑', () => {edit=null;render();})));
      const move = (from,to) => {
        if (to<0 || to>=edit.hops.length) return;
        edit.hops.splice(to,0,...edit.hops.splice(from,1));render();
      };
      edit.hops.forEach((key,i) => {
        const r = byId(key);
        const picker = select('更换节点',sources().map(v => [v.id,v.name+' · '+v.protocol]),key);
        picker.onchange = () => {edit.hops[i]=picker.value;render();};
        const card = row(text('b',i===edit.hops.length-1?'出口':i===0?'前置':'中转'),picker,
          text('span',r ? r.country || '地区未知' : '节点失效，请更换'),button('上移',()=>move(i,i-1)),button('下移',()=>move(i,i+1)),
          button('移除',()=>{edit.hops.splice(i,1);render();}));
        card.classList.add('vx-card');
        card.draggable=true;
        card.ondragstart = e => e.dataTransfer.setData('application/x-vynbox-hop', String(i));
        card.ondragover = e => e.preventDefault();
        card.ondrop = e => {
          e.preventDefault();
          const src = e.dataTransfer.getData('application/x-vynbox-hop');
          if (/^\d+$/.test(src) && +src<edit.hops.length) move(+src,i);
        };
        container.append(text('div','↓'),card);
      });
      container.append(text('p','从下方资源卡选择「加入链」。启用后请保存。'));
    }
  };
})();
