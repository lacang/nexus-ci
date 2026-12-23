/* 天枢 Nexus · 前端（原生 JS，无构建步骤） */
'use strict';

const $ = (sel, root = document) => root.querySelector(sel);
const $$ = (sel, root = document) => Array.from(root.querySelectorAll(sel));
const esc = (v) => String(v ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));

const safeGet = (k) => { try { return localStorage.getItem(k); } catch { return null; } };
const safeSet = (k, v) => { try { localStorage.setItem(k, v); } catch { /* ignore */ } };

const AGENT_FALLBACK = {
  hermes: { id: 'hermes', name: 'Hermes', role: '主助理', color: '#ffb454', can_chat: true },
  dsh: { id: 'dsh', name: 'DSH', role: '工程执行体', color: '#5eead4', can_chat: true },
  codex: { id: 'codex', name: 'Codex', role: '代码智能体', color: '#a78bfa', can_chat: false },
  ops: { id: 'ops', name: '运维', role: '系统守护', color: '#7dd3fc', can_chat: false },
};
const AGENT_ORDER = ['hermes', 'dsh', 'codex', 'ops'];

function newChat() {
  return { sessionId: null, sessions: null, messages: [], streaming: false, pending: null, attach: [], loadedFor: null, loading: false, activities: [] };
}

const state = {
  view: 'home',
  agents: {},
  tasks: null,
  devices: null,
  ops: null,
  notifications: null,
  currentAgent: safeGet('nexus.agent') || 'hermes',
  chats: { hermes: newChat(), dsh: newChat() },
  taskFilter: 'all',
  seq: 0,
  loginBusy: false,
};

function agentMeta(id) {
  return { ...(AGENT_FALLBACK[id] || { id, name: id, role: '', color: '#5eead4', can_chat: false }), ...(state.agents[id] || {}) };
}
function agentName(id) { return agentMeta(id).name; }
function agentColor(id) { return agentMeta(id).color || '#5eead4'; }

/* ---------------- 工具 ---------------- */
function timeAgo(ms) {
  if (!ms) return '—';
  const t = typeof ms === 'string' ? Date.parse(ms) : ms;
  if (!t || Number.isNaN(t)) return '—';
  const diff = Date.now() - t;
  if (diff < 0) {
    const fut = -diff;
    if (fut < 3600e3) return `${Math.max(1, Math.round(fut / 60e3))} 分钟后`;
    if (fut < 86400e3) return `${Math.round(fut / 3600e3)} 小时后`;
    return new Date(t).toLocaleDateString('zh-CN', { month: '2-digit', day: '2-digit' });
  }
  if (diff < 60e3) return '刚刚';
  if (diff < 3600e3) return `${Math.floor(diff / 60e3)} 分钟前`;
  if (diff < 86400e3) return `${Math.floor(diff / 3600e3)} 小时前`;
  if (diff < 2 * 86400e3) return '昨天';
  return new Date(t).toLocaleDateString('zh-CN', { month: '2-digit', day: '2-digit' });
}
function clock(ms) {
  if (!ms) return '';
  const d = new Date(ms);
  return d.toLocaleString('zh-CN', { month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit', hour12: false });
}
function fmtTokens(n) {
  if (n === null || n === undefined) return '—';
  if (n >= 1e8) return `${(n / 1e8).toFixed(2)} 亿`;
  if (n >= 1e4) return `${(n / 1e4).toFixed(1)} 万`;
  return String(n);
}
function fmtBytes(n) {
  if (!n && n !== 0) return '—';
  const gb = n / 1024 ** 3;
  if (gb >= 1) return `${gb.toFixed(1)} GB`;
  return `${(n / 1024 ** 2).toFixed(0)} MB`;
}
function toast(msg, ms = 2600) {
  const el = $('#toast');
  if (!el) return;
  el.textContent = msg;
  el.classList.remove('hidden');
  clearTimeout(toast._t);
  toast._t = setTimeout(() => el.classList.add('hidden'), ms);
}
function showLogin() {
  $('#app')?.classList.add('hidden');
  $('#login')?.classList.remove('hidden');
  setTimeout(() => $('#loginPass')?.focus(), 120);
}

async function api(path, opts = {}) {
  const { method = 'GET', body, signal } = opts;
  const init = { method, credentials: 'same-origin', signal, headers: {} };
  if (body !== undefined) {
    init.headers['Content-Type'] = 'application/json';
    init.body = JSON.stringify(body);
  }
  const res = await fetch(path, init);
  if (res.status === 401) { showLogin(); const e = new Error('未登录或登录已过期'); e.code = 401; throw e; }
  const data = await res.json().catch(() => ({}));
  if (!res.ok) {
    const e = new Error(data.detail || data.error || `请求失败（${res.status}）`);
    e.code = res.status;
    e.data = data;
    throw e;
  }
  return data;
}

/* ---------------- Markdown ---------------- */
function mdToHtml(text) {
  const src = String(text ?? '');
  const blocks = [];
  let s = src.replace(/```([\w.+#-]*)\n?([\s\S]*?)```/g, (m, lang, code) => {
    const i = blocks.length;
    blocks.push(`<div class="codeblock"><div class="codehead"><span>${esc(lang || 'code')}</span><button data-action="copy-code">复制</button></div><pre><code>${esc(code.replace(/\n$/, ''))}</code></pre></div>`);
    return `\u0000CODE${i}\u0000`;
  });
  s = esc(s);
  s = s.replace(/`([^`\n]+)`/g, '<code class="inline">$1</code>');
  s = s.replace(/\*\*([^*\n]+)\*\*/g, '<strong>$1</strong>');
  s = s.replace(/(^|[^*])\*([^*\n]+)\*(?!\*)/g, '$1<em>$2</em>');
  s = s.replace(/\[([^\]]+)\]\((https?:\/\/[^\s)]+)\)/g, '<a href="$2" target="_blank" rel="noopener noreferrer">$1</a>');
  const lines = s.split('\n');
  let html = '';
  let inList = false;
  let inCode = false;
  const closeList = () => { if (inList) { html += '</ul>'; inList = false; } };
  for (const raw of lines) {
    const line = raw;
    const codeMatch = line.match(/^\u0000CODE(\d+)\u0000$/);
    if (codeMatch) {
      closeList();
      // 代码块里 pre/code 内容已转义；块本身是受控 HTML
      html += `\u0001B${codeMatch[1]}\u0001`;
      continue;
    }
    if (/^\s*[-*]\s+/.test(line)) {
      if (!inList) { html += '<ul>'; inList = true; }
      html += `<li>${line.replace(/^\s*[-*]\s+/, '')}</li>`;
      continue;
    }
    closeList();
    if (/^#{1,3}\s+/.test(line)) {
      const lvl = line.match(/^#+/)[0].length;
      html += `<h${lvl}>${line.replace(/^#+\s+/, '')}</h${lvl}>`;
    } else if (/^&gt;\s?/.test(line)) {
      html += `<blockquote>${line.replace(/^&gt;\s?/, '')}</blockquote>`;
    } else if (line.trim() === '') {
      // skip, paragraphs handled by <br>
    } else {
      html += `<p>${line}</p>`;
    }
  }
  closeList();
  html = html.replace(/\u0001B(\d+)\u0001/g, (m, i) => blocks[Number(i)]);
  // 合并连续 <p> 为紧凑段落
  return html || '<p></p>';
}

function copyText(text) {
  if (navigator.clipboard && window.isSecureContext) {
    navigator.clipboard.writeText(text).then(() => toast('已复制')).catch(() => fallbackCopy(text));
  } else fallbackCopy(text);
}
function fallbackCopy(text) {
  const ta = document.createElement('textarea');
  ta.value = text; ta.style.position = 'fixed'; ta.style.opacity = '0';
  document.body.appendChild(ta); ta.select();
  try { document.execCommand('copy'); toast('已复制'); } catch { toast('复制失败'); }
  ta.remove();
}

/* ---------------- 列表渲染 ---------------- */
function dotClass(online) { return online ? 'online' : 'offline'; }
function statusText(a) {
  if (a.status === 'online') return '在线';
  if (a.status === 'offline') return '离线';
  return '未接入';
}
function agentChip(agent) {
  return `<span class="agent-chip" style="--accent-c:${agentColor(agent)}">${esc(agentName(agent))}</span>`;
}
function deviceIcon(type) {
  const icons = {
    server: '<rect x="3" y="4" width="18" height="7" rx="2"/><rect x="3" y="13" width="18" height="7" rx="2"/><path d="M7 7.5h.01M7 16.5h.01"/>',
    laptop: '<rect x="4" y="5" width="16" height="11" rx="2"/><path d="M2 19h20"/>',
    tv: '<rect x="3" y="5" width="18" height="12" rx="2"/><path d="M8 21h8M12 17v4"/>',
    chip: '<rect x="7" y="7" width="10" height="10" rx="2"/><path d="M9 3v4M15 3v4M9 17v4M15 17v4M3 9h4M3 15h4M17 9h4M17 15h4"/>',
  };
  return `<svg viewBox="0 0 24 24">${icons[type] || icons.server}</svg>`;
}

/* ---------------- 渲染：首页 ---------------- */
function renderHome() {
  const el = $('#view-home');
  const agents = AGENT_ORDER.map(agentMeta);
  const running = state.tasks?.active?.length ?? 0;
  const devices = state.devices?.devices || [];
  const onlineDevices = devices.filter((d) => d.online).length;
  const unread = state.notifications?.unread ?? 0;
  const h = new Date().getHours();
  const greet = h < 6 ? '夜深了' : h < 12 ? '上午好' : h < 14 ? '中午好' : h < 18 ? '下午好' : '晚上好';
  const onlineAgents = agents.filter((a) => a.status === 'online').length;

  const hero = `
    <div class="hero">
      <div class="hero-kicker">TIANSHU · NEXUS</div>
      <h1>${greet}，<em>一切尽在掌控</em></h1>
      <p>${onlineAgents} 个智能体在线 · ${onlineDevices}/${devices.length || 4} 台设备可探 · 数据均来自实时接口</p>
      <div class="hero-stats">
        <div class="stat-card ${running ? '' : ''}"><div class="stat-num">${running}<small>项</small></div><div class="stat-label">正在执行</div></div>
        <div class="stat-card"><div class="stat-num">${onlineAgents}<small>/${agents.length}</small></div><div class="stat-label">智能体在线</div></div>
        <div class="stat-card ${unread ? 'warn' : ''}"><div class="stat-num">${unread}<small>条</small></div><div class="stat-label">未读消息</div></div>
      </div>
    </div>`;

  const agentCards = agents.map((a) => {
    const on = a.status === 'online';
    const c = a.color || '#5eead4';
    const lat = typeof a.latency_ms === 'number' ? `${a.latency_ms} ms` : '';
    const statusLine = `${statusText(a)}${lat ? ' · ' + lat : ''}${a.running_count ? ' · 运行中 ' + a.running_count : ''}`;
    const current = a.current ? `当前任务：<b>${esc(a.current)}</b>` : esc(a.detail || '');
    const caps = (a.capabilities || []).slice(0, 6).map((x) => `<span>${esc(x)}</span>`).join('');
    let actions = '';
    if (a.can_chat) {
      actions = `<button class="btn primary" data-action="open-chat" data-agent="${a.id}">进入对话</button>
                 <button class="btn" data-action="agent-tasks" data-agent="${a.id}">看任务</button>`;
    } else if (a.id === 'ops') {
      actions = `<button class="btn" data-action="go-view" data-view="ops">查看运维</button>
                 <button class="btn" data-action="go-view" data-view="messages">消息中心</button>`;
    } else {
      actions = `<button class="btn" data-action="go-view" data-view="ops">查看接入状态</button>`;
    }
    return `
      <div class="card agent-card ${a.status === 'unavailable' ? 'unavailable' : ''}" style="--accent-c:${c}">
        <div class="agent-top">
          <div class="agent-orb">${esc(a.name.slice(0, 1))}</div>
          <div class="agent-titles">
            <div class="agent-name">${esc(a.name)} <span class="agent-role">${esc(a.role || '')}</span></div>
            <div class="agent-status"><i class="dot ${on ? 'online' : a.status === 'offline' ? 'offline' : ''}"></i>${esc(statusLine)}</div>
          </div>
          ${a.version ? `<span class="agent-version">v${esc(a.version)}</span>` : ''}
        </div>
        <div class="agent-current">${current || '暂无活动'}</div>
        ${caps ? `<div class="cap-tags">${caps}</div>` : ''}
        <div class="agent-actions">${actions}</div>
      </div>`;
  }).join('');

  const activeTasks = state.tasks?.active || [];
  const taskPreview = activeTasks.length
    ? activeTasks.slice(0, 3).map((t) => `
        <div class="mini-task" data-action="view-task" data-agent="${t.agent}" data-id="${esc(t.id)}" data-kind="${esc(t.kind || 'session')}">
          <i class="dot ${t.status === 'running' ? 'busy' : 'online'}"></i>
          <div class="mt-body"><div class="mt-title">${esc(t.title)}</div><div class="mt-sub">${esc(agentName(t.agent))} · ${esc(t.stage || t.status)} · ${esc(timeAgo(t.updated_at))}</div></div>
        </div>`).join('')
    : `<div class="empty" style="padding:16px;border:0">当前没有运行中的任务</div>`;

  const deviceStrip = devices.map((d) => `
    <button class="device-mini" data-action="go-view" data-view="devices" style="text-align:left">
      ${deviceIcon(d.id === 'server' ? 'server' : d.id === 'mac' ? 'laptop' : d.id === 'mitv' ? 'tv' : 'chip')}
      <div style="min-width:0;flex:1">
        <div class="dm-name"><i class="dot ${dotClass(d.online)}" style="margin-right:4px"></i>${esc(d.name)}</div>
        <div class="dm-state">${esc(d.online ? '在线' : '离线/待机')}</div>
      </div>
    </button>`).join('');

  el.innerHTML = `
    ${hero}
    <div class="sec-head"><h2>智能体</h2><span class="sec-sub">实时状态 · 独立适配</span></div>
    <div class="agent-list">${agentCards}</div>
    <div class="sec-head"><h2>正在执行</h2><button class="sec-sub link" data-action="go-view" data-view="tasks">全部任务 →</button></div>
    <div class="card">${taskPreview}</div>
    <div class="sec-head"><h2>设备</h2><button class="sec-sub link" data-action="go-view" data-view="devices">设备中心 →</button></div>
    <div class="device-strip">${deviceStrip || '<div class="empty">暂无设备数据</div>'}</div>
    <div style="text-align:center;margin-top:20px"><button class="retry-btn" data-action="logout">退出登录</button></div>
    <div style="height:12px"></div>`;
}

/* ---------------- 渲染：对话 ---------------- */
function renderChatHeader() {
  const agent = state.currentAgent;
  const chat = state.chats[agent];
  $('#chatAgentSwitch').innerHTML = AGENT_ORDER.map((id) => {
    const a = agentMeta(id);
    const disabled = !a.can_chat;
    return `<button class="agent-pill ${id === agent ? 'active' : ''}" style="--pill-c:${agentColor(id)}" data-action="switch-agent" data-agent="${id}" ${disabled ? 'disabled' : ''}>${esc(a.name)}</button>`;
  }).join('');
  const sess = (chat.sessions || []).find((s) => s.id === chat.sessionId);
  $('#chatTitle').textContent = chat.sessionId
    ? `${sess?.title || '会话'}${sess?.live ? ' · 运行中' : ''}${chat.streaming ? ' · 生成中' : ''}`
    : `${agentName(agent)} · 新会话`;
  $('#chatInput').placeholder = `给 ${agentName(agent)} 发消息…`;
  const sendBtn = $('#btnSend');
  if (chat.streaming) {
    sendBtn.classList.add('stop');
    sendBtn.innerHTML = '<svg viewBox="0 0 24 24"><rect x="6" y="6" width="12" height="12" rx="2"/></svg>';
    sendBtn.setAttribute('aria-label', '停止生成');
  } else {
    sendBtn.classList.remove('stop');
    sendBtn.innerHTML = '<svg viewBox="0 0 24 24"><path d="M12 19V5"/><path d="m5 12 7-7 7 7"/></svg>';
    sendBtn.setAttribute('aria-label', '发送');
  }
  const attach = $('#attachPreview');
  if (chat.attach.length) {
    attach.classList.remove('hidden');
    attach.innerHTML = chat.attach.map((im, i) => `<div class="attach-item"><img src="${im.preview}" alt=""><button data-action="remove-attach" data-idx="${i}" aria-label="移除">✕</button></div>`).join('');
  } else attach.classList.add('hidden');
}

function renderChatMessages(autoscroll = false) {
  const agent = state.currentAgent;
  const chat = state.chats[agent];
  const box = $('#chatMessages');
  if (!box) return;
  const nearBottom = box.scrollHeight - box.scrollTop - box.clientHeight < 120;
  const c = agentColor(agent);
  const parts = [];
  if (chat.loading) {
    parts.push('<div class="empty" style="border:0"><span class="spinner"></span> 正在读取会话…</div>');
  } else if (!chat.messages.length && !chat.pending) {
    parts.push(`<div class="empty" style="border:0;padding:36px 14px">
      <div style="font-size:28px;margin-bottom:8px">◈</div>
      ${chat.sessionId ? '这段会话还没有消息，直接输入开始对话。' : '还没有对话，输入消息会自动开启新会话。'}<br>
      <span class="faint" style="font-size:11px">由 ${esc(agentName(agent))} 真实接入，任务在服务端持续执行。</span>
    </div>`);
  }
  chat.messages.forEach((m, idx) => {
    if (m.role === 'user') {
      parts.push(`<div class="msg user">
        <div class="bubble">${esc(m.text)}${m.images?.length ? `<div style="margin-top:6px;display:flex;gap:6px;flex-wrap:wrap">${m.images.map((im) => `<img src="${im.url}" alt="" style="max-width:120px;border-radius:10px">`).join('')}</div>` : ''}</div>
      </div>`);
    } else {
      parts.push(`<div class="msg assistant" style="--accent-c:${c}">
        <div class="avatar">${esc(agentName(agent).slice(0, 1))}</div>
        <div class="body">
          <div class="bubble md">${mdToHtml(m.text)}</div>
          <div class="meta"><span>${clock(m.ts)}</span>
            <button data-action="copy-msg" data-agent="${agent}" data-idx="${idx}">复制</button>
            ${idx === chat.messages.length - 1 && !chat.streaming ? `<button data-action="regen" data-agent="${agent}">重新生成</button>` : ''}
          </div>
        </div>
      </div>`);
    }
  });
  if (chat.pending) {
    const p = chat.pending;
    const body = p.text ? `<div class="bubble md">${mdToHtml(p.text)}</div>` : `<div class="bubble md" style="min-height:22px"></div>`;
    parts.push(`<div class="msg assistant streaming" style="--accent-c:${c}">
      <div class="avatar">${esc(agentName(agent).slice(0, 1))}</div>
      <div class="body">
        ${body}
        ${p.error ? `<div class="err-box">${esc(p.error)}</div>` : ''}
        ${(p.status || p.tools?.length) ? `<div class="live-line"><i class="ldot"></i>${esc(p.status || '处理中')}</div>` : ''}
        ${(p.tools || []).map((t) => `<span class="tool-chip">${esc(t)}</span>`).join('')}
      </div>
    </div>`);
  }
  box.innerHTML = parts.join('');
  if (autoscroll || nearBottom) {
    requestAnimationFrame(() => { box.scrollTop = box.scrollHeight; });
  }
}

let _chatRenderQueued = false;
function scheduleChatRender() {
  if (_chatRenderQueued) return;
  _chatRenderQueued = true;
  requestAnimationFrame(() => {
    _chatRenderQueued = false;
    if (state.view === 'chat') { renderChatMessages(true); renderChatHeader(); }
  });
}

async function ensureChat(agent, opts = {}) {
  const chat = state.chats[agent];
  if (!chat) return;
  if (!chat.sessions || opts.refreshSessions) {
    try {
      const res = await api(`api/agents/${agent}/sessions`);
      chat.sessions = res.sessions || [];
    } catch (e) {
      if (e.code !== 401) toast(`会话列表加载失败：${e.message}`);
      chat.sessions = chat.sessions || [];
    }
  }
  if (opts.sessionId) {
    if (chat.streaming) { toast('当前会话正在生成，请先停止或等待完成'); return; }
    chat.sessionId = opts.sessionId;
    chat.loadedFor = null;
  }
  if (!chat.sessionId && chat.sessions.length && !opts.newOnly) chat.sessionId = chat.sessions[0].id;
  if (chat.sessionId && (chat.loadedFor !== chat.sessionId || opts.forceMessages)) {
    await loadChatMessages(agent, chat.sessionId);
  }
  renderChatHeader();
  renderChatMessages(true);
}

async function loadChatMessages(agent, sid) {
  const chat = state.chats[agent];
  chat.loading = true;
  renderChatMessages();
  try {
    const res = await api(`api/agents/${agent}/sessions/${encodeURIComponent(sid)}/messages`);
    chat.messages = res.messages || [];
    chat.activities = res.activities || [];
    chat.loadedFor = sid;
  } catch (e) {
    if (e.code !== 401) toast(`消息加载失败：${e.message}`);
    chat.messages = [];
    chat.loadedFor = sid;
  } finally {
    chat.loading = false;
  }
}

async function createChatSession(agent) {
  const chat = state.chats[agent];
  const res = await api(`api/agents/${agent}/sessions`, { method: 'POST', body: { title: '新会话' } });
  const s = res.session;
  chat.sessionId = s.id;
  chat.messages = [];
  chat.loadedFor = s.id;
  chat.activities = [];
  chat.sessions = [s, ...(chat.sessions || []).filter((x) => x.id !== s.id)];
  return s;
}

function switchAgent(agent) {
  if (!state.chats[agent] || !agentMeta(agent).can_chat) return;
  state.currentAgent = agent;
  safeSet('nexus.agent', agent);
  renderChatHeader();
  renderChatMessages(true);
  ensureChat(agent);
}

async function openChat(agent, sessionId = null) {
  if (!agentMeta(agent).can_chat) { toast(`${agentName(agent)} 当前未接入对话`); return; }
  state.currentAgent = agent;
  safeSet('nexus.agent', agent);
  if (sessionId) {
    const chat = state.chats[agent];
    chat.sessionId = sessionId;
    chat.loadedFor = null;
  }
  await setView('chat');
}

async function streamChat(agent, sid, payload, onEvent) {
  const res = await fetch(`api/agents/${agent}/sessions/${encodeURIComponent(sid)}/message`, {
    method: 'POST', credentials: 'same-origin',
    headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(payload),
  });
  if (res.status === 401) { showLogin(); throw new Error('未登录或登录已过期'); }
  if (!res.ok) {
    let d = {};
    try { d = await res.json(); } catch { /* ignore */ }
    throw new Error(d.detail || d.error || `发送失败（${res.status}）`);
  }
  const reader = res.body.getReader();
  const dec = new TextDecoder();
  let buf = '';
  while (true) {
    const { done, value } = await reader.read();
    if (done) break;
    buf += dec.decode(value, { stream: true });
    let idx;
    while ((idx = buf.indexOf('\n\n')) >= 0) {
      const frame = buf.slice(0, idx);
      buf = buf.slice(idx + 2);
      for (const line of frame.split('\n')) {
        if (line.startsWith('data:')) {
          try { onEvent(JSON.parse(line.slice(5).trim())); } catch { /* ignore */ }
        }
      }
    }
  }
}

async function sendMessage() {
  const agent = state.currentAgent;
  const chat = state.chats[agent];
  if (chat.streaming) return;
  const input = $('#chatInput');
  const text = input.value.trim();
  const images = chat.attach.slice();
  if (!text && !images.length) return;
  if (!chat.sessionId) {
    try { await createChatSession(agent); } catch (e) { toast(`新建会话失败：${e.message}`); return; }
  }
  if (!chat.sessionId) return;
  chat.messages.push({ role: 'user', text: text || '［图片］', images: images.map((i) => ({ url: i.preview })), ts: Date.now() });
  chat.pending = { role: 'assistant', text: '', status: '正在连接…', tools: [], error: null, ts: Date.now() };
  chat.streaming = true;
  chat.attach = [];
  input.value = '';
  autoGrow();
  renderChatHeader();
  renderChatMessages(true);
  const sid = chat.sessionId;
  const agentLocal = agent;
  let gotDone = false;
  try {
    await streamChat(agentLocal, sid, {
      text,
      images: images.map((i) => ({ data: i.data, mediaType: i.mediaType, name: i.name })),
    }, (ev) => {
      const c = state.chats[agentLocal];
      const p = c.pending;
      if (!p) return;
      if (ev.type === 'delta') {
        p.text += ev.text || '';
        p.status = '';
        scheduleChatRender();
      } else if (ev.type === 'status') {
        p.status = ev.stage || '';
        scheduleChatRender();
      } else if (ev.type === 'tool') {
        const label = ev.phase === 'started' ? `正在调用 ${ev.name || '工具'}` : `工具完成 · ${ev.name || ''}`;
        p.status = label;
        p.tools = [...(p.tools || []), label].slice(-4);
        scheduleChatRender();
      } else if (ev.type === 'done') {
        gotDone = true;
        let finalText = p.text || ev.text || '';
        if (p.error) finalText = `${finalText}\n\n> ⚠️ ${p.error}`.trim();
        if (!finalText) finalText = '（已停止或本轮未产生文本）';
        c.messages.push({ role: 'assistant', text: finalText, ts: Date.now() });
        c.pending = null;
        c.streaming = false;
        scheduleChatRender();
        refreshAfterSend(agentLocal);
      } else if (ev.type === 'error') {
        p.error = ev.message || '运行出错';
        p.status = '';
        scheduleChatRender();
      }
    });
  } catch (e) {
    if (chat.pending) { chat.pending.error = e.message; chat.pending.status = ''; }
  } finally {
    const c = state.chats[agentLocal];
    if (c.streaming) {
      const p = c.pending;
      if (p) {
        if (p.text) {
          c.messages.push({ role: 'assistant', text: `${p.text}${p.error ? `\n\n> ⚠️ ${p.error}` : ''}`, ts: Date.now() });
        } else if (p.error) {
          c.messages.push({ role: 'assistant', text: `⚠️ ${p.error}`, ts: Date.now() });
        } else {
          c.messages.push({ role: 'assistant', text: '（连接已结束，未收到回复）', ts: Date.now() });
        }
      }
      c.pending = null;
      c.streaming = false;
    }
    renderChatHeader();
    renderChatMessages(true);
  }
}

async function refreshAfterSend(agent) {
  const chat = state.chats[agent];
  try {
    const res = await api(`api/agents/${agent}/sessions`);
    chat.sessions = res.sessions || [];
    if (state.view === 'chat' && state.currentAgent === agent) renderChatHeader();
  } catch { /* ignore */ }
}

async function stopGeneration() {
  const agent = state.currentAgent;
  const chat = state.chats[agent];
  if (!chat.streaming || !chat.sessionId) return;
  if (chat.pending) { chat.pending.status = '正在请求停止…'; renderChatMessages(true); }
  try {
    await api(`api/agents/${agent}/sessions/${encodeURIComponent(chat.sessionId)}/stop`, { method: 'POST', body: {} });
    toast('已发送停止请求');
  } catch (e) {
    toast(e.message);
    if (chat.pending) { chat.pending.status = ''; renderChatMessages(true); }
  }
}

function autoGrow() {
  const ta = $('#chatInput');
  if (!ta) return;
  ta.style.height = 'auto';
  ta.style.height = `${Math.min(118, Math.max(40, ta.scrollHeight))}px`;
}

async function attachImage(file) {
  if (!file) return;
  if (!file.type.startsWith('image/')) { toast('仅支持图片附件'); return; }
  if (file.size > 8 * 1024 * 1024) { toast('单张图片不能超过 8MB'); return; }
  const dataUrl = await new Promise((resolve, reject) => {
    const fr = new FileReader();
    fr.onload = () => resolve(String(fr.result));
    fr.onerror = () => reject(new Error('读取图片失败'));
    fr.readAsDataURL(file);
  });
  const chat = state.chats[state.currentAgent];
  chat.attach.push({ data: dataUrl.split(',')[1], mediaType: file.type || 'image/png', name: file.name || 'image', preview: dataUrl });
  renderChatHeader();
}

async function openSessionsSheet() {
  const agent = state.currentAgent;
  const chat = state.chats[agent];
  if (chat.streaming) { toast('正在生成中，完成后再切换会话'); return; }
  openSheet('会话历史', `<div class="empty" style="border:0"><span class="spinner"></span></div>`);
  try {
    const res = await api(`api/agents/${agent}/sessions`);
    chat.sessions = res.sessions || [];
  } catch (e) { toast(e.message); }
  const list = (chat.sessions || []).map((s) => `
    <button class="session-item ${s.id === chat.sessionId ? 'current' : ''}" data-action="switch-session" data-agent="${agent}" data-sid="${esc(s.id)}">
      <i class="dot ${s.live ? 'busy' : ''}"></i>
      <div class="si-body">
        <div class="si-title">${esc(s.title || '未命名会话')}</div>
        <div class="si-sub">${s.live ? '运行中 · ' : ''}${timeAgo(s.updated_at)}${s.message_count ? ' · ' + s.message_count + ' 条消息' : ''}</div>
      </div>
    </button>`).join('') || '<div class="empty">暂无历史会话</div>';
  $('#sheetBody').innerHTML = `
    <button class="btn primary" data-action="new-session" style="margin-bottom:12px">＋ 新建会话</button>
    <div>${list}</div>`;
}

/* ---------------- 渲染：任务 ---------------- */
async function loadTasks(force = false) {
  try {
    state.tasks = await api(`api/tasks${force ? '?force=true' : ''}`);
    if (state.view === 'tasks') renderTasks();
    if (state.view === 'home') {
      // 首页也顺带刷新统计
      const agents = await api('api/agents');
      state.agents = Object.fromEntries(agents.agents.map((a) => [a.id, a]));
      if (state.view === 'home') renderHome();
    }
  } catch (e) {
    if (e.code !== 401 && state.view === 'tasks') $('#view-tasks').innerHTML = errorBox(e.message, 'tasks');
  }
}

function filterByAgent(list) {
  if (state.taskFilter === 'all') return list;
  return list.filter((x) => x.agent === state.taskFilter);
}

function renderTasks() {
  const el = $('#view-tasks');
  const data = state.tasks;
  if (!data) { el.innerHTML = `<div class="empty" style="margin-top:24px"><span class="spinner"></span> 正在读取任务…</div>`; return; }
  const active = filterByAgent(data.active || []);
  const scheduled = filterByAgent(data.scheduled || []);
  const history = filterByAgent(data.history || []);
  const errs = Object.entries(data.errors || {}).filter(([, v]) => v).map(([k, v]) => `${k === 'hermes' ? 'Hermes' : 'DSH'}：${v}`);
  const filter = `<div class="agent-switch" style="padding:2px 0 12px">
    ${['all', 'hermes', 'dsh'].map((k) => `<button class="agent-pill ${state.taskFilter === k ? 'active' : ''}" style="--pill-c:${k === 'all' ? 'var(--accent)' : agentColor(k)}" data-action="task-filter" data-filter="${k}">${k === 'all' ? '全部' : agentName(k)}</button>`).join('')}
  </div>`;

  const activeHtml = active.length ? active.map((t) => `
    <div class="card task-card">
      <div class="task-top">
        ${agentChip(t.agent)}<span class="stage-pill running"><i class="dot busy"></i>${esc(t.stage || '执行中')}</span>
        <span style="margin-left:auto;font-size:10px;color:var(--faint)">${t.kind === 'job' ? '定时任务' : '会话'}</span>
      </div>
      <div class="task-title">${esc(t.title)}</div>
      <div class="task-detail">${esc(t.detail || '')}</div>
      <div class="task-foot">
        <span class="task-time">更新于 ${esc(timeAgo(t.updated_at))}</span>
        <div class="task-actions">
          <button class="btn small" data-action="view-task" data-agent="${t.agent}" data-id="${esc(t.id)}" data-kind="${esc(t.kind || 'session')}">详情</button>
          ${t.can_stop ? `<button class="btn small danger" data-action="stop-task" data-agent="${t.agent}" data-id="${esc(t.id)}" data-title="${esc(t.title)}">停止</button>` : ''}
        </div>
      </div>
    </div>`).join('') : `<div class="empty">当前没有运行中的任务。<br><span class="faint" style="font-size:11px">定时任务与会话在服务器端独立继续，手机退出不受影响。</span></div>`;

  const cronHtml = scheduled.length ? scheduled.map((j) => `
    <div class="cron-item">
      ${agentChip(j.agent)}
      <div class="cron-body">
        <div class="cron-title">${esc(j.title)}</div>
        <div class="cron-sub">${esc(j.schedule || '手动')}${j.last_status ? ' · 上次 ' + esc(j.last_status) : ''}${j.last_error ? ' · ' + esc(j.last_error) : ''}</div>
      </div>
      <span class="cron-state ${j.running ? '' : j.last_status === 'ok' ? 'ok' : j.last_status && j.last_status !== 'ok' ? 'err' : ''}">${j.running ? '执行中' : j.enabled ? (j.last_status === 'ok' ? '正常' : j.last_status ? esc(j.last_status) : '已启用') : '已暂停'}</span>
      ${j.agent === 'hermes' ? `<button class="icon-btn" style="width:28px;height:28px" data-action="view-task" data-agent="hermes" data-id="${esc(j.id)}" data-kind="job" aria-label="详情"><svg viewBox="0 0 24 24"><path d="m9 6 6 6-6 6"/></svg></button>` : ''}
    </div>`).join('') : `<div class="empty" style="padding:16px">没有可展示的定时任务</div>`;

  const histHtml = history.length ? history.map((s) => `
    <div class="mini-task">
      ${agentChip(s.agent)}
      <div class="mt-body">
        <div class="mt-title">${esc(s.title || '未命名会话')}</div>
        <div class="mt-sub">${esc(s.state || '')} · ${esc(timeAgo(s.updated_at))}${s.tool_count ? ' · ' + s.tool_count + ' 次工具调用' : ''}</div>
      </div>
      <button class="btn small" data-action="open-session" data-agent="${s.agent}" data-sid="${esc(s.id)}">打开</button>
    </div>`).join('') : `<div class="empty" style="padding:16px">暂无历史任务</div>`;

  el.innerHTML = `
    <div class="hero" style="padding-bottom:2px">
      <div class="hero-kicker">TASKS</div>
      <h1>全局任务</h1>
      <p>只展示真实阶段与事件，不伪造进度百分比。</p>
    </div>
    ${errs.length ? `<div class="err-box" style="margin-bottom:10px">部分上游不可达：${esc(errs.join('；'))}</div>` : ''}
    ${filter}
    <div class="sec-head" style="margin-top:4px"><h2>正在执行 <span class="faint" style="font-weight:400;font-size:12px">${active.length}</span></h2><button class="sec-sub link" data-action="refresh-tasks">刷新</button></div>
    <div class="task-list">${activeHtml}</div>
    <div class="sec-head"><h2>定时任务 <span class="faint" style="font-weight:400;font-size:12px">${scheduled.length}</span></h2></div>
    <div class="card">${cronHtml}</div>
    <div class="sec-head"><h2>最近任务</h2></div>
    <div class="card">${histHtml}</div>
    <div style="height:8px"></div>`;
}

async function openTaskDetail(agent, id, kind = 'session') {
  openSheet('任务详情', `<div class="empty" style="border:0"><span class="spinner"></span> 读取真实事件…</div>`);
  try {
    const d = await api(`api/tasks/${agent}/${encodeURIComponent(id)}?kind=${encodeURIComponent(kind)}`);
    $('#sheetTitle').textContent = d.title || '任务详情';
    const timeline = (d.timeline || []).map((t) => `
      <div class="timeline-item">
        <i class="tl-dot ${esc(t.type || '')}"></i>
        <div class="tl-body">
          <div class="tl-label">${esc(t.label || t.type || '')}</div>
          ${t.text ? `<div class="tl-text">${esc(t.text)}</div>` : ''}
          <div class="tl-time">${esc(clock(t.ts))}${t.seq !== undefined ? ' · #' + esc(t.seq) : ''}</div>
        </div>
      </div>`).join('') || '<div class="empty">暂无可展示的时间线事件</div>';
    let extra = '';
    if (d.kind === 'job' && d.job) {
      const j = d.job;
      extra = `<div class="card" style="margin-bottom:12px">
        <div class="kv-row"><span class="k">调度</span><span class="v mono">${esc(j.schedule || '—')}</span></div>
        <div class="kv-row"><span class="k">状态</span><span class="v ${j.enabled ? 'ok' : ''}">${j.enabled ? '已启用' : '已暂停'}</span></div>
        <div class="kv-row"><span class="k">上次状态</span><span class="v ${j.last_status === 'ok' ? 'ok' : j.last_status ? 'bad' : ''}">${esc(j.last_status || '无记录')}</span></div>
        <div class="kv-row"><span class="k">上次错误</span><span class="v">${esc(j.last_error || '无')}</span></div>
        <div class="kv-row"><span class="k">上次运行</span><span class="v">${esc(clock(j.last_run_at) || '—')}</span></div>
        <div class="kv-row"><span class="k">下次运行</span><span class="v">${esc(clock(j.next_run_at) || '—')}</span></div>
      </div>`;
    }
    if (d.jobs && d.jobs.length) {
      extra += `<div class="sec-head" style="margin-top:6px"><h2>后台作业</h2></div><div class="card" style="margin-bottom:12px">${d.jobs.map((j) => `
        <div class="kv-row"><span class="k">${esc(j.label || j.kind || 'job')}</span><span class="v">${esc(j.status || '')}</span></div>`).join('')}</div>`;
    }
    if (d.todos && d.todos.length) {
      extra += `<div class="sec-head" style="margin-top:6px"><h2>任务清单</h2></div><div class="card" style="margin-bottom:12px">${d.todos.map((t) => `
        <div class="kv-row"><span class="k">${t.status === 'completed' ? '✓' : t.status === 'in_progress' ? '◐' : '○'} ${esc(t.content || t.title || '')}</span><span class="v">${esc(t.status || '')}</span></div>`).join('')}</div>`;
    }
    const openBtn = d.session ? `<button class="btn primary" style="margin-bottom:12px" data-action="open-session" data-agent="${d.agent}" data-sid="${esc(d.id)}">在对话中打开</button>` : '';
    $('#sheetBody').innerHTML = `${openBtn}${extra}
      <div class="sec-head" style="margin-top:6px"><h2>事件时间线</h2><span class="sec-sub">${(d.timeline || []).length} 条</span></div>
      <div class="card">${timeline}</div>`;
  } catch (e) {
    $('#sheetBody').innerHTML = `<div class="err-box">${esc(e.message)}</div>`;
  }
}

async function stopTask(agent, id, title) {
  if (!window.confirm(`确认停止「${title}」？\n这会影响服务器上正在运行的任务。`)) return;
  try {
    await api(`api/agents/${agent}/sessions/${encodeURIComponent(id)}/stop`, { method: 'POST', body: {} });
    toast('已发送停止请求');
    await loadTasks(true);
  } catch (e) {
    toast(e.message);
  }
}

/* ---------------- 渲染：设备 ---------------- */
async function loadDevices(force = false) {
  try {
    state.devices = await api(`api/devices${force ? '?force=true' : ''}`);
    if (state.view === 'devices') renderDevices();
  } catch (e) {
    if (e.code !== 401 && state.view === 'devices') $('#view-devices').innerHTML = errorBox(e.message, 'devices');
  }
}

function renderDevices() {
  const el = $('#view-devices');
  const data = state.devices;
  if (!data) { el.innerHTML = `<div class="empty" style="margin-top:24px"><span class="spinner"></span> 正在探测设备…</div>`; return; }
  const cards = (data.devices || []).map((d) => {
    let kv = '';
    try {
      if (d.id === 'server' && d.detail?.online) {
        kv = `<dl class="device-kv">
          <dt>内核</dt><dd>${esc(d.detail.kernel || '—')}</dd>
          <dt>启动时间</dt><dd>${esc(d.detail.boot || '—')}</dd>
          <dt>CPU 负载</dt><dd class="mono">${(d.detail.load || []).map((x) => x.toFixed(2)).join(' / ')}</dd>
          <dt>磁盘</dt><dd class="mono">${esc(d.detail.disk_pct || '—')}%</dd>
        </dl>`;
      } else if (d.id === 'mac' && d.detail?.online) {
        kv = `<dl class="device-kv"><dt>系统</dt><dd>macOS ${esc(d.detail.macos || '—')}</dd><dt>型号</dt><dd>${esc(d.detail.model || '—')}</dd><dt>运行时长</dt><dd>${esc((d.detail.uptime || '').replace(/^\s*up\s*/, ''))}</dd></dl>`;
      } else if (d.id === 'mitv') {
        kv = `<dl class="device-kv"><dt>接入方式</dt><dd>现有 MiTV 云桥（只读探测）</dd><dt>状态</dt><dd>${esc(d.online ? '可控制' : (d.detail?.error || '无响应'))}</dd></dl>`;
      } else if (d.id === 'zero') {
        kv = `<dl class="device-kv"><dt>阶段</dt><dd>${esc(d.summary || '—')}</dd><dt>接入方式</dt><dd>设备到手后经 Hermes 协议接入</dd></dl>`;
      }
    } catch { /* ignore */ }
    return `<div class="card device-card">
      <div class="device-head">
        <div class="device-icon">${deviceIcon(d.id === 'server' ? 'server' : d.id === 'mac' ? 'laptop' : d.id === 'mitv' ? 'tv' : 'chip')}</div>
        <div style="min-width:0;flex:1">
          <div class="device-name"><i class="dot ${dotClass(d.online)}"></i>${esc(d.name)}</div>
          <div class="device-type">${esc(d.type || '')} · ${esc(d.subtitle || '')}</div>
        </div>
      </div>
      <div class="device-summary">${esc(d.summary || '')}</div>
      ${kv}
    </div>`;
  }).join('');
  el.innerHTML = `
    <div class="hero" style="padding-bottom:2px">
      <div class="hero-kicker">DEVICES</div>
      <h1>设备中心</h1>
      <p>复用现有设备接口；高风险操作未在本原型开放（保留确认与审计位）。</p>
    </div>
    <div class="sec-head" style="margin-top:8px"><h2>我的设备</h2><button class="sec-sub link" data-action="refresh-devices">重新探测</button></div>
    <div class="device-list">${cards || '<div class="empty">暂无设备</div>'}</div>
    <div class="faint" style="font-size:10.5px;text-align:center;margin-top:14px">探测时间 ${clock(data.fetched_at)} · 结果缓存 20 秒</div>
    <div style="height:8px"></div>`;
}

/* ---------------- 渲染：运维 ---------------- */
async function loadOps() {
  try {
    state.ops = await api('api/ops');
    if (state.view === 'ops') renderOps();
    if (state.ops.notification_unread !== undefined) {
      const badge = $('#msgBadge');
      badge.textContent = String(state.ops.notification_unread);
      badge.classList.toggle('hidden', !state.ops.notification_unread);
    }
  } catch (e) {
    if (e.code !== 401 && state.view === 'ops') $('#view-ops').innerHTML = errorBox(e.message, 'ops');
  }
}

function barClass(pct) { return pct >= 90 ? 'bad' : pct >= 75 ? 'warn' : ''; }

function renderOps() {
  const el = $('#view-ops');
  const d = state.ops;
  if (!d) { el.innerHTML = `<div class="empty" style="margin-top:24px"><span class="spinner"></span> 正在汇总运维数据…</div>`; return; }
  const host = d.host || {};
  let hostHtml;
  if (host.online) {
    const load1 = host.load?.[0] ?? 0;
    const cpuPct = Math.min(100, Math.round((load1 / Math.max(1, host.ncpu || 1)) * 100));
    const memPct = host.mem_total ? Math.round((host.mem_used / host.mem_total) * 100) : 0;
    const diskPct = Number(host.disk_pct) || 0;
    hostHtml = `
      <div class="metric-grid">
        <div class="card metric-card">
          <div class="metric-label">CPU 负载</div>
          <div class="metric-value">${load1.toFixed(2)}<small>/ ${host.ncpu || '?'} 核</small></div>
          <div class="metric-sub">1 分钟均值 · 5 分钟 ${(host.load?.[1] ?? 0).toFixed(2)}</div>
          <div class="bar ${barClass(cpuPct)}"><i style="width:${cpuPct}%"></i></div>
        </div>
        <div class="card metric-card">
          <div class="metric-label">内存</div>
          <div class="metric-value">${memPct}<small>%</small></div>
          <div class="metric-sub">${fmtBytes(host.mem_used)} / ${fmtBytes(host.mem_total)}</div>
          <div class="bar ${barClass(memPct)}"><i style="width:${memPct}%"></i></div>
        </div>
        <div class="card metric-card">
          <div class="metric-label">磁盘</div>
          <div class="metric-value">${diskPct}<small>%</small></div>
          <div class="metric-sub">可用 ${fmtBytes(host.disk_avail)} / ${fmtBytes(host.disk_total)}</div>
          <div class="bar ${barClass(diskPct)}"><i style="width:${Math.min(100, diskPct)}%"></i></div>
        </div>
        <div class="card metric-card">
          <div class="metric-label">主机</div>
          <div class="metric-value" style="font-size:15px;margin-top:7px">${esc(host.kernel || 'Linux')}</div>
          <div class="metric-sub">启动于 ${esc(host.boot || '—')}</div>
          <div class="metric-sub">${esc(host.ncpu || '?')} 核 · 采集于 ${clock(d.fetched_at)}</div>
        </div>
      </div>`;
  } else {
    hostHtml = `<div class="err-box">主机指标不可达：${esc(host.error || '未知错误')}</div>`;
  }

  const agentRows = (d.agents || []).map((a) => `
    <div class="kv-row">
      <span class="k"><i class="dot ${a.status === 'online' ? 'online' : 'offline'}" style="margin-right:6px"></i>${esc(a.name)} <span class="faint" style="font-size:10.5px">${esc(a.role || '')}</span></span>
      <span class="v ${a.status === 'online' ? 'ok' : 'bad'}">${esc(a.status === 'online' ? '在线' : '离线')}${typeof a.latency_ms === 'number' ? ` · ${a.latency_ms} ms` : ''}</span>
    </div>`).join('');

  const u = d.usage || {};
  const hu = u.hermes;
  const du = u.dsh;
  const usageHtml = `
    <div class="usage-two">
      <div class="usage-box">
        <div class="u-name"><i class="dot" style="background:var(--hermes)"></i>Hermes 用量</div>
        ${hu ? `<div class="u-main">${fmtTokens(hu.input + hu.output)}<span style="font-size:10px;color:var(--muted);font-weight:400"> tokens</span></div>
          <div class="u-sub">输入 ${fmtTokens(hu.input)} · 输出 ${fmtTokens(hu.output)} · 缓存读 ${fmtTokens(hu.cache_read)}<br>估算费用 $${Number(hu.cost_usd || 0).toFixed(4)}<br>${esc(hu.scope)}</div>`
          : `<div class="u-sub" style="margin-top:8px">读取失败：${esc(u.errors?.hermes || '不可用')}</div>`}
      </div>
      <div class="usage-box">
        <div class="u-name"><i class="dot" style="background:var(--dsh)"></i>DSH 用量</div>
        ${du ? `<div class="u-main">${fmtTokens(du.input + du.output)}<span style="font-size:10px;color:var(--muted);font-weight:400"> tokens</span></div>
          <div class="u-sub">输入 ${fmtTokens(du.input)} · 输出 ${fmtTokens(du.output)} · 缓存读 ${fmtTokens(du.cache_read)}<br>${esc(du.scope)}</div>`
          : `<div class="u-sub" style="margin-top:8px">读取失败：${esc(u.errors?.dsh || '不可用')}</div>`}
      </div>
    </div>`;

  const jobs = d.jobs || {};
  const allJobs = [...(jobs.hermes || []), ...(jobs.dsh || [])];
  const jobRows = allJobs.slice(0, 12).map((j) => `
    <div class="kv-row">
      <span class="k" style="min-width:0;display:flex;align-items:center;gap:6px">
        ${agentChip(j.agent)}
        <span style="overflow:hidden;text-overflow:ellipsis;white-space:nowrap;max-width:180px">${esc(j.title)}</span>
      </span>
      <span class="v ${j.running ? 'warn' : j.last_status === 'ok' || j.enabled ? 'ok' : j.last_status ? 'bad' : ''}">${esc(j.running ? '执行中' : j.last_status === 'ok' ? '正常' : j.last_status || (j.enabled ? '已启用' : '暂停'))}</span>
    </div>`).join('') || '<div class="empty" style="padding:14px">暂无定时任务</div>';

  const g = d.guard;
  const guardHtml = g ? `
    <div class="kv-row"><span class="k">守护检查</span><span class="v ${g.http === '401' || g.http === '200' || g.http === '302' || g.http === '403' ? 'ok' : 'bad'}">${esc(g.checked_at || '—')}</span></div>
    <div class="kv-row"><span class="k">DSH Web HTTP</span><span class="v mono">${esc(g.http || '—')}</span></div>
    <div class="kv-row"><span class="k">最近动作</span><span class="v">${esc(g.action || '—')}</span></div>` : '<div class="empty" style="padding:14px">暂无守护记录</div>';

  el.innerHTML = `
    <div class="hero" style="padding-bottom:2px">
      <div class="hero-kicker">OPERATIONS</div>
      <h1>运维中心</h1>
      <p>只读复用现有指标、日志与任务数据，不为展示额外调用模型。</p>
    </div>
    <div class="sec-head" style="margin-top:10px"><h2>主机资源</h2><button class="sec-sub link" data-action="refresh-ops">刷新</button></div>
    ${hostHtml}
    <div class="sec-head"><h2>智能体健康</h2></div>
    <div class="card">${agentRows || '<div class="empty">暂无数据</div>'}</div>
    <div class="sec-head"><h2>Token 消耗</h2><span class="sec-sub">估算口径见各卡片</span></div>
    <div class="card">${usageHtml}</div>
    <div class="sec-head"><h2>定时任务</h2><span class="sec-sub">${allJobs.filter((j) => j.enabled).length} 项启用</span></div>
    <div class="card">${jobRows}</div>
    <div class="sec-head"><h2>服务守护</h2></div>
    <div class="card">${guardHtml}</div>
    <div class="faint" style="font-size:10.5px;text-align:center;margin-top:14px">采样于 ${clock(d.fetched_at)} · 主机指标缓存 15 秒</div>
    <div style="height:8px"></div>`;
}

/* ---------------- 渲染：消息 ---------------- */
async function loadMessages() {
  try {
    state.notifications = await api('api/notifications');
    updateBadge();
    if (state.view === 'messages') renderMessages();
  } catch (e) {
    if (e.code !== 401 && state.view === 'messages') $('#view-messages').innerHTML = errorBox(e.message, 'messages');
  }
}
function updateBadge() {
  const n = state.notifications?.unread ?? 0;
  const badge = $('#msgBadge');
  badge.textContent = String(n);
  badge.classList.toggle('hidden', !n);
}
function renderMessages() {
  const el = $('#view-messages');
  const data = state.notifications;
  if (!data) { el.innerHTML = `<div class="empty" style="margin-top:24px"><span class="spinner"></span> 正在读取消息…</div>`; return; }
  const items = data.items || [];
  const list = items.map((n) => `
    <button class="notif-item ${n.unread ? 'unread' : ''}" data-action="notif-click" data-id="${esc(n.id)}" data-agent="${esc(n.agent || '')}" data-sid="${esc(n.sessionId || '')}">
      <i class="notif-dot"></i>
      <div class="notif-body">
        <div class="notif-title">${esc(n.title || '通知')}</div>
        ${n.detail ? `<div class="notif-detail">${esc(n.detail)}</div>` : ''}
        <div class="notif-meta">${agentChip(n.agent || 'nexus')}<span>${esc(timeAgo(n.time))}</span><span>${esc(n.kind || '')}</span></div>
      </div>
    </button>`).join('') || '<div class="empty">暂无消息。智能体完成、失败或离线时会出现在这里。</div>';
  el.innerHTML = `
    <div class="hero" style="padding-bottom:2px">
      <div class="hero-kicker">INBOX</div>
      <h1>消息中心</h1>
      <p>聚合 DSH 完成通知与 Nexus 健康告警，同一事件不重复推送。</p>
    </div>
    <div class="sec-head" style="margin-top:10px"><h2>通知 <span class="faint" style="font-weight:400;font-size:12px">${items.length}</span></h2><button class="sec-sub link" data-action="read-all">全部已读</button></div>
    <div class="notif-list">${list}</div>
    ${data.dsh_error ? `<div class="faint" style="font-size:10.5px;text-align:center;margin-top:12px">DSH 通知暂不可读：${esc(data.dsh_error)}</div>` : ''}
    <div style="height:8px"></div>`;
}
async function markRead(ids, all = false) {
  try {
    await api('api/notifications/read', { method: 'POST', body: all ? { all: true } : { ids } });
    await loadMessages();
  } catch (e) { toast(e.message); }
}
async function clickNotification(el) {
  const id = el.dataset.id, agent = el.dataset.agent, sid = el.dataset.sid;
  if (id) markRead([id]);
  if (sid && (agent === 'dsh' || agent === 'hermes')) {
    await openChat(agent, sid);
  }
}

/* ---------------- 错误 / 抽屉 ---------------- */
function errorBox(msg, view) {
  return `<div style="margin-top:24px"><div class="err-box">加载失败：${esc(msg)}</div>
    <div style="text-align:center;margin-top:12px"><button class="retry-btn" data-action="go-view" data-view="${view}">重试</button></div></div>`;
}
function openSheet(title, html) {
  $('#sheetTitle').textContent = title;
  $('#sheetBody').innerHTML = html;
  $('#sheet').classList.remove('hidden');
}
function closeSheet() { $('#sheet').classList.add('hidden'); }

/* ---------------- 视图切换 ---------------- */
const VIEWS = ['home', 'chat', 'tasks', 'devices', 'ops', 'messages'];
async function setView(view) {
  if (!VIEWS.includes(view)) view = 'home';
  state.view = view;
  $$('.page').forEach((p) => p.classList.toggle('active', p.id === `view-${view}`));
  $$('.tab').forEach((t) => t.classList.toggle('active', t.dataset.view === view));
  if (view === 'home') {
    if (!state.devices || !state.agents.hermes) { $('#view-home').innerHTML = `<div class="empty" style="margin-top:24px"><span class="spinner"></span> 正在连接智能体…</div>`; }
    await loadHome();
  } else if (view === 'chat') {
    renderChatHeader();
    renderChatMessages();
    if (!state.chats[state.currentAgent]) state.currentAgent = 'hermes';
    await ensureChat(state.currentAgent);
  } else if (view === 'tasks') {
    renderTasks();
    await loadTasks();
  } else if (view === 'devices') {
    renderDevices();
    await loadDevices();
  } else if (view === 'ops') {
    renderOps();
    await loadOps();
  } else if (view === 'messages') {
    renderMessages();
    await loadMessages();
  }
}

async function loadHome(force = false) {
  try {
    const [agentsRes, tasks, devices, notes] = await Promise.all([
      api('api/agents'),
      api(`api/tasks${force ? '?force=true' : ''}`),
      api(`api/devices${force ? '?force=true' : ''}`),
      api('api/notifications'),
    ]);
    state.agents = Object.fromEntries((agentsRes.agents || []).map((a) => [a.id, a]));
    state.tasks = tasks;
    state.devices = devices;
    state.notifications = notes;
    updateBadge();
    if (state.view === 'home') renderHome();
    if (state.view === 'chat') renderChatHeader();
  } catch (e) {
    if (e.code !== 401 && state.view === 'home') {
      $('#view-home').innerHTML = `<div class="err-box" style="margin-top:24px">首页加载失败：${esc(e.message)}</div>
        <div style="text-align:center;margin-top:12px"><button class="retry-btn" data-action="go-view" data-view="home">重试</button></div>`;
    }
  }
}

/* ---------------- 主题 / 启动 ---------------- */
function applyTheme(t) {
  document.documentElement.dataset.theme = t;
  const meta = document.querySelector('meta[name="theme-color"]');
  if (meta) meta.setAttribute('content', t === 'light' ? '#f2f5fb' : '#070a13');
  safeSet('nexus.theme', t);
}
function initTheme() {
  let t = safeGet('nexus.theme');
  if (t !== 'light' && t !== 'dark') t = window.matchMedia && window.matchMedia('(prefers-color-scheme: light)').matches ? 'light' : 'dark';
  applyTheme(t);
}
function toggleTheme() {
  applyTheme(document.documentElement.dataset.theme === 'light' ? 'dark' : 'light');
}

async function enterApp() {
  $('#login').classList.add('hidden');
  $('#app').classList.remove('hidden');
  const params = new URLSearchParams(location.search);
  const v = params.get('view');
  await setView(v && VIEWS.includes(v) ? v : 'home');
  startPolling();
}

let pollTimer = null;
function startPolling() {
  if (pollTimer) clearInterval(pollTimer);
  pollTimer = setInterval(async () => {
    if (document.hidden) return;
    try {
      if (state.view === 'home') await loadHome();
      else if (state.view === 'tasks') await loadTasks();
      else if (state.view === 'devices') await loadDevices();
      else if (state.view === 'ops') await loadOps();
      else if (state.view === 'messages') await loadMessages();
      else if (state.view === 'chat') {
        const n = await api('api/notifications');
        state.notifications = n; updateBadge();
      }
    } catch { /* 401 已统一处理 */ }
  }, 15000);
}

async function doLogin() {
  if (state.loginBusy) return;
  const pass = $('#loginPass').value;
  if (!pass) { $('#loginErr').textContent = '请输入访问口令'; return; }
  state.loginBusy = true;
  $('#loginBtn').disabled = true;
  $('#loginErr').textContent = '';
  try {
    const res = await fetch('api/login', {
      method: 'POST', credentials: 'same-origin', headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ password: pass }),
    });
    const data = await res.json().catch(() => ({}));
    if (!res.ok) throw new Error(data.detail || (res.status === 429 ? '尝试过多，请稍后再试' : '口令不正确'));
    $('#loginPass').value = '';
    await enterApp();
  } catch (e) {
    $('#loginErr').textContent = e.message || '登录失败';
  } finally {
    state.loginBusy = false;
    $('#loginBtn').disabled = false;
  }
}

/* ---------------- 事件委托 ---------------- */
document.addEventListener('click', async (ev) => {
  const target = ev.target.closest('[data-action]');
  if (!target) return;
  const action = target.dataset.action;
  try {
    if (action === 'open-chat') {
      await openChat(target.dataset.agent);
    } else if (action === 'go-view') {
      const v = target.dataset.view;
      await setView(v);
    } else if (action === 'agent-tasks') {
      state.taskFilter = target.dataset.agent || 'all';
      await setView('tasks');
    } else if (action === 'switch-agent') {
      switchAgent(target.dataset.agent);
    } else if (action === 'view-task') {
      openTaskDetail(target.dataset.agent, target.dataset.id, target.dataset.kind || 'session');
    } else if (action === 'stop-task') {
      stopTask(target.dataset.agent, target.dataset.id, target.dataset.title || '任务');
    } else if (action === 'open-session') {
      closeSheet();
      await openChat(target.dataset.agent, target.dataset.sid);
    } else if (action === 'switch-session') {
      const agent = target.dataset.agent;
      const sid = target.dataset.sid;
      const chat = state.chats[agent];
      if (chat.streaming) { toast('正在生成中，完成后再切换'); return; }
      closeSheet();
      chat.sessionId = sid;
      chat.loadedFor = null;
      chat.messages = [];
      await ensureChat(agent, { forceMessages: true });
      renderChatHeader(); renderChatMessages(true);
    } else if (action === 'new-session') {
      const agent = state.currentAgent;
      if (state.chats[agent].streaming) { toast('正在生成中，完成后再新建'); return; }
      try {
        await createChatSession(agent);
        closeSheet();
        renderChatHeader(); renderChatMessages(true);
        toast('已新建会话');
      } catch (e) { toast(`新建失败：${e.message}`); }
    } else if (action === 'copy-code') {
      const code = target.closest('.codeblock')?.querySelector('code')?.textContent || '';
      copyText(code);
    } else if (action === 'copy-msg') {
      const chat = state.chats[target.dataset.agent];
      const m = chat?.messages?.[Number(target.dataset.idx)];
      if (m) copyText(m.text || '');
    } else if (action === 'regen') {
      const agent = target.dataset.agent;
      const chat = state.chats[agent];
      if (chat.streaming) return;
      const lastUser = [...chat.messages].reverse().find((m) => m.role === 'user');
      if (!lastUser) return;
      // 移除最后一条助手回复，再以同一提示重新请求
      while (chat.messages.length && chat.messages[chat.messages.length - 1].role === 'assistant') chat.messages.pop();
      const input = $('#chatInput');
      input.value = lastUser.text === '［图片］' ? '' : lastUser.text;
      if (input.value) { await sendMessage(); }
      else toast('原消息为图片，请重新发送');
    } else if (action === 'remove-attach') {
      const chat = state.chats[state.currentAgent];
      chat.attach.splice(Number(target.dataset.idx), 1);
      renderChatHeader();
    } else if (action === 'refresh-tasks') {
      state.tasks = null; renderTasks(); await loadTasks(true);
    } else if (action === 'refresh-devices') {
      await loadDevices(true);
    } else if (action === 'refresh-ops') {
      await loadOps();
    } else if (action === 'task-filter') {
      state.taskFilter = target.dataset.filter;
      renderTasks();
    } else if (action === 'notif-click') {
      await clickNotification(target);
    } else if (action === 'read-all') {
      await markRead([], true);
    } else if (action === 'logout') {
      try { await fetch('api/logout', { method: 'POST', credentials: 'same-origin' }); } catch { /* ignore */ }
      state.chats = { hermes: newChat(), dsh: newChat() };
      state.notifications = null; state.tasks = null; state.devices = null; state.ops = null;
      showLogin();
    }
  } catch (e) {
    if (e.code !== 401) toast(e.message || '操作失败');
  }
});

document.addEventListener('keydown', (ev) => {
  if (ev.key === 'Escape') closeSheet();
});

/* ---------------- 启动绑定 ---------------- */
function bind() {
  $('#loginBtn')?.addEventListener('click', doLogin);
  $('#loginPass')?.addEventListener('keydown', (ev) => { if (ev.key === 'Enter') doLogin(); });
  $('#btnTheme')?.addEventListener('click', toggleTheme);
  $('#btnMessages')?.addEventListener('click', () => setView('messages'));
  $('#sheetClose')?.addEventListener('click', closeSheet);
  $('#sheetBackdrop')?.addEventListener('click', closeSheet);
  $$('.tab').forEach((t) => t.addEventListener('click', () => setView(t.dataset.view)));
  $('#chatSessionsBtn')?.addEventListener('click', openSessionsSheet);
  $('#chatNewBtn')?.addEventListener('click', async () => {
    const agent = state.currentAgent;
    if (state.chats[agent].streaming) { toast('正在生成中，完成后再新建'); return; }
    try { await createChatSession(agent); renderChatHeader(); renderChatMessages(true); toast('已新建会话'); } catch (e) { toast(`新建失败：${e.message}`); }
  });
  $('#btnSend')?.addEventListener('click', () => {
    const chat = state.chats[state.currentAgent];
    if (chat.streaming) stopGeneration(); else sendMessage();
  });
  const ta = $('#chatInput');
  ta?.addEventListener('input', autoGrow);
  ta?.addEventListener('keydown', (ev) => {
    if (ev.key === 'Enter' && !ev.shiftKey && !ev.isComposing && ev.keyCode !== 229) {
      ev.preventDefault();
      sendMessage();
    }
  });
  $('#btnAttach')?.addEventListener('click', () => $('#fileInput')?.click());
  $('#fileInput')?.addEventListener('change', async (ev) => {
    const f = ev.target.files?.[0];
    ev.target.value = '';
    if (f) { try { await attachImage(f); } catch (e) { toast(e.message); } }
  });
  document.addEventListener('visibilitychange', () => {
    if (!document.hidden && !$('#app').classList.contains('hidden')) {
      const v = state.view;
      if (v === 'home') loadHome();
      else if (v === 'tasks') loadTasks();
      else if (v === 'devices') loadDevices();
      else if (v === 'ops') loadOps();
      else if (v === 'messages') loadMessages();
    }
  });
}

let _booted = false;
async function boot() {
  if (_booted) return;
  _booted = true;
  initTheme();
  bind();
  if ('serviceWorker' in navigator) {
    navigator.serviceWorker.register('sw.js').catch(() => {});
  }
  try {
    const me = await fetch('api/me', { credentials: 'same-origin' }).then((r) => r.json());
    if (me.authenticated) { await enterApp(); } else showLogin();
  } catch {
    showLogin();
  }
}

document.addEventListener('DOMContentLoaded', boot);
if (document.readyState !== 'loading') { /* 脚本在 body 末尾，直接启动 */ setTimeout(boot, 0); }
