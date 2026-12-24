/* 天枢 Nexus v0.4 · PWA 前端（原生 JS，无构建链、无 CDN、零依赖） */
'use strict';

/* ==========================================================================
   1. 基础工具
   ========================================================================== */
const $ = (sel, root = document) => root.querySelector(sel);
const $$ = (sel, root = document) => Array.from(root.querySelectorAll(sel));
const NA = '未获取到';
const esc = (v) => String(v ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));

const safeGet = (k) => { try { return localStorage.getItem(k); } catch { return null; } };
const safeSet = (k, v) => { try { localStorage.setItem(k, v); } catch { /* ignore */ } };
function loadList(key) {
  try {
    const arr = JSON.parse(safeGet(key) || '[]');
    return Array.isArray(arr) ? arr.filter((x) => typeof x === 'string') : [];
  } catch { return []; }
}
function saveList(key, arr) { safeSet(key, JSON.stringify(Array.from(arr).slice(-500))); }

const TABS = ['dot', 'chat', 'tasks', 'projects', 'devices'];
const GLOBAL_VIEWS = ['ops', 'settings'];
const ALL_VIEWS = [...TABS, ...GLOBAL_VIEWS];
const VIEW_TITLES = { dot: 'Dot', chat: '对话', tasks: '任务', projects: '工程', devices: '设备', ops: '运维消息', settings: '设置' };

const ATTACH_MAX_BYTES = 10 * 1024 * 1024;
const ATTACH_IMAGE_MAX_BYTES = 8 * 1024 * 1024;
const ATTACH_EXTENSIONS = ['png', 'jpg', 'jpeg', 'webp', 'gif', 'txt', 'log', 'csv', 'md', 'markdown', 'json', 'pdf'];
const IMAGE_EXTENSIONS = ['png', 'jpg', 'jpeg', 'webp', 'gif'];

function newChat(key) {
  return {
    key,
    sessionId: null,
    sessions: null,
    sessionsError: null,
    messages: [],
    streaming: false,
    pending: null,
    attach: [],
    loadedFor: null,
    loading: false,
    activities: [],
    session: null,
    usage: null,
    model: null,
    cwd: null,
    lastError: null,
    abort: null,
    macTask: null,
    macTaskId: null,
    macTimer: null,
    macAfter: 0,
    macPending: false,
    dshModels: null,
    dshConfig: null,
    codexStatus: null,
    macStatus: null,
    macModels: null,
    dshStatus: null,
  };
}

const state = {
  view: 'dot',
  lastTab: 'dot',
  subpage: null,
  csrf: null,
  elevatedRemaining: 0,
  loginBusy: false,
  themeMode: safeGet('nexus.themeMode') || 'auto',
  engine: safeGet('nexus.engine') || 'hermes',
  chats: {},
  dotChat: newChat('dot'),
  attachContext: 'chat',
  providers: [],
  providerPresets: [],
  providerEdit: null,
  providerLoaded: false,
  providerFormMode: 'edit',
  modelPref: {},
  dot: {
    status: null, statusError: null, loading: false,
    briefing: null, briefingError: null, loadingBriefing: false,
    memory: null, memoryError: null, memoryOpen: false, memoryQuery: '', loadingMemory: false,
  },
  tasks: { data: null, tab: 'running', error: null, loading: false, fetchedAt: 0 },
  projects: { data: null, error: null, loading: false, query: '', detail: null },
  devices: { panels: {}, errors: {}, loading: false, fetchedAt: 0 },
  ops: { incidents: null, attention: null, notifications: null, errors: {}, loading: false, fetchedAt: 0 },
  notificationsUnread: 0,
  attention: null,
  readAttention: new Set(loadList('nexus.readAttention')),
  settings: { snapshot: null, security: null, statuses: {}, loading: false, error: null },
  sessionsSheet: { engine: null, query: '', showArchived: false },
  sheet: { lastFocus: null },
  browser: { source: null, path: null, data: null, loading: false, error: null, file: null, fileLoading: false, roots: null, rootsLoading: false, pickMode: false, onPick: null },
  modal: { resolve: null },
  dsh: { models: null, modelsError: null, loadingModels: false },
  events: { source: null, timer: null, retry: 0, connected: false },
  pollTimer: null,
  refreshTimer: null,
  schema: { taskDetail: null, projectId: null, deviceId: null },
};

/* ---------- 时间 / 数字 / 状态文本 ---------- */
function timeAgo(ms) {
  if (!ms) return NA;
  const t = typeof ms === 'string' ? Date.parse(ms) : Number(ms);
  if (!t || Number.isNaN(t)) return NA;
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
  const t = typeof ms === 'string' ? Date.parse(ms) : Number(ms);
  if (!t || Number.isNaN(t)) return '';
  const d = new Date(t);
  return d.toLocaleString('zh-CN', { month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit', hour12: false });
}
function fmtBytes(n) {
  if (n === null || n === undefined || Number.isNaN(Number(n))) return NA;
  const v = Number(n);
  if (v >= 1024 ** 4) return `${(v / 1024 ** 4).toFixed(1)} TB`;
  if (v >= 1024 ** 3) return `${(v / 1024 ** 3).toFixed(1)} GB`;
  if (v >= 1024 ** 2) return `${(v / 1024 ** 2).toFixed(0)} MB`;
  if (v >= 1024) return `${(v / 1024).toFixed(0)} KB`;
  return `${v} B`;
}
function fmtSize(n) { return fmtBytes(n); }
function fmtTokens(n) {
  if (n === null || n === undefined || Number.isNaN(Number(n))) return NA;
  const v = Number(n);
  if (v >= 1e8) return `${(v / 1e8).toFixed(2)} 亿`;
  if (v >= 1e4) return `${(v / 1e4).toFixed(1)} 万`;
  return String(v);
}
function fmtDuration(sec) {
  if (sec === null || sec === undefined || Number.isNaN(Number(sec))) return NA;
  const s = Math.max(0, Math.floor(Number(sec)));
  if (s < 60) return `${s} 秒`;
  if (s < 3600) return `${Math.floor(s / 60)} 分 ${s % 60} 秒`;
  const h = Math.floor(s / 3600);
  const m = Math.floor((s % 3600) / 60);
  return `${h} 小时 ${m} 分`;
}
function fmtUptime(sec) {
  if (sec === null || sec === undefined || Number.isNaN(Number(sec))) return NA;
  const s = Math.max(0, Math.floor(Number(sec)));
  const d = Math.floor(s / 86400);
  const h = Math.floor((s % 86400) / 3600);
  const m = Math.floor((s % 3600) / 60);
  if (d > 0) return `${d} 天 ${h} 小时`;
  if (h > 0) return `${h} 小时 ${m} 分`;
  return `${m} 分`;
}
function hasVal(v) {
  if (v === null || v === undefined) return false;
  if (typeof v === 'string') return v.trim() !== '';
  if (Array.isArray(v)) return v.length > 0;
  if (typeof v === 'object') return Object.keys(v).length > 0;
  if (typeof v === 'number') return !Number.isNaN(v);
  return true;
}
function orNA(v, fmt) { return hasVal(v) ? (fmt ? fmt(v) : String(v)) : NA; }
function pill(text, cls = '', withDot = false) {
  return `<span class="pill ${cls}">${withDot ? '<i class="status-dot"></i>' : ''}${esc(text)}</span>`;
}
function safeUrl(u, allowImage = false) {
  const s = String(u || '').trim();
  if (!s) return '';
  if (/^https?:\/\//i.test(s)) return s;
  if (allowImage && /^data:image\/(png|jpe?g|webp|gif);base64,/i.test(s)) return s;
  if (/^(api\/|\/api\/|\.\/|static\/)/.test(s)) return s;
  return '';
}

function toast(msg, ms = 2600) {
  const el = $('#toast');
  if (!el) return;
  el.textContent = String(msg || '');
  el.classList.remove('hidden');
  clearTimeout(toast._t);
  toast._t = setTimeout(() => el.classList.add('hidden'), ms);
}
function haptic(ms = 8) {
  try {
    if (!navigator.vibrate) return;
    if (navigator.userActivation && !navigator.userActivation.hasBeenActive) return;
    navigator.vibrate(ms);
  } catch { /* ignore */ }
}
function copyText(text) {
  const value = String(text ?? '');
  if (navigator.clipboard && window.isSecureContext) {
    navigator.clipboard.writeText(value).then(() => toast('已复制')).catch(() => fallbackCopy(value));
  } else fallbackCopy(value);
}
function fallbackCopy(text) {
  const ta = document.createElement('textarea');
  ta.value = text;
  ta.setAttribute('readonly', '');
  ta.style.position = 'fixed';
  ta.style.opacity = '0';
  document.body.appendChild(ta);
  ta.select();
  try { document.execCommand('copy'); toast('已复制'); } catch { toast('复制失败'); }
  ta.remove();
}

function fileExt(name) {
  const m = /(?:^|\.)([A-Za-z0-9]+)$/.exec(String(name || ''));
  return m ? m[1].toLowerCase() : '';
}
function isImageFile(file) {
  const ext = fileExt(file?.name);
  return IMAGE_EXTENSIONS.includes(ext) && (String(file?.type || '').startsWith('image/') || !!ext);
}
function readAsBase64(file) {
  return new Promise((resolve, reject) => {
    const fr = new FileReader();
    fr.onload = () => {
      const s = String(fr.result || '');
      const idx = s.indexOf(',');
      resolve(idx >= 0 ? s.slice(idx + 1) : s);
    };
    fr.onerror = () => reject(new Error('读取文件失败'));
    fr.readAsDataURL(file);
  });
}

/* ---------- Markdown（安全渲染：先转义，仅受控标签；链接只允许 http/https） ---------- */
function mdToHtml(text) {
  let src = String(text ?? '').replace(/\u0000/g, '');
  const blocks = [];
  src = src.replace(/```([\w.+#-]*)[ \t]*\r?\n?([\s\S]*?)```/g, (m, lang, code) => {
    const i = blocks.length;
    blocks.push(`<div class="codeblock"><div class="codehead"><span>${esc(lang || 'code')}</span><button type="button" data-action="copy-code">复制</button></div><pre><code>${esc(code.replace(/\r?\n$/, ''))}</code></pre></div>`);
    return `\u0000B${i}\u0000`;
  });
  let s = esc(src);
  const inline = [];
  s = s.replace(/`([^`\n]+)`/g, (m, code) => {
    const i = inline.length;
    inline.push(`<code class="inline">${code}</code>`);
    return `\u0000I${i}\u0000`;
  });
  s = s.replace(/\*\*([^*\n]+)\*\*/g, '<strong>$1</strong>');
  s = s.replace(/(^|[^*])\*([^*\n]+)\*(?!\*)/g, '$1<em>$2</em>');
  s = s.replace(/\[([^\]]+)\]\((https?:\/\/[^\s)]+)\)/g, (m, label, url) => `<a href="${url}" target="_blank" rel="noopener noreferrer">${label}</a>`);
  const lines = s.split('\n');
  let html = '';
  let inList = false;
  let listTag = 'ul';
  const closeList = () => { if (inList) { html += `</${listTag}>`; inList = false; } };
  for (const line of lines) {
    const bm = line.match(/^\u0000B(\d+)\u0000$/);
    if (bm) { closeList(); html += `<span data-block="${bm[1]}"></span>`; continue; }
    if (/^\s*[-*]\s+/.test(line)) {
      if (!inList || listTag !== 'ul') { closeList(); html += '<ul>'; inList = true; listTag = 'ul'; }
      html += `<li>${line.replace(/^\s*[-*]\s+/, '')}</li>`;
      continue;
    }
    if (/^\s*\d+[.)]\s+/.test(line)) {
      if (!inList || listTag !== 'ol') { closeList(); html += '<ol>'; inList = true; listTag = 'ol'; }
      html += `<li>${line.replace(/^\s*\d+[.)]\s+/, '')}</li>`;
      continue;
    }
    closeList();
    if (/^#{1,4}\s+/.test(line)) {
      const lvl = Math.min(3, line.match(/^#+/)[0].length);
      html += `<h${lvl}>${line.replace(/^#+\s+/, '')}</h${lvl}>`;
    } else if (/^&gt;\s?/.test(line)) {
      html += `<blockquote>${line.replace(/^&gt;\s?/, '')}</blockquote>`;
    } else if (/^\s*([-*_])\s*\1\s*\1[\s*_-]*$/.test(line)) {
      html += '<hr>';
    } else if (line.trim() === '') {
      /* 段落分隔 */
    } else {
      html += `<p>${line}</p>`;
    }
  }
  closeList();
  html = html.replace(/\u0000I(\d+)\u0000/g, (m, i) => inline[Number(i)] || '');
  html = html.replace(/<span data-block="(\d+)"><\/span>/g, (m, i) => blocks[Number(i)] || '');
  return html || '<p></p>';
}

/* ==========================================================================
   2. 鉴权 / API / SSE
   ========================================================================== */
function resetDataState() {
  state.chats = {};
  state.dotChat = newChat('dot');
  state.dot = { status: null, statusError: null, loading: false, briefing: null, briefingError: null, loadingBriefing: false, memory: null, memoryError: null, memoryOpen: false, memoryQuery: '', loadingMemory: false, sessionOverride: null };
  state.tasks = { data: null, tab: 'running', error: null, loading: false, fetchedAt: 0 };
  state.projects = { data: null, error: null, loading: false, query: '', detail: null };
  state.devices = { panels: {}, errors: {}, loading: false, fetchedAt: 0 };
  state.ops = { incidents: null, attention: null, notifications: null, errors: {}, loading: false, fetchedAt: 0 };
  state.notificationsUnread = 0;
  state.attention = null;
  state.providers = [];
  state.providerLoaded = false;
  state.settings = { snapshot: null, security: null, statuses: {}, loading: false, error: null };
  state.schema = { taskDetail: null, projectId: null, deviceId: null };
  state.browser = { source: null, path: null, data: null, loading: false, error: null, file: null, fileLoading: false, roots: null, rootsLoading: false, pickMode: false, onPick: null };
}

async function api(path, opts = {}) {
  const { method = 'GET', body, signal } = opts;
  const init = { method, credentials: 'same-origin', signal, headers: {} };
  if (method !== 'GET' && state.csrf) init.headers['X-Nexus-CSRF'] = state.csrf;
  if (body !== undefined) {
    init.headers['Content-Type'] = 'application/json';
    init.body = JSON.stringify(body);
  }
  let res;
  try {
    res = await fetch(path, init);
  } catch (e) {
    if (e && e.name === 'AbortError') throw e;
    const err = new Error('网络不可用或请求超时');
    err.code = 0;
    throw err;
  }
  if (res.status === 401) {
    showLogin();
    const e = new Error('未登录或登录已过期');
    e.code = 401;
    throw e;
  }
  const ct = res.headers.get('content-type') || '';
  let data = {};
  if (ct.includes('json')) data = await res.json().catch(() => ({}));
  else {
    const txt = await res.text().catch(() => '');
    data = { detail: txt.slice(0, 300) };
  }
  if (!res.ok) {
    const e = new Error(data.detail || data.error || `请求失败（${res.status}）`);
    e.code = res.status;
    e.data = data;
    throw e;
  }
  return data;
}

function handleSSEFrame(frame, onEvent) {
  const dataLines = [];
  for (const raw of frame.split(/\r?\n/)) {
    if (raw.startsWith('data:')) dataLines.push(raw.slice(5).trimStart());
    else if (raw.startsWith('data ')) dataLines.push(raw.slice(5).trimStart());
  }
  if (!dataLines.length) return;
  const payload = dataLines.join('\n').trim();
  if (!payload || payload === '[DONE]') return;
  try { onEvent(JSON.parse(payload)); } catch { /* 忽略非 JSON 帧 */ }
}

async function streamPost(path, body, onEvent, opts = {}) {
  const headers = { 'Content-Type': 'application/json' };
  if (state.csrf) headers['X-Nexus-CSRF'] = state.csrf;
  let res;
  try {
    res = await fetch(path, { method: 'POST', credentials: 'same-origin', headers, body: JSON.stringify(body), signal: opts.signal });
  } catch (e) {
    if (e && e.name === 'AbortError') throw e;
    const err = new Error('连接中断，请检查网络后重试');
    err.code = 0;
    throw err;
  }
  if (res.status === 401) {
    showLogin();
    const e = new Error('未登录或登录已过期');
    e.code = 401;
    throw e;
  }
  if (!res.ok) {
    let d = {};
    try { d = await res.json(); } catch { /* ignore */ }
    const e = new Error(d.detail || d.error || `发送失败（${res.status}）`);
    e.code = res.status;
    e.data = d;
    throw e;
  }
  if (!res.body) throw new Error('当前浏览器不支持流式读取');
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
      handleSSEFrame(frame, onEvent);
    }
  }
  if (buf.trim()) handleSSEFrame(buf, onEvent);
}

async function uploadAttachment(agent, sid, file) {
  const fd = new FormData();
  fd.append('file', file, file.name || 'file');
  const headers = {};
  if (state.csrf) headers['X-Nexus-CSRF'] = state.csrf;
  const res = await fetch(`api/agents/${encodeURIComponent(agent)}/sessions/${encodeURIComponent(sid)}/attachments`, {
    method: 'POST', credentials: 'same-origin', headers, body: fd,
  });
  if (res.status === 401) {
    showLogin();
    const e = new Error('未登录或登录已过期');
    e.code = 401;
    throw e;
  }
  const data = await res.json().catch(() => ({}));
  if (!res.ok) {
    const e = new Error(data.detail || data.error || `附件上传失败（${res.status}）`);
    e.code = res.status;
    e.data = data;
    throw e;
  }
  return data.attachment;
}

/* ---------- 登录 / 退出 / 主题 ---------- */
function showLogin() {
  stopRealtime();
  closeSheet();
  closeModal(null);
  state.csrf = null;
  state.elevatedRemaining = 0;
  $('#app')?.classList.add('hidden');
  $('#login')?.classList.remove('hidden');
  const err = $('#loginErr');
  if (err) err.textContent = '';
  setTimeout(() => $('#loginPass')?.focus(), 80);
}

async function doLogin() {
  if (state.loginBusy) return;
  const pass = $('#loginPass')?.value || '';
  const errEl = $('#loginErr');
  if (!pass) { if (errEl) errEl.textContent = '请输入访问口令'; return; }
  state.loginBusy = true;
  const btn = $('#loginBtn');
  if (btn) btn.disabled = true;
  if (errEl) errEl.textContent = '';
  try {
    const res = await fetch('api/login', {
      method: 'POST', credentials: 'same-origin', headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ password: pass }),
    });
    const data = await res.json().catch(() => ({}));
    if (!res.ok) {
      let msg = data.detail || data.error || '登录失败';
      if (res.status === 429 || data.error === 'rate_limited') msg = '尝试过多，请稍后再试';
      else if (res.status === 401 || data.error === 'bad_password') msg = '口令不正确';
      else if (data.error === 'https_required') msg = '请使用 HTTPS 入口登录';
      throw new Error(msg);
    }
    state.csrf = data.csrf || null;
    state.elevatedRemaining = 0;
    if ($('#loginPass')) $('#loginPass').value = '';
    await enterApp();
  } catch (e) {
    if (errEl) errEl.textContent = e.message || '登录失败';
  } finally {
    state.loginBusy = false;
    if (btn) btn.disabled = false;
  }
}

async function doLogout() {
  const ok = await modalConfirm({ title: '退出登录', message: '退出后需要重新输入访问口令。', confirmLabel: '退出', danger: true });
  if (!ok) return;
  try {
    await fetch('api/logout', {
      method: 'POST', credentials: 'same-origin',
      headers: state.csrf ? { 'X-Nexus-CSRF': state.csrf } : {},
    });
  } catch { /* ignore */ }
  resetDataState();
  closeSheet();
  showLogin();
}

function applyTheme(mode) {
  if (mode !== 'light' && mode !== 'dark' && mode !== 'auto') mode = 'auto';
  state.themeMode = mode;
  safeSet('nexus.themeMode', mode);
  const prefersDark = !!(window.matchMedia && window.matchMedia('(prefers-color-scheme: dark)').matches);
  const resolved = mode === 'auto' ? (prefersDark ? 'dark' : 'light') : mode;
  document.documentElement.dataset.theme = resolved;
  document.documentElement.dataset.themeMode = mode;
  const meta = document.querySelector('meta[name="theme-color"]');
  if (meta) meta.setAttribute('content', resolved === 'light' ? '#f2f2f7' : '#000000');
  const icon = $('#themeIcon');
  if (icon) {
    icon.innerHTML = resolved === 'light'
      ? '<circle cx="12" cy="12" r="4"/><path d="M12 2v2M12 20v2M4.9 4.9l1.4 1.4M17.7 17.7l1.4 1.4M2 12h2M20 12h2M4.9 19.1l1.4-1.4M17.7 6.3l1.4-1.4"/>'
      : '<path d="M21 12.8A9 9 0 1 1 11.2 3a7 7 0 0 0 9.8 9.8z"/>';
  }
}
function initTheme() {
  applyTheme(state.themeMode);
  if (window.matchMedia) {
    const mq = window.matchMedia('(prefers-color-scheme: dark)');
    const handler = () => { if (state.themeMode === 'auto') applyTheme('auto'); };
    if (mq.addEventListener) mq.addEventListener('change', handler);
    else if (mq.addListener) mq.addListener(handler);
  }
}
function toggleTheme() {
  const cur = document.documentElement.dataset.theme;
  applyTheme(cur === 'dark' ? 'light' : 'dark');
}

/* ==========================================================================
   3. UI 基础：加载 / 错误 / 抽屉 / 弹窗 / 顶部栏 / 二级页 / 实时
   ========================================================================== */
function loadingHtml(label = '正在加载…') {
  return `<div class="loading-line"><span class="spinner"></span>${esc(label)}</div>`;
}
function emptyStateHtml(title, sub = '', compact = false) {
  return `<div class="empty-state${compact ? ' compact' : ''}"><div class="empty-title">${esc(title)}</div>${sub ? `<div>${esc(sub)}</div>` : ''}</div>`;
}
function errorBannerHtml(msg) {
  return `<div class="error-banner">${esc(msg || '加载失败')}</div>`;
}

/* ---------- 抽屉 ---------- */
function openSheet(title, html, opts = {}) {
  const sheet = $('#sheet');
  if (!sheet) return;
  if (sheet.classList.contains('hidden')) state.sheet.lastFocus = document.activeElement;
  sheet.classList.toggle('is-full', !!opts.full);
  $('#sheetTitle').textContent = title || '';
  $('#sheetBody').innerHTML = html || '';
  sheet.classList.remove('hidden');
  sheet.setAttribute('aria-hidden', 'false');
  requestAnimationFrame(() => { try { $('#sheetClose')?.focus({ preventScroll: true }); } catch { /* ignore */ } });
}
function setSheet(title, html) {
  if (title !== undefined && title !== null) $('#sheetTitle').textContent = title;
  if (html !== undefined) $('#sheetBody').innerHTML = html;
}
function closeSheet() {
  const sheet = $('#sheet');
  if (!sheet || sheet.classList.contains('hidden')) return;
  sheet.classList.add('hidden');
  sheet.setAttribute('aria-hidden', 'true');
  $('#sheetBody').innerHTML = '';
  const last = state.sheet.lastFocus;
  state.sheet.lastFocus = null;
  if (last && document.contains(last)) { try { last.focus({ preventScroll: true }); } catch { /* ignore */ } }
}

/* ---------- 弹窗：确认 / 输入 ---------- */
function closeModal(value) {
  const modal = $('#modal');
  if (!modal || modal.classList.contains('hidden')) return;
  modal.classList.add('hidden');
  modal.setAttribute('aria-hidden', 'true');
  const resolve = state.modal.resolve;
  state.modal.resolve = null;
  if (resolve) resolve(value);
}
function modalAsk(opts = {}) {
  return new Promise((resolve) => {
    const modal = $('#modal');
    if (!modal) { resolve(null); return; }
    if (state.modal.resolve) { const old = state.modal.resolve; state.modal.resolve = null; old(null); }
    const hasInput = opts.hasInput !== false;
    state.modal.resolve = resolve;
    state.modal.hasInput = hasInput;
    $('#modalTitle').textContent = opts.title || '确认';
    const body = $('#modalBody');
    body.textContent = opts.message || '';
    body.style.display = opts.message ? '' : 'none';
    const wrap = $('#modalInputWrap');
    if (hasInput) {
      const type = opts.type === 'password' ? 'password' : 'text';
      wrap.innerHTML = `${opts.label ? `<label class="field-label" for="modalInput">${esc(opts.label)}</label>` : ''}<input id="modalInput" class="input" style="margin-top:6px" type="${type}" value="${esc(opts.value ?? '')}" placeholder="${esc(opts.placeholder || '')}" autocomplete="off" autocapitalize="off" autocorrect="off" spellcheck="false">${opts.hint ? `<div class="field-hint" style="margin-top:6px">${esc(opts.hint)}</div>` : ''}`;
    } else {
      wrap.innerHTML = '';
    }
    const confirm = $('#modalConfirm');
    confirm.textContent = opts.confirmLabel || '确定';
    confirm.classList.toggle('danger', !!opts.danger);
    confirm.classList.toggle('primary', !opts.danger);
    $('#modalCancel').textContent = opts.cancelLabel || '取消';
    modal.classList.remove('hidden');
    modal.setAttribute('aria-hidden', 'false');
    setTimeout(() => {
      const input = $('#modalInput');
      if (input) { try { input.focus(); input.select(); } catch { /* ignore */ } }
      else { try { confirm.focus(); } catch { /* ignore */ } }
    }, 30);
  });
}
function modalConfirm(opts = {}) {
  return modalAsk({ ...opts, hasInput: false }).then((v) => v === true);
}
function modalPrompt(opts = {}) {
  return modalAsk({ ...opts, hasInput: true });
}

async function withElevation(fn) {
  for (let attempt = 0; attempt < 2; attempt += 1) {
    if (!(state.elevatedRemaining > 0)) {
      const pw = await modalPrompt({
        title: '解锁敏感操作', label: '访问口令', type: 'password',
        message: '此操作需要服务端口令确认，解锁后 10 分钟内有效。',
        confirmLabel: '解锁', hint: '口令只发送到当前 Nexus 服务，不保存在浏览器。',
      });
      if (pw === null) return null;
      if (!pw) { toast('请输入口令'); return null; }
      const r = await api('api/security/unlock', { method: 'POST', body: { password: pw } });
      state.elevatedRemaining = Number(r.elevated_remaining) || 600;
    }
    try {
      return await fn();
    } catch (e) {
      if (e && e.code === 403 && e.data && e.data.error === 'elevation_required' && attempt === 0) {
        state.elevatedRemaining = 0;
        continue;
      }
      throw e;
    }
  }
  throw new Error('敏感操作解锁失败');
}

/* ---------- 顶部栏 / 导航 / 二级页 ---------- */
function parseHashView() {
  const hash = location.hash || '';
  const m = /^#\/([a-z]+)/.exec(hash);
  if (m && ALL_VIEWS.includes(m[1])) return m[1];
  const q = new URLSearchParams(location.search).get('view');
  if (q && ALL_VIEWS.includes(q)) return q;
  return 'dot';
}
function updateChrome() {
  const titleEl = $('#topbarTitle');
  const back = $('#btnBack');
  const isSub = !!state.subpage;
  const isTab = TABS.includes(state.view);
  if (titleEl) titleEl.textContent = isSub ? (state.subpage.title || '详情') : (VIEW_TITLES[state.view] || '天枢');
  if (back) back.classList.toggle('hidden', !(isSub || !isTab));
  $$('.tab').forEach((t) => {
    const active = !isSub && t.dataset.view === state.view;
    t.classList.toggle('active', active);
    if (active) t.setAttribute('aria-current', 'page');
    else t.removeAttribute('aria-current');
  });
  const viewEl = $('#view');
  if (viewEl) viewEl.classList.toggle('chat-active', !isSub && state.view === 'chat');
}
function showViewSection(id) {
  $$('.page').forEach((p) => p.classList.toggle('active', p.id === `view-${id}`));
}
function openSubpage(title, html, onBack) {
  closeSheet();
  state.subpage = { title: title || '详情', html: html || '', onBack: onBack || null };
  const el = $('#view-subpage');
  if (el) el.innerHTML = html || '';
  showViewSection('subpage');
  updateChrome();
  if (!(history.state && history.state.nexusSub)) history.pushState({ nexusSub: true }, '', location.href);
  else history.replaceState({ nexusSub: true }, '', location.href);
  const viewEl = $('#view');
  if (viewEl) viewEl.scrollTop = 0;
}
function setSubpageContent(title, html) {
  if (!state.subpage) { openSubpage(title, html); return; }
  state.subpage.title = title || state.subpage.title;
  state.subpage.html = html || '';
  const el = $('#view-subpage');
  if (el) el.innerHTML = html || '';
  updateChrome();
}
function closeSubpageInternal() {
  if (!state.subpage) return;
  const cb = state.subpage.onBack;
  state.subpage = null;
  const el = $('#view-subpage');
  if (el) el.innerHTML = '';
  state.schema = { ...state.schema, taskDetail: null, projectId: null, deviceId: null };
  showViewSection(state.view);
  updateChrome();
  if (typeof cb === 'function') { try { cb(); } catch { /* ignore */ } }
}
function closeSubpage(fromBack = false) {
  if (!state.subpage) return;
  if (!fromBack && history.state && history.state.nexusSub) { history.back(); return; }
  closeSubpageInternal();
}
function goBack() {
  if (state.subpage) { closeSubpage(false); return; }
  if (TABS.includes(state.view)) return;
  navigate(state.lastTab || 'dot');
}
function navigate(view) {
  if (!ALL_VIEWS.includes(view)) view = 'dot';
  if (location.hash !== `#/${view}`) {
    try {
      history.pushState({ nexusView: view }, '', `${location.pathname}${location.search}#/${view}`);
    } catch {
      location.hash = `#/${view}`;
      return;
    }
  }
  setView(view);
}
function setView(view) {
  if (!ALL_VIEWS.includes(view)) view = 'dot';
  if (state.subpage) closeSubpageInternal();
  closeSheet();
  if (view !== 'ops' && view !== 'settings') state.lastTab = view;
  state.view = view;
  showViewSection(view);
  updateChrome();
  renderView(view);
}
function handleRoute() {
  const view = parseHashView();
  if (state.subpage) { closeSubpageInternal(); return; }
  if (view !== state.view) { setView(view); return; }
  showViewSection(view);
  updateChrome();
}

/* ---------- 实时：SSE + 轮询兜底 ---------- */
function stopRealtime() {
  if (state.pollTimer) { clearInterval(state.pollTimer); state.pollTimer = null; }
  clearTimeout(state.events.timer);
  state.events.timer = null;
  if (state.events.source) { try { state.events.source.close(); } catch { /* ignore */ } state.events.source = null; }
  state.events.connected = false;
  clearTimeout(state.refreshTimer);
  state.refreshTimer = null;
}
function connectEvents() {
  if (state.events.source) { try { state.events.source.close(); } catch { /* ignore */ } state.events.source = null; }
  if (!('EventSource' in window) || $('#app')?.classList.contains('hidden')) return;
  try {
    const es = new EventSource('api/events/stream');
    state.events.source = es;
    es.onopen = () => { state.events.retry = 0; state.events.connected = true; };
    es.onmessage = () => scheduleRealtimeRefresh();
    ['task', 'task.created', 'task.stage', 'task.tool', 'task.deliverable', 'task.completed', 'task.failed', 'task.cancelled', 'notification', 'attention', 'device', 'event'].forEach((name) => {
      try { es.addEventListener(name, () => scheduleRealtimeRefresh()); } catch { /* ignore */ }
    });
    es.onerror = () => {
      state.events.connected = false;
      try { es.close(); } catch { /* ignore */ }
      state.events.source = null;
      state.events.retry = (state.events.retry || 0) + 1;
      const delay = Math.min(30000, 2000 * Math.pow(1.6, Math.min(state.events.retry, 8)));
      clearTimeout(state.events.timer);
      state.events.timer = setTimeout(() => {
        if (!document.hidden && !$('#app')?.classList.contains('hidden')) connectEvents();
      }, delay);
    };
  } catch { state.events.connected = false; }
}
function scheduleRealtimeRefresh() {
  clearTimeout(state.refreshTimer);
  state.refreshTimer = setTimeout(() => {
    if (document.hidden || $('#app')?.classList.contains('hidden')) return;
    refreshCurrentViewSoft();
  }, 650);
}
function startRealtime() {
  stopRealtime();
  state.pollTimer = setInterval(() => {
    if (document.hidden || $('#app')?.classList.contains('hidden')) return;
    refreshCurrentViewSoft();
  }, 15000);
  connectEvents();
}
async function refreshCurrentViewSoft() {
  try {
    const v = state.view;
    if (v === 'dot') { await Promise.allSettled([loadDotStatus(true), loadDotBriefing(true), refreshUnread()]); }
    else if (v === 'tasks') { await Promise.allSettled([loadTasksV2(true), refreshUnread()]); }
    else if (v === 'projects') { await Promise.allSettled([loadProjectsV2(true), refreshUnread()]); }
    else if (v === 'devices') { await Promise.allSettled([loadDevices(false, true), refreshUnread()]); }
    else if (v === 'ops') { await Promise.allSettled([loadOpsCenter(true)]); }
    else if (v === 'settings') { await Promise.allSettled([loadSettings(true), refreshUnread()]); }
    else if (v === 'chat') { await Promise.allSettled([refreshChatSoft(), refreshUnread()]); }
    else { await refreshUnread(); }
  } catch { /* 401 已统一处理 */ }
}

/* ---------- 未读徽标 ---------- */
function attentionUnreadCount() {
  const items = state.attention?.items || [];
  return items.filter((it) => !state.readAttention.has(String(it.id))).length;
}
function updateBadge() {
  const total = (Number(state.notificationsUnread) || 0) + attentionUnreadCount();
  const badge = $('#msgBadge');
  const btn = $('#btnMessages');
  if (badge) {
    badge.textContent = total > 99 ? '99+' : String(total);
    badge.classList.toggle('hidden', total <= 0);
  }
  if (btn) btn.setAttribute('aria-label', total > 0 ? `运维消息，${total} 条未读` : '运维消息');
}
async function refreshUnread() {
  const [n, a] = await Promise.allSettled([api('api/notifications'), api('api/attention')]);
  if (n.status === 'fulfilled') {
    const data = n.value || {};
    state.ops.notifications = data;
    state.notificationsUnread = Number(data.unread) || (data.items || []).filter((x) => x.unread).length || 0;
  }
  if (a.status === 'fulfilled') {
    state.attention = a.value || { items: [], count: 0, quiet: true };
    state.ops.attention = state.attention;
  }
  updateBadge();
}

/* ==========================================================================
   4. Dot（个人大总管，复用 Hermes）
   ========================================================================== */
function memoryFilesOf(mem) {
  return Array.isArray(mem && mem.files) ? mem.files : [];
}
function dotMemoryStats(mem) {
  const files = memoryFilesOf(mem);
  const facts = files.reduce((n, f) => n + (Array.isArray(f.facts) ? f.facts.length : 0), 0);
  const updated = (mem && mem.updated_at) || files.map((f) => f.updated_at).filter(Boolean).sort().pop() || null;
  return { files: files.length, facts, updated };
}

async function loadDotView() {
  renderDotStatus();
  renderDotBriefing();
  renderDotMemory();
  renderDotChatHeader();
  renderDotMessages();
  const jobs = [loadDotStatus(), loadDotBriefing(), refreshUnread()];
  if (state.dot.memoryOpen) jobs.push(loadDotMemory());
  await Promise.allSettled(jobs);
  maybeLoadDotMessages();
}

async function loadDotStatus(soft = false) {
  if (!soft) { state.dot.loading = true; renderDotStatus(); }
  try {
    const st = await api('api/dot/status');
    state.dot.status = st || {};
    state.dot.statusError = null;
    const chat = state.dotChat;
    const chosen = state.dot.sessionOverride || st.session_id || null;
    if (chosen && !chat.streaming) {
      if (chat.sessionId !== chosen) {
        chat.sessionId = chosen;
        chat.loadedFor = null;
        chat.messages = [];
      }
    } else if (!chosen && !chat.streaming) {
      chat.sessionId = null;
    }
    if (!soft) maybeLoadDotMessages();
    renderDotStatus();
    renderDotChatHeader();
    if (!chat.streaming) maybeLoadDotMessages();
  } catch (e) {
    if (e.code !== 401) {
      state.dot.statusError = e.message || '加载失败';
      if (!soft || !state.dot.status) state.dot.status = null;
      renderDotStatus();
      renderDotChatHeader();
    }
  } finally {
    state.dot.loading = false;
    renderDotStatus();
  }
}

function renderDotStatus() {
  const el = $('#dotStatus');
  if (!el) return;
  const d = state.dot;
  if (!d.status && d.loading) { el.innerHTML = loadingHtml('读取 Dot 状态…'); return; }
  if (!d.status && d.statusError) {
    el.innerHTML = `<div class="section">${errorBannerHtml(`Dot 状态加载失败：${d.statusError}`)}<div class="inline-actions"><button class="btn small" type="button" data-action="dot-retry">重试</button></div></div>`;
    return;
  }
  if (!d.status) { el.innerHTML = ''; return; }
  const st = d.status;
  const online = !!st.online;
  const memStats = dotMemoryStats(st.memory);
  const counts = st.counts || (state.dot.briefing && state.dot.briefing.summary) || null;
  const cnt = (k) => (counts && counts[k] !== null && counts[k] !== undefined) ? counts[k] : NA;
  const memUpdated = memStats.updated;
  el.innerHTML = `<div class="dot-status">
    <div class="dot-status-head">
      <div class="dot-status-avatar" aria-hidden="true">D</div>
      <div class="dot-status-main">
        <div class="dot-status-name">Dot ${pill(online ? '在线' : '离线', online ? 'ok' : 'muted', true)}</div>
        <div class="dot-status-sub">${online ? 'Hermes 在线' : 'Hermes 离线'} · 当前会话：${esc(orNA(st.session_title || st.session_id))}${st.session_created_at ? ` · 创建于 ${esc(clock(st.session_created_at))}` : ''}</div>
      </div>
    </div>
    <div class="stat-grid three">
      <div class="stat"><div class="stat-label">运行中任务</div><div class="stat-value">${esc(cnt('active_tasks'))}</div></div>
      <div class="stat"><div class="stat-label">定时任务</div><div class="stat-value">${esc(cnt('scheduled_tasks'))}</div></div>
      <div class="stat"><div class="stat-label">需要关注</div><div class="stat-value">${esc(cnt('attention'))}</div></div>
    </div>
    <div class="section-head" style="margin:12px 0 4px">
      <span class="section-title">记忆概览</span>
      <button class="link-btn" type="button" data-action="dot-memory-toggle">${d.memoryOpen ? '收起' : '展开搜索'}</button>
    </div>
    <div class="list-sub">${memStats.files ? `${memStats.files} 个记忆文件 · ${memStats.facts} 条事实 · 更新 ${esc(timeAgo(memUpdated))}` : '未读取到记忆文件'}</div>
    ${st.error ? `<div class="warn-banner" style="margin-top:8px">${esc(st.error)}</div>` : ''}
    <div class="note-line">数据采样：${esc(clock(st.fetched_at) || NA)}${st.agent ? ` · agent=${esc(st.agent)}` : ''}</div>
  </div>`;
}

async function loadDotBriefing(soft = false) {
  if (!soft) { state.dot.loadingBriefing = true; renderDotBriefing(); }
  try {
    state.dot.briefing = await api('api/dot/briefing');
    state.dot.briefingError = null;
  } catch (e) {
    if (e.code !== 401) {
      state.dot.briefingError = e.message || '加载失败';
      if (!soft || !state.dot.briefing) state.dot.briefing = null;
    }
  } finally {
    state.dot.loadingBriefing = false;
    renderDotBriefing();
    renderDotStatus();
  }
}

function renderDotBriefing() {
  const el = $('#dotBriefing');
  if (!el) return;
  const d = state.dot;
  if (!d.briefing && d.loadingBriefing) { el.innerHTML = `<div class="section">${loadingHtml('读取关注事项…')}</div>`; return; }
  if (!d.briefing && d.briefingError) {
    el.innerHTML = `<div class="section">${errorBannerHtml(`关注事项加载失败：${d.briefingError}`)}<div class="inline-actions"><button class="btn small" type="button" data-action="dot-briefing-retry">重试</button></div></div>`;
    return;
  }
  if (!d.briefing) { el.innerHTML = ''; return; }
  const b = d.briefing;
  const items = Array.isArray(b.items) ? b.items : [];
  const rows = items.map((it, i) => {
    const cls = it.need_user ? 'fault' : (it.severity === 'critical' || it.severity === 'high' ? 'fault' : 'online');
    return `<button type="button" class="brief-item" data-action="dot-brief-target" data-idx="${i}">
      <i class="status-dot ${cls}"></i>
      <div class="brief-body">
        <div class="brief-title">${esc(it.title || '关注事项')}</div>
        ${it.what ? `<div class="brief-text">${esc(it.what)}</div>` : ''}
        <div class="list-meta">${it.source ? `<span class="tag">${esc(it.source)}</span>` : ''}${it.need_user ? '<span class="tag warn">需要你</span>' : ''}${it.ts ? `<span>${esc(timeAgo(it.ts))}</span>` : ''}</div>
      </div>
      <svg class="chevron" viewBox="0 0 24 24"><path d="m9 6 6 6-6 6"/></svg>
    </button>`;
  }).join('');
  el.innerHTML = `<div class="section-head" style="margin-top:22px">
      <h2 class="section-title">需要关注<span class="section-count">${items.length}</span></h2>
      <button class="link-btn" type="button" data-action="go-ops">运维消息</button>
    </div>
    ${items.length ? `<div class="group list">${rows}</div>` : emptyStateHtml('当前没有需要关注的事项', '来自任务、事故、提醒与离线检测的实时聚合。', true)}
    ${b.generated_at ? `<div class="note-line">生成于 ${esc(clock(b.generated_at))}</div>` : ''}`;
}

async function loadDotMemory() {
  state.dot.loadingMemory = true;
  renderDotMemory();
  try {
    state.dot.memory = await api('api/dot/memory');
    state.dot.memoryError = null;
  } catch (e) {
    if (e.code !== 401) {
      state.dot.memoryError = e.message || '加载失败';
      if (!state.dot.memory) state.dot.memory = null;
    }
  } finally {
    state.dot.loadingMemory = false;
    renderDotMemory();
  }
}

function renderDotMemory() {
  const el = $('#dotMemory');
  if (!el) return;
  const d = state.dot;
  if (!d.memoryOpen) { el.innerHTML = ''; return; }
  if (!d.memory && d.loadingMemory) { el.innerHTML = `<div class="section">${loadingHtml('读取记忆…')}</div>`; return; }
  if (!d.memory && d.memoryError) {
    el.innerHTML = `<div class="section">${errorBannerHtml(`记忆加载失败：${d.memoryError}`)}<div class="inline-actions"><button class="btn small" type="button" data-action="dot-memory-retry">重试</button></div></div>`;
    return;
  }
  if (!d.memory) { el.innerHTML = ''; return; }
  el.innerHTML = `<div class="section memory-section">
    <input id="dotMemorySearch" class="input search-input" type="search" placeholder="搜索记忆事实…" value="${esc(d.memoryQuery || '')}" autocomplete="off" autocapitalize="off" aria-label="搜索记忆">
    <div id="dotMemoryList"></div>
  </div>`;
  renderDotMemoryList();
}

function renderDotMemoryList() {
  const box = $('#dotMemoryList');
  if (!box) return;
  const d = state.dot;
  const files = memoryFilesOf(d.memory);
  const q = String(d.memoryQuery || '').trim().toLowerCase();
  const filtered = files.map((f) => {
    const allFacts = Array.isArray(f.facts) ? f.facts : [];
    const nameMatch = q && String(f.name || '').toLowerCase().includes(q);
    const facts = (!q || nameMatch) ? allFacts : allFacts.filter((x) => String(x).toLowerCase().includes(q));
    return { ...f, facts };
  }).filter((f) => (!q || f.facts.length > 0));
  if (!filtered.length) {
    box.innerHTML = emptyStateHtml(q ? '没有匹配的记忆事实' : '没有可展示的记忆', '', true);
    return;
  }
  box.innerHTML = `<div class="memory-files">${filtered.map((f) => `
    <div class="memory-file">
      <div class="memory-file-head">
        <span class="memory-file-name">${esc(f.name || '记忆')}</span>
        <span class="faint" style="font-size:11px">${esc(f.updated_at ? timeAgo(f.updated_at) : '')}</span>
      </div>
      ${f.facts.length ? `<ul class="fact-list">${f.facts.map((x) => `<li>${esc(x)}</li>`).join('')}</ul>` : `<div class="list-sub">没有匹配的事实</div>`}
    </div>`).join('')}</div>`;
}

function renderDotChatHeader() {
  const chat = state.dotChat;
  const meta = $('#dotSessionMeta');
  const send = $('#dotSend');
  const input = $('#dotInput');
  const online = !!(state.dot.status && state.dot.status.online);
  if (meta) {
    meta.textContent = `会话：${chat.session?.title || state.dot.status?.session_title || chat.sessionId || NA}${chat.streaming ? ' · 生成中' : ''}${online ? '' : ' · Hermes 离线'}`;
  }
  if (input) {
    input.disabled = !online;
    input.placeholder = online ? '给 Dot 发消息…' : 'Hermes 离线，暂时无法对话';
  }
  if (send) {
    send.disabled = !online && !chat.streaming;
    if (chat.streaming) {
      send.classList.add('stop');
      send.innerHTML = '<svg viewBox="0 0 24 24"><rect x="6" y="6" width="12" height="12" rx="2"/></svg>';
      send.setAttribute('aria-label', '停止生成');
    } else {
      send.classList.remove('stop');
      send.innerHTML = '<svg viewBox="0 0 24 24"><path d="M12 19V5"/><path d="m5 12 7-7 7 7"/></svg>';
      send.setAttribute('aria-label', '发送');
    }
  }
}
function renderDotMessages(autoscroll = false) {
  const box = $('#dotMessages');
  if (!box) return;
  renderMessagesInto(box, state.dotChat, { autoscroll, emptyTitle: state.dot.status && !state.dot.status.online ? 'Hermes 离线' : '和 Dot 说点什么', emptySub: state.dot.status && !state.dot.status.online ? '恢复在线后可继续当前 Dot 会话。' : 'Dot 复用 Hermes 人格、记忆与工具。' });
}
function maybeLoadDotMessages() {
  const chat = state.dotChat;
  if (chat.streaming || chat.loading) return;
  if (chat.sessionId && chat.loadedFor !== chat.sessionId) loadDotMessages();
}
async function loadDotMessages() {
  const chat = state.dotChat;
  if (!chat.sessionId || chat.streaming) {
    chat.messages = [];
    renderDotMessages();
    return;
  }
  chat.loading = true;
  renderDotMessages();
  try {
    const res = await api(`api/agents/hermes/sessions/${encodeURIComponent(chat.sessionId)}/messages`);
    chat.messages = Array.isArray(res.messages) ? res.messages : [];
    chat.activities = Array.isArray(res.activities) ? res.activities : [];
    chat.loadedFor = chat.sessionId;
  } catch (e) {
    if (e.code !== 401) {
      chat.messages = [];
      chat.loadedFor = chat.sessionId;
      toast(`消息加载失败：${e.message}`);
    }
  } finally {
    chat.loading = false;
    renderDotMessages(true);
  }
}

async function createDotSession() {
  const res = await api('api/dot/sessions', { method: 'POST', body: {} });
  const s = res && res.session;
  if (!s || !s.id) throw new Error('未返回会话标识');
  const chat = state.dotChat;
  chat.sessionId = s.id;
  chat.session = s;
  chat.messages = [];
  chat.loadedFor = s.id;
  chat.activities = [];
  chat.lastError = null;
  state.dot.sessionOverride = s.id;
  if (state.dot.status) {
    state.dot.status.session_id = s.id;
    state.dot.status.session_title = s.title || 'Dot';
    state.dot.status.session_created_at = s.created_at || state.dot.status.session_created_at;
  }
  renderDotStatus();
  renderDotChatHeader();
  renderDotMessages(true);
  return s;
}

async function sendDotMessage() {
  const chat = state.dotChat;
  if (chat.streaming) return;
  const st = state.dot.status;
  if (!st || !st.online) { toast('Hermes 离线，Dot 暂不可用'); return; }
  const input = $('#dotInput');
  const text = (input?.value || '').trim();
  const attachments = chat.attach.slice();
  if (!text && !attachments.length) return;
  if (!chat.sessionId) {
    try { await createDotSession(); } catch (e) { toast(`新建 Dot 会话失败：${e.message}`); return; }
  }
  const sid = chat.sessionId;
  if (!sid) return;
  const uploaded = [];
  try {
    for (const it of attachments) {
      if (!it.file) continue;
      const meta = await uploadAttachment('hermes', sid, it.file);
      uploaded.push({ ...meta, _agent: 'hermes', _sid: sid });
    }
  } catch (e) { toast(`附件上传失败：${e.message}`); return; }
  let sendText = text;
  if (uploaded.length) {
    const refs = uploaded.map((a) => a.ref || `[附件] ${a.name} (id=${a.id})`).join('\n');
    sendText = sendText ? `${sendText}\n\n${refs}` : refs;
  }
  const images = attachments.filter((i) => i.kind === 'image' && i.data).map((i) => ({ data: i.data, mediaType: i.mediaType, name: i.name, preview: i.preview }));
  chat.messages.push({
    role: 'user',
    text: text || (attachments.length ? '［附件］' : '［图片］'),
    images: images.map((i) => ({ url: i.preview })),
    attachments: uploaded,
    ts: Date.now(),
  });
  chat.pending = { text: '', status: '正在连接…', tools: [], error: null, ts: Date.now() };
  chat.streaming = true;
  chat.attach = [];
  if (input) { input.value = ''; autoGrowTextarea(input); }
  safeSet('nexus.draft.dot', '');
  haptic(10);
  renderDotChatHeader();
  renderDotMessages(true);
  renderAttachPreview('dot');
  try {
    await streamPost(`api/agents/hermes/sessions/${encodeURIComponent(sid)}/message`, {
      text: sendText,
      images: images.map((i) => ({ data: i.data, mediaType: i.mediaType, name: i.name })),
    }, (ev) => streamEventToChat(chat, ev));
  } catch (e) {
    if (chat.pending) { chat.pending.error = e.message || '发送失败'; chat.pending.status = ''; }
  } finally {
    finalizePending(chat);
    renderDotChatHeader();
    renderDotMessages(true);
    loadDotStatus(true);
  }
}

async function openDotSessionsSheet() {
  if (state.dotChat.streaming) { toast('正在生成中，完成后再切换会话'); return; }
  openSheet('Dot 会话', loadingHtml('读取会话…'));
  let sessions = [];
  try {
    sessions = (await fetchSessions('hermes')).filter((s) => String(s.title || '').startsWith('Dot'));
  } catch (e) {
    setSheet('Dot 会话', errorBannerHtml(e.message));
    return;
  }
  const rows = sessions.map((s) => `
    <button type="button" class="list-row" data-action="dot-switch-session" data-sid="${esc(s.id)}">
      <div class="list-row-main">
        <div class="list-title">${esc(s.title || 'Dot')}</div>
        <div class="list-sub">${esc(timeAgo(s.updated_at))}${s.live ? ' · 运行中' : ''}${s.id === state.dotChat.sessionId ? ' · 当前' : ''}</div>
      </div>
    </button>`).join('');
  setSheet('Dot 会话', `<button class="btn primary block" type="button" data-action="dot-new" style="margin-bottom:10px">＋ 新建 Dot 会话</button>
    <div class="group list">${rows || emptyStateHtml('还没有 Dot 会话', '新建一个开始对话。', true)}</div>`);
}

async function dotSwitchSession(sid) {
  const chat = state.dotChat;
  if (!sid || chat.streaming) return;
  closeSheet();
  chat.sessionId = sid;
  chat.loadedFor = null;
  chat.messages = [];
  chat.session = null;
  state.dot.sessionOverride = sid;
  renderDotChatHeader();
  renderDotMessages();
  await loadDotMessages();
}

/* ==========================================================================
   5. 对话：引擎 / 消息 / 会话 / 供应商
   ========================================================================== */
const ENGINE_META = {
  hermes: { key: 'hermes', kind: 'hermes', group: 'agent', label: 'Hermes', sub: '智能体', agent: 'hermes' },
  dsh: { key: 'dsh', kind: 'dsh', group: 'agent', label: 'DSH Server', sub: '智能体', agent: 'dsh' },
  dshmac: { key: 'dshmac', kind: 'dshmac', group: 'agent', label: 'DSH Mac', sub: '智能体' },
  codex: { key: 'codex', kind: 'codex', group: 'official', label: 'Codex', sub: '官方应用' },
};
function findProvider(pid) { return state.providers.find((p) => p.id === pid) || null; }
function engineInfo(key = state.engine) {
  if (key === 'dot') return { key: 'dot', kind: 'hermes', group: 'dot', label: 'Dot', sub: '个人大总管', agent: 'hermes' };
  if (String(key).startsWith('model:')) {
    const pid = String(key).slice(6);
    const p = findProvider(pid);
    return { key, kind: 'model', group: 'model', label: (p && p.name) || pid, sub: '模型 API', provider: pid };
  }
  return ENGINE_META[key] || { key, kind: 'hermes', group: 'agent', label: key, sub: '', agent: key };
}
function chatKindOf(chat) { return engineInfo(chat.key).kind; }
function msgText(m) { return String((m && (m.text !== undefined && m.text !== null ? m.text : m.content)) ?? ''); }
function chatDisplayName(chat) { return engineInfo(chat.key).label; }
function engineAgent(chat) { return engineInfo(chat.key).agent || 'hermes'; }
function getChat(key) { if (!state.chats[key]) state.chats[key] = newChat(key); return state.chats[key]; }
function currentChat() { return getChat(state.engine); }
function getChatByKey(key) { return key === 'dot' ? state.dotChat : getChat(key); }
function valOf(id) { const el = document.getElementById(id); return el ? String(el.value || '').trim() : ''; }

async function ensureProviders(force = false) {
  if (state.providerLoaded && !force) return state.providers;
  const res = await api('api/providers');
  state.providers = Array.isArray(res.providers) ? res.providers : [];
  state.providerPresets = Array.isArray(res.presets) ? res.presets : [];
  state.providerLoaded = true;
  for (const p of state.providers) {
    if (state.modelPref[p.id] === undefined) state.modelPref[p.id] = p.selected_model || (p.models && p.models[0]) || '';
  }
  if (String(state.engine).startsWith('model:')) {
    const pid = state.engine.slice(6);
    if (!findProvider(pid)) { state.engine = 'hermes'; safeSet('nexus.engine', state.engine); }
  }
  return state.providers;
}

/* ---------- 现有 Hermes/DSH 会话列表（含本地覆盖层） ---------- */
async function fetchSessions(agent) {
  const [sres, ores] = await Promise.all([
    api(`api/agents/${encodeURIComponent(agent)}/sessions`),
    api(`api/sessions/overlay?agent=${encodeURIComponent(agent)}`).catch(() => ({ items: [] })),
  ]);
  const overlay = {};
  for (const o of (ores.items || [])) overlay[o.session_id] = o;
  const seen = new Set();
  const merged = (sres.sessions || []).map((s) => {
    seen.add(s.id);
    const o = overlay[s.id];
    if (!o) return { ...s, archived: !!s.archived, _overlay: null };
    const archived = o.archived_set ? !!o.archived : !!s.archived;
    return { ...s, title: o.title || s.title, archived, _overlay: o };
  });
  for (const o of (ores.items || [])) {
    if (seen.has(o.session_id)) continue;
    merged.push({
      id: o.session_id, title: o.title || '未命名会话', agent, live: false,
      archived: !!o.archived, updated_at: o.updated_at, created_at: o.updated_at,
      _overlay: o, _localOnly: true,
    });
  }
  return merged;
}
function applyOverlayLocal(chat, sid, overlay) {
  const item = (chat.sessions || []).find((x) => x.id === sid);
  if (!item || !overlay) return;
  if (overlay.title) item.title = overlay.title;
  if (overlay.archived_set) item.archived = !!overlay.archived;
  item._overlay = overlay;
}

async function fetchSessionsForChat(chat) {
  const kind = chatKindOf(chat);
  if (kind === 'model') {
    const pid = engineInfo(chat.key).provider;
    const res = await api(`api/chat/sessions?provider=${encodeURIComponent(pid)}`);
    return Array.isArray(res.sessions) ? res.sessions : [];
  }
  if (kind === 'hermes' || kind === 'dsh') return fetchSessions(engineAgent(chat));
  if (kind === 'codex') {
    const res = await api('api/codex/sessions?limit=20');
    return Array.isArray(res.sessions) ? res.sessions : [];
  }
  if (kind === 'dshmac') {
    const res = await api('api/dsh-mac/sessions?limit=30');
    chat.macNote = res.note || '';
    return Array.isArray(res.sessions) ? res.sessions : [];
  }
  return [];
}
async function refreshSessionsForChat(chat) {
  try {
    chat.sessions = await fetchSessionsForChat(chat);
    chat.sessionsError = null;
    if (state.view === 'chat' && state.engine === chat.key) renderChatHeader();
  } catch { /* ignore */ }
}

/* ---------- 消息渲染 ---------- */
function renderMessagesInto(box, chat, opts = {}) {
  if (!box) return;
  const nearBottom = box.scrollHeight - box.scrollTop - box.clientHeight < 120;
  const parts = [];
  if (chat.loading) parts.push(loadingHtml('读取会话…'));
  else if (!chat.messages.length && !chat.pending && !chat.streaming) {
    parts.push(emptyStateHtml(
      opts.emptyTitle || '还没有消息',
      opts.emptySub || (chat.key === 'dot' ? '给 Dot 发一条消息开始。' : '输入消息开始对话；任务在服务端继续执行。'),
      true,
    ));
  }
  chat.messages.forEach((m, idx) => {
    if (m.role === 'user') {
      const imgs = (m.images || []).map((im) => {
        const raw = typeof im === 'string' ? im : (im.url || im.preview || '');
        const u = safeUrl(raw, true);
        return u ? `<img src="${esc(u)}" alt="附件图片">` : '';
      }).join('');
      const chips = (m.attachments || []).map((a) => `<button type="button" class="msg-attach-chip" data-action="preview-attachment" data-chat="${esc(chat.key)}" data-agent="${esc(a._agent || engineAgent(chat))}" data-sid="${esc(a._sid || chat.sessionId || '')}" data-id="${esc(a.id)}" data-name="${esc(a.name || '附件')}">📎 ${esc(a.name || '附件')}</button>`).join('');
      parts.push(`<div class="msg user">
        <div class="msg-user-bubble">${esc(msgText(m))}</div>
        ${imgs ? `<div class="msg-images">${imgs}</div>` : ''}
        ${chips ? `<div class="msg-attachments">${chips}</div>` : ''}
        ${m.ts ? `<div class="msg-meta"><span>${esc(clock(m.ts))}</span></div>` : ''}
      </div>`);
    } else {
      const isErr = m.role === 'error' || !!m.error;
      const text = msgText(m);
      const body = isErr
        ? `<div class="stream-error">${esc(text || m.error || '运行出错')}</div>`
        : `<div class="bubble md">${mdToHtml(text)}</div>`;
      const meta = [];
      if (!isErr && text) meta.push(`<button type="button" data-action="copy-msg" data-chat="${esc(chat.key)}" data-idx="${idx}">复制</button>`);
      if (m.ts) meta.push(`<span>${esc(clock(m.ts))}</span>`);
      if (m.model) meta.push(`<span>${esc(m.model)}</span>`);
      if (m.usage && (m.usage.total || m.usage.output)) meta.push(`<span>${esc(fmtTokens(m.usage.total || m.usage.output))} tokens</span>`);
      parts.push(`<div class="msg assistant">
        <div class="msg-meta"><span class="meta-name">${esc(m.role === 'assistant' ? chatDisplayName(chat) : '')}</span></div>
        ${body}
        ${meta.length ? `<div class="msg-meta">${meta.join('')}</div>` : ''}
      </div>`);
    }
  });
  if (chat.pending) {
    const p = chat.pending;
    const status = p.status || (chat.streaming ? '正在处理…' : '');
    parts.push(`<div class="msg assistant streaming">
      <div class="msg-meta"><span class="meta-name">${esc(chatDisplayName(chat))}</span></div>
      ${p.text ? `<div class="bubble md">${mdToHtml(p.text)}</div>` : ''}
      ${p.error ? `<div class="stream-error">${esc(p.error)}</div>` : ''}
      ${(status || chat.streaming) ? `<div class="live-line"><i class="live-dot"></i>${esc(status || '正在处理…')}</div>` : ''}
      ${(p.tools && p.tools.length) ? `<div class="tool-chips">${p.tools.slice(-5).map((t) => `<span class="tool-chip">${esc(t)}</span>`).join('')}</div>` : ''}
      ${(p.events && p.events.length) ? `<div class="tool-chips">${p.events.slice(-4).map((t) => `<span class="tool-chip">${esc(t)}</span>`).join('')}</div>` : ''}
    </div>`);
  }
  if (chat.activities && chat.activities.length && !chat.streaming) {
    const acts = chat.activities.slice(-6).map((a) => `<span class="tool-chip">${esc(a.text || a.title || a.name || a.type || '活动')}</span>`).join('');
    if (acts) parts.push(`<div class="msg assistant"><div class="msg-meta"><span>最近活动</span></div><div class="tool-chips">${acts}</div></div>`);
  }
  box.innerHTML = parts.join('');
  if (opts.autoscroll || nearBottom) {
    requestAnimationFrame(() => { box.scrollTop = box.scrollHeight; });
  }
}
function renderChatMessages(autoscroll = false) {
  const box = $('#chatMessages');
  if (!box) return;
  const chat = currentChat();
  const info = engineInfo(chat.key);
  let emptyTitle = '开始对话';
  let emptySub = '';
  if (info.kind === 'model') { emptyTitle = '模型对话'; emptySub = '当前为模型 API，不加载 Dot 个人上下文，也不具备工具执行能力。'; }
  else if (info.kind === 'hermes') { emptyTitle = 'Hermes 对话'; emptySub = '智能体，具备工具执行能力；输入消息会自动开启新会话。'; }
  else if (info.kind === 'dsh') { emptyTitle = 'DSH Server 对话'; emptySub = '本机 DSH 智能体；可切换模型、工作空间与查看用量。'; }
  else if (info.kind === 'dshmac') { emptyTitle = 'DSH Mac 任务'; emptySub = '异步创建 Mac 任务并轮询事件；输出留在当前会话视图。'; }
  else if (info.kind === 'codex') { emptyTitle = 'Codex'; emptySub = '官方应用入口，独立会话与历史；可跳转 ChatGPT。'; }
  renderMessagesInto(box, chat, { autoscroll, emptyTitle, emptySub });
}
function scheduleChatRender(chat) {
  if (chat._renderQueued) return;
  chat._renderQueued = true;
  requestAnimationFrame(() => {
    chat._renderQueued = false;
    if (chat.key === 'dot') {
      if (state.view === 'dot') { renderDotChatHeader(); renderDotMessages(true); }
    } else if (state.view === 'chat' && state.engine === chat.key) {
      renderChatHeader();
      renderChatMessages(true);
    }
  });
}
function streamEventToChat(chat, ev) {
  if (!ev || typeof ev !== 'object') return;
  const p = chat.pending;
  if (!p) return;
  const type = ev.type || '';
  if (type === 'delta') {
    p.text = (p.text || '') + (ev.text !== undefined ? ev.text : (ev.delta || ''));
    p.status = '';
    scheduleChatRender(chat);
  } else if (type === 'status') {
    p.status = ev.stage || ev.status || ev.message || '';
    scheduleChatRender(chat);
  } else if (type === 'tool') {
    const name = ev.name || '工具';
    let label = '';
    if (ev.phase === 'started') label = `正在调用 ${name}`;
    else if (ev.phase === 'failed') label = `工具失败 · ${name}`;
    else label = `工具完成 · ${name}`;
    p.status = label;
    p.tools = [...(p.tools || []), label].slice(-5);
    scheduleChatRender(chat);
  } else if (type === 'done') {
    const doneMsg = ev.message || {};
    let finalText = p.text || ev.text || doneMsg.content || doneMsg.text || '';
    if (p.error) finalText = `${finalText}\n\n> ⚠️ ${p.error}`.trim();
    if (!finalText) finalText = '（本轮未产生文本）';
    chat.messages.push({
      role: 'assistant',
      text: finalText,
      ts: Date.now(),
      model: doneMsg.model || chat.model || null,
      usage: ev.usage || doneMsg.usage || null,
    });
    if (ev.usage) chat.usage = ev.usage;
    chat.pending = null;
    chat.streaming = false;
    scheduleChatRender(chat);
  } else if (type === 'error') {
    p.error = ev.message || ev.detail || '运行出错';
    p.status = '';
    scheduleChatRender(chat);
  }
}
function finalizePending(chat) {
  if (!chat.streaming) { if (chat.pending) chat.pending = null; return; }
  const p = chat.pending;
  if (p) {
    const text = p.text || '';
    if (text) chat.messages.push({ role: 'assistant', text: `${text}${p.error ? `\n\n> ⚠️ ${p.error}` : ''}`, ts: Date.now() });
    else if (p.error) chat.messages.push({ role: 'assistant', error: true, text: `⚠️ ${p.error}`, ts: Date.now() });
    else chat.messages.push({ role: 'assistant', text: '（连接已结束，未收到回复）', ts: Date.now() });
  }
  chat.pending = null;
  chat.streaming = false;
}

/* ---------- 头部 / 输入区 / 附件 ---------- */
function renderChatHeader() {
  const chat = currentChat();
  const info = engineInfo(chat.key);
  const btn = $('#engineBtn');
  if (btn) {
    btn.innerHTML = `<span class="engine-name">${esc(info.label)}</span><span class="engine-sub">${esc(info.sub)}</span><svg class="chevron" viewBox="0 0 24 24"><path d="m6 9 6 6 6-6"/></svg>`;
    btn.setAttribute('aria-label', `选择引擎，当前 ${info.label}`);
  }
  const sub = $('#chatSubhead');
  if (sub) {
    const sess = chat.session || (chat.sessions || []).find((s) => s.id === chat.sessionId);
    let title = '';
    if (info.kind === 'model') title = (sess && sess.title) || '新对话';
    else if (info.kind === 'dshmac') title = (sess && sess.title) || (chat.sessionId ? 'Mac 会话' : '新 Mac 任务');
    else title = (sess && sess.title) || (chat.sessionId ? '会话' : (info.kind === 'codex' ? '新 Codex 会话' : '新会话'));
    const bits = [];
    if (chat.streaming) bits.push('生成中');
    if (info.kind === 'dshmac' && chat.macTask && chat.macTask.status) bits.push(`任务：${chat.macTask.status}`);
    if (sess && sess.live) bits.push('运行中');
    if (info.kind === 'model' && chat.model) bits.push(chat.model);
    if (info.kind === 'model' && chat.usage && chat.usage.total) bits.push(`本轮累计 ${fmtTokens(chat.usage.total)} tokens`);
    if (info.kind === 'dsh' && chat.cwd) bits.push(chat.cwd);
    sub.innerHTML = `<span class="sub-title">${esc(title)}</span><span>${esc(bits.join(' · '))}</span>`;
  }
  const extra = $('#chatExtraBtn');
  if (extra) {
    extra.classList.toggle('hidden', info.kind === 'hermes');
    extra.textContent = info.kind === 'model' ? '设置' : '更多';
    extra.setAttribute('aria-label', info.kind === 'model' ? '供应商设置' : '更多操作');
  }
  const send = $('#chatSend');
  const input = $('#chatInput');
  if (input) {
    const placeholders = { model: '给模型发消息…', hermes: '给 Hermes 发消息…', dsh: '给 DSH Server 发消息…', dshmac: '描述要在 Mac 上执行的任务…', codex: '给 Codex 发消息…' };
    input.placeholder = placeholders[info.kind] || '发消息…';
  }
  if (send) {
    send.disabled = false;
    if (chat.streaming) {
      send.classList.add('stop');
      send.innerHTML = '<svg viewBox="0 0 24 24"><rect x="6" y="6" width="12" height="12" rx="2"/></svg>';
      send.setAttribute('aria-label', '停止生成');
    } else {
      send.classList.remove('stop');
      send.innerHTML = '<svg viewBox="0 0 24 24"><path d="M12 19V5"/><path d="m5 12 7-7 7 7"/></svg>';
      send.setAttribute('aria-label', '发送');
    }
  }
}

function renderComposerMeta() {
  const el = $('#chatComposerMeta');
  if (!el) return;
  const chat = currentChat();
  const info = engineInfo(chat.key);
  if (info.kind === 'model') {
    const p = findProvider(info.provider);
    const models = (p && Array.isArray(p.models) ? p.models : []).slice();
    const current = chat.model || state.modelPref[info.provider] || (p && p.selected_model) || '';
    if (current && !models.includes(current)) models.push(current);
    const opts = models.length
      ? models.map((m) => `<option value="${esc(m)}" ${m === current ? 'selected' : ''}>${esc(m)}</option>`).join('')
      : `<option value="">未获取到模型</option>`;
    el.innerHTML = `<span class="meta-label">模型</span>
      <select id="modelSelect" class="select meta-select" data-change="model-select" aria-label="选择模型">${opts}</select>
      <button type="button" class="btn small" data-action="provider-settings" data-pid="${esc(info.provider)}">供应商设置</button>
      ${p && !p.configured ? '<span class="tag warn">未配置 API Key</span>' : ''}`;
  } else if (info.kind === 'dsh') {
    const models = state.dsh.models;
    let options = '<option value="">未获取到模型</option>';
    if (models) {
      const list = [];
      for (const g of (models.groups || [])) {
        for (const m of (g.models || [])) {
          const val = `${g.provider || ''}|${m.id}`;
          list.push({ val, label: `${g.provider || 'provider'} / ${m.name || m.id}` });
        }
      }
      const currentVal = chat.dshChoice || (chat.dshConfig && chat.dshConfig.model ? `${chat.dshConfig.provider || ''}|${chat.dshConfig.model}` : '');
      if (currentVal && !list.some((x) => x.val === currentVal)) list.unshift({ val: currentVal, label: currentVal.replace('|', ' / ') });
      if (!list.length) {
        options = `<option value="">${state.dsh.modelsError ? '模型加载失败' : '未获取到模型'}</option>`;
      } else {
        options = `<option value="">跟随会话配置</option>` + list.map((x) => `<option value="${esc(x.val)}" ${x.val === currentVal ? 'selected' : ''}>${esc(x.label)}</option>`).join('');
      }
    } else if (state.dsh.modelsError) options = '<option value="">模型加载失败</option>';
    else options = '<option value="">模型加载中…</option>';
    el.innerHTML = `<span class="meta-label">模型</span>
      <select id="dshModelSelect" class="select meta-select" data-change="dsh-model" aria-label="DSH 模型">${options}</select>
      <button type="button" class="btn small" data-action="dsh-models">模型配置</button>
      <button type="button" class="btn small" data-action="dsh-browse">工作空间</button>`;
  } else if (info.kind === 'dshmac') {
    const models = chat.macModels;
    let label = NA;
    if (models && Array.isArray(models.models) && models.models.length) {
      const def = models.default || models.models[0].id;
      const m = models.models.find((x) => x.id === def) || models.models[0];
      label = m.name || m.id;
    } else if (models && models.note) label = models.note;
    el.innerHTML = `<span class="meta-label">Mac 模型</span><span class="tag">${esc(label)}</span>
      <button type="button" class="btn small" data-action="dshmac-cwd">工作目录</button>
      ${chat.cwd ? `<span class="tag" title="${esc(chat.cwd)}">${esc(chat.cwd.length > 32 ? `…${chat.cwd.slice(-30)}` : chat.cwd)}</span>` : ''}
      ${chat.sessionId ? `<span class="tag">会话 ${esc(String(chat.sessionId).slice(-8))}</span>` : '<span class="tag">新任务</span>'}`;
  } else if (info.kind === 'codex') {
    const st = chat.codexStatus;
    const statusText = st ? (st.online ? `在线${st.version ? ' · v' + st.version : ''}` : '离线') : NA;
    el.innerHTML = `<span class="tag purple">官方应用</span>
      <span class="tag">${esc(statusText)}</span>
      <a class="btn small" href="https://chatgpt.com/" target="_blank" rel="noopener noreferrer">在 ChatGPT 打开</a>`;
  } else {
    el.innerHTML = `<span class="meta-label">Hermes · 智能体</span><button type="button" class="btn small" data-action="chat-sessions">会话</button>`;
  }
}

function renderAttachPreview(context) {
  const chat = context === 'dot' ? state.dotChat : currentChat();
  const box = $(context === 'dot' ? '#dotAttachPreview' : '#chatAttachPreview');
  if (!box) return;
  if (!chat.attach.length) { box.classList.add('hidden'); box.innerHTML = ''; return; }
  box.classList.remove('hidden');
  box.innerHTML = chat.attach.map((it, i) => {
    if (it.kind === 'image') {
      const src = safeUrl(it.preview, true);
      return `<div class="attach-item">${src ? `<img src="${esc(src)}" alt="">` : ''}<span class="attach-name">${esc(it.name)}</span><button type="button" class="attach-remove" data-action="remove-attach" data-context="${context}" data-idx="${i}" aria-label="移除附件">×</button></div>`;
    }
    return `<div class="attach-item"><span class="tag">${esc((fileExt(it.name) || 'FILE').toUpperCase())}</span><span class="attach-name">${esc(it.name)}</span><button type="button" class="attach-remove" data-action="remove-attach" data-context="${context}" data-idx="${i}" aria-label="移除附件">×</button></div>`;
  }).join('');
}
function autoGrowTextarea(ta) {
  if (!ta) return;
  ta.style.height = 'auto';
  ta.style.height = `${Math.min(118, Math.max(36, ta.scrollHeight))}px`;
}

async function attachFile(context, file) {
  if (!file) return;
  const chat = context === 'dot' ? state.dotChat : currentChat();
  if (!chat) return;
  const kind = chatKindOf(chat);
  const ext = fileExt(file.name);
  if (!ATTACH_EXTENSIONS.includes(ext)) { toast(`不支持的文件类型（${ext ? '.' + ext : '无扩展名'}），支持图片/文本/Markdown/JSON/CSV/PDF`); return; }
  if (file.size === 0) { toast('文件为空'); return; }
  if (kind === 'codex') { toast('Codex 当前仅支持文本消息，不支持附件'); return; }
  if (kind === 'model' && !IMAGE_EXTENSIONS.includes(ext)) { toast('模型 API 仅支持图片附件'); return; }
  const isImg = IMAGE_EXTENSIONS.includes(ext);
  if (isImg && file.size > 8 * 1024 * 1024) { toast('图片不能超过 8MB'); return; }
  if (file.size > ATTACH_MAX_BYTES) { toast('单个附件不能超过 10MB'); return; }
  if (chat.attach.length >= 5) { toast('每条消息最多添加 5 个附件'); return; }
  if (isImg) {
    const data = await readAsBase64(file);
    const mt = file.type && file.type.startsWith('image/') ? file.type : `image/${ext === 'jpg' ? 'jpeg' : ext}`;
    chat.attach.push({ kind: 'image', file, name: file.name || 'image', size: file.size, mediaType: mt, data, preview: `data:${mt};base64,${data}` });
  } else {
    chat.attach.push({ kind: 'file', file, name: file.name || 'file', size: file.size, mediaType: file.type || '', data: null, preview: null });
  }
  renderAttachPreview(context);
  haptic(6);
}

/* ---------- 供应商设置抽屉 ---------- */
function parseModelsInput(raw) {
  return String(raw || '').split(/[\n,，]+/).map((x) => x.trim()).filter(Boolean).filter((x, i, a) => a.indexOf(x) === i);
}
function providerEditFormHtml(p) {
  const models = Array.isArray(p.models) ? p.models : [];
  let testHtml = '';
  if (p.test) {
    testHtml = `<div class="test-result ${p.test.ok ? 'ok' : 'err'}">${p.test.ok ? `测试通过${typeof p.test.latency_ms === 'number' ? ` · ${p.test.latency_ms} ms` : ''}` : `测试失败：${esc(p.test.error || '未知错误')}`}${p.test.at ? ` · ${esc(clock(p.test.at))}` : ''}${p.test.models && p.test.models.length ? ` · 上游返回 ${p.test.models.length} 个模型` : ''}</div>`;
  }
  return `<div class="form-section">
    <div class="form-section-title">${esc(p.name || p.id)} <span class="faint" style="font-weight:400">· ${esc(p.id)}</span> ${p.custom ? '<span class="tag">自定义</span>' : '<span class="tag">预设</span>'}</div>
    <div class="field"><label class="field-label" for="provName">名称</label><input id="provName" class="input" value="${esc(p.name || '')}" autocomplete="off"></div>
    <div class="field"><label class="field-label" for="provBase">Base URL</label><input id="provBase" class="input" value="${esc(p.base_url || '')}" autocomplete="off" autocapitalize="off" spellcheck="false" inputmode="url"></div>
    <div class="field"><label class="field-label" for="provKey">API Key</label>
      <input id="provKey" class="input" type="password" value="" placeholder="${p.configured ? '已配置，留空不修改' : '未配置，输入 API Key'}" autocomplete="new-password" autocapitalize="off" spellcheck="false">
      <div class="field-hint">${p.configured ? `已配置（${esc(p.key_hint || '已保存')} · 来源 ${esc(p.key_source || 'server')}），密钥永不回显。` : '未配置 API Key；可留空保存。'}${p.key_source === 'stored' ? ` <button type="button" class="link-btn" data-action="provider-clear-key" data-pid="${esc(p.id)}">清除已存密钥</button>` : ''}</div>
    </div>
    <div class="field"><label class="field-label" for="provModels">模型列表（每行或逗号分隔）</label><textarea id="provModels" class="input" rows="3" placeholder="模型 ID，例如 deepseek-chat">${esc(models.join('\n'))}</textarea></div>
    <div class="field"><label class="field-label" for="provSelected">默认模型</label><input id="provSelected" class="input" value="${esc(p.selected_model || '')}" placeholder="留空则使用第一个模型" autocomplete="off"></div>
    <div class="field-row"><label class="checkbox-row" for="provEnabled"><input id="provEnabled" type="checkbox" ${p.enabled !== false ? 'checked' : ''}> 启用该供应商</label></div>
    ${testHtml}
    <div class="form-actions">
      <button type="button" class="btn primary small" data-action="provider-save" data-pid="${esc(p.id)}">保存</button>
      <button type="button" class="btn small" data-action="provider-test" data-pid="${esc(p.id)}">测试连接</button>
      <button type="button" class="btn small" data-action="provider-sync" data-pid="${esc(p.id)}">同步模型</button>
      ${p.custom ? `<button type="button" class="btn small danger" data-action="provider-delete" data-pid="${esc(p.id)}">删除自定义</button>` : ''}
    </div>
    <div class="note-line">测试连接与同步模型会真实请求 Base URL 的 /models；不伪造成功。${p.note ? ` ${esc(p.note)}` : ''}</div>
  </div>`;
}
function providerNewFormHtml() {
  return `<div class="form-section">
    <div class="form-section-title">新增自定义供应商</div>
    <div class="field"><label class="field-label" for="provNewId">ID（可选，小写字母/数字/_/-）</label><input id="provNewId" class="input" placeholder="custom-myapi" autocomplete="off" autocapitalize="off" spellcheck="false"></div>
    <div class="field"><label class="field-label" for="provNewName">名称 *</label><input id="provNewName" class="input" placeholder="我的模型" autocomplete="off"></div>
    <div class="field"><label class="field-label" for="provNewBase">Base URL *</label><input id="provNewBase" class="input" placeholder="https://api.example.com/v1" inputmode="url" autocomplete="off" autocapitalize="off" spellcheck="false"></div>
    <div class="field"><label class="field-label" for="provNewKey">API Key</label><input id="provNewKey" class="input" type="password" placeholder="可留空" autocomplete="new-password"></div>
    <div class="field"><label class="field-label" for="provNewModels">模型列表（每行或逗号分隔）</label><textarea id="provNewModels" class="input" rows="3" placeholder="model-a&#10;model-b"></textarea></div>
    <div class="form-actions"><button type="button" class="btn primary small" data-action="provider-create">创建</button><button type="button" class="btn small" data-action="provider-cancel-new">返回</button></div>
    <div class="note-line">自定义供应商走 OpenAI 兼容接口；创建后请测试连接并同步模型。</div>
  </div>`;
}
function renderProviderSettings() {
  const providers = state.providers;
  const tabs = providers.map((p) => `<button type="button" class="provider-tab ${p.id === state.providerEdit && state.providerFormMode === 'edit' ? 'active' : ''}" data-action="provider-select" data-pid="${esc(p.id)}"><i class="status-dot ${p.configured ? 'online' : 'offline'}"></i>${esc(p.name || p.id)}</button>`).join('');
  let body = '';
  if (state.providerFormMode === 'new') body = providerNewFormHtml();
  else {
    const p = findProvider(state.providerEdit) || providers[0];
    if (!p) { body = emptyStateHtml('暂无供应商', '可新增自定义 OpenAI 兼容接口。'); }
    else { state.providerEdit = p.id; body = providerEditFormHtml(p); }
  }
  setSheet('供应商设置', `<div class="provider-tabs">${tabs}<button type="button" class="provider-tab" data-action="provider-add">＋ 自定义</button></div>${body}`);
}
async function openProviderSettings(pid) {
  openSheet('供应商设置', loadingHtml('读取供应商…'), { full: true });
  try { await ensureProviders(true); } catch (e) { if (e.code !== 401) setSheet('供应商设置', errorBannerHtml(e.message)); return; }
  if (pid && findProvider(pid)) state.providerEdit = pid;
  else if (!state.providerEdit || !findProvider(state.providerEdit)) state.providerEdit = state.providers[0]?.id || null;
  state.providerFormMode = 'edit';
  renderProviderSettings();
}
async function providerAction(action, pid) {
  try {
    if (action === 'save') {
      const body = {
        name: valOf('provName'),
        base_url: valOf('provBase'),
        models: parseModelsInput(valOf('provModels')),
        selected_model: valOf('provSelected'),
        enabled: !!$('#provEnabled')?.checked,
      };
      const key = valOf('provKey');
      if (key) body.api_key = key;
      await api(`api/providers/${encodeURIComponent(pid)}`, { method: 'PATCH', body });
      await ensureProviders(true);
      state.modelPref[pid] = body.selected_model || state.modelPref[pid] || '';
      toast('已保存');
      renderProviderSettings();
      if (state.view === 'chat') { renderComposerMeta(); renderChatHeader(); }
    } else if (action === 'test' || action === 'sync') {
      toast(action === 'test' ? '正在测试连接…' : '正在同步模型…');
      const r = action === 'test'
        ? await api(`api/providers/${encodeURIComponent(pid)}/test`, { method: 'POST', body: {} })
        : await api(`api/providers/${encodeURIComponent(pid)}/sync-models`, { method: 'POST', body: {} });
      await ensureProviders(true);
      if (action === 'sync' && r.ok) { const p = findProvider(pid); if (p && r.models && r.models.length) state.modelPref[pid] = p.selected_model || r.models[0]; }
      renderProviderSettings();
      if (state.view === 'chat') renderComposerMeta();
      toast(r.ok ? (action === 'sync' ? '模型列表已同步' : '连接测试通过') : `测试失败：${r.error || '未知错误'}`);
    } else if (action === 'delete') {
      const ok = await modalConfirm({ title: '删除自定义供应商', message: '删除后该供应商的存储配置与 Key 将移除（会话历史不受影响）。', confirmLabel: '删除', danger: true });
      if (!ok) return;
      await api(`api/providers/${encodeURIComponent(pid)}`, { method: 'DELETE' });
      await ensureProviders(true);
      if (state.engine === `model:${pid}`) { state.engine = 'hermes'; safeSet('nexus.engine', state.engine); }
      state.providerEdit = state.providers[0]?.id || null;
      state.providerFormMode = 'edit';
      renderProviderSettings();
      if (state.view === 'chat') { renderChatHeader(); renderChatMessages(true); renderComposerMeta(); }
      toast('已删除自定义供应商');
    } else if (action === 'clear-key') {
      const ok = await modalConfirm({ title: '清除已存密钥', message: '清除后该供应商将显示为未配置，直到重新填写 API Key。', confirmLabel: '清除', danger: true });
      if (!ok) return;
      await api(`api/providers/${encodeURIComponent(pid)}`, { method: 'PATCH', body: { api_key: '' } });
      await ensureProviders(true);
      renderProviderSettings();
      toast('已清除存储的密钥');
    } else if (action === 'create') {
      const name = valOf('provNewName');
      const base = valOf('provNewBase');
      if (!name) { toast('请填写名称'); return; }
      if (!base) { toast('请填写 Base URL'); return; }
      const body = { name, base_url: base, api_key: valOf('provNewKey'), models: parseModelsInput(valOf('provNewModels')) };
      const nid = valOf('provNewId');
      if (nid) body.id = nid;
      const res = await api('api/providers', { method: 'POST', body });
      await ensureProviders(true);
      state.providerEdit = res.provider?.id || state.providers[state.providers.length - 1]?.id || null;
      state.providerFormMode = 'edit';
      renderProviderSettings();
      toast('已创建自定义供应商');
    }
  } catch (e) {
    if (e.code !== 401) toast(e.message || '操作失败');
  }
}

/* ---------- 对话视图加载 / 引擎切换 ---------- */
async function ensureChatView() {
  if (String(state.engine).startsWith('model:') && !state.providerLoaded) {
    try { await ensureProviders(); } catch (e) { if (e.code !== 401) toast(`供应商加载失败：${e.message}`); }
  }
  renderChatHeader();
  renderChatMessages();
  renderComposerMeta();
  renderAttachPreview('chat');
  const input = $('#chatInput');
  if (input && !input.value) { input.value = safeGet('nexus.draft.' + state.engine) || ''; autoGrowTextarea(input); }
  await ensureChatForEngine(state.engine);
  if (state.engine === 'dsh') ensureDshModels().catch(() => {});
  if (state.view === 'chat') { renderChatHeader(); renderComposerMeta(); renderAttachPreview('chat'); }
}
async function ensureChatForEngine(key, opts = {}) {
  if (key === 'dot') return;
  const chat = getChat(key);
  const info = engineInfo(key);
  if (info.kind === 'model') {
    if (!state.providerLoaded) {
      try { await ensureProviders(); } catch (e) { if (e.code !== 401) toast(`供应商加载失败：${e.message}`); }
    }
    const p = findProvider(info.provider);
    if (!chat.model || String(chat.model).trim() === '') chat.model = state.modelPref[info.provider] || (p && p.selected_model) || (p && p.models && p.models[0]) || '';
  }
  if (opts.sessionId) {
    if (chat.streaming) toast('当前会话正在生成，请先停止或等待完成');
    else { chat.sessionId = opts.sessionId; chat.loadedFor = null; chat.messages = []; }
  }
  if (chat.sessions === null || opts.refreshSessions) {
    try {
      chat.sessions = await fetchSessionsForChat(chat);
      chat.sessionsError = null;
    } catch (e) {
      if (e.code !== 401) {
        chat.sessionsError = e.message;
        chat.sessions = chat.sessions || [];
        if (!opts.soft) toast(`会话列表加载失败：${e.message}`);
      }
    }
  }
  if (!chat.sessionId && chat.sessions && chat.sessions.length && !opts.newOnly && info.kind !== 'dshmac') {
    const pick = chat.sessions.find((s) => !s.archived) || chat.sessions[0];
    chat.sessionId = pick.id;
    chat.session = pick;
    chat.loadedFor = null;
    if (info.kind === 'model' && pick.model) chat.model = pick.model;
  }
  if (info.kind === 'dsh') {
    if (!state.dsh.models && !state.dsh.loadingModels) ensureDshModels().catch(() => {});
    if (chat.sessionId && !chat.dshConfig) loadDshConfig(chat).catch(() => {});
  }
  if (info.kind === 'dshmac') {
    if (!chat.macStatus) loadDshMacStatus(chat).catch(() => {});
    if (!chat.macModels) loadDshMacModels(chat).catch(() => {});
  }
  if (info.kind === 'codex' && !chat.codexStatus) loadCodexStatus(chat).catch(() => {});
  if (chat.sessionId && chat.loadedFor !== chat.sessionId && info.kind !== 'dshmac') {
    await loadChatMessages(chat);
  } else if (info.kind === 'dshmac' && chat.sessionId) {
    chat.loadedFor = chat.sessionId;
  }
  if (state.view === 'chat' && state.engine === key) {
    renderChatHeader();
    renderChatMessages(true);
    renderComposerMeta();
    renderAttachPreview('chat');
  }
}
async function refreshChatSoft() {
  if (state.view !== 'chat') return;
  const chat = currentChat();
  const kind = chatKindOf(chat);
  if (kind === 'dshmac') await loadDshMacStatus(chat).catch(() => {});
  if (kind === 'codex') await loadCodexStatus(chat).catch(() => {});
  if (state.view === 'chat') { renderChatHeader(); renderComposerMeta(); }
}
async function loadChatMessages(chat) {
  if (!chat.sessionId) { chat.messages = []; chat.loadedFor = null; return; }
  const kind = chatKindOf(chat);
  chat.loading = true;
  if (state.view === 'chat' && state.engine === chat.key) renderChatMessages();
  try {
    if (kind === 'model') {
      const res = await api(`api/chat/sessions/${encodeURIComponent(chat.sessionId)}`);
      chat.messages = Array.isArray(res.messages) ? res.messages : [];
      chat.session = res.session || chat.session;
      chat.usage = res.usage || null;
      if (chat.session && chat.session.model) chat.model = chat.session.model;
    } else if (kind === 'codex') {
      const res = await api(`api/codex/sessions/${encodeURIComponent(chat.sessionId)}/messages`);
      chat.messages = Array.isArray(res.messages) ? res.messages : [];
      chat.activities = Array.isArray(res.activities) ? res.activities : [];
      chat.session = res.session || chat.session;
    } else if (kind === 'hermes' || kind === 'dsh') {
      const agent = engineAgent(chat);
      const res = await api(`api/agents/${encodeURIComponent(agent)}/sessions/${encodeURIComponent(chat.sessionId)}/messages`);
      chat.messages = Array.isArray(res.messages) ? res.messages : [];
      chat.activities = Array.isArray(res.activities) ? res.activities : [];
    } else if (kind === 'dshmac') {
      chat.messages = chat.messages || [];
    }
    chat.loadedFor = chat.sessionId;
    chat.lastError = null;
  } catch (e) {
    if (e.code !== 401) {
      chat.messages = [];
      chat.loadedFor = chat.sessionId;
      chat.lastError = e.message;
      toast(`消息加载失败：${e.message}`);
    }
  } finally {
    chat.loading = false;
    if (state.view === 'chat' && state.engine === chat.key) { renderChatHeader(); renderChatMessages(true); }
  }
}

async function switchEngine(key) {
  if (!key) return;
  if (String(key).startsWith('model:') && !findProvider(key.slice(6))) {
    try { await ensureProviders(); } catch (e) { if (e.code !== 401) toast(`供应商加载失败：${e.message}`); }
  }
  const input = $('#chatInput');
  if (input) safeSet('nexus.draft.' + state.engine, input.value);
  closeSheet();
  if (key === state.engine) return;
  state.engine = key;
  safeSet('nexus.engine', key);
  const chat = getChat(key);
  if (input) { input.value = safeGet('nexus.draft.' + key) || ''; autoGrowTextarea(input); }
  renderChatHeader();
  renderChatMessages();
  renderComposerMeta();
  renderAttachPreview('chat');
  if (state.view === 'chat') await ensureChatForEngine(key);
}

/* ---------- 引擎选择 / 供应商入口 ---------- */
async function openEnginePicker() {
  openSheet('选择引擎', loadingHtml('读取供应商…'), { full: true });
  try { await ensureProviders(true); } catch (e) { if (e.code !== 401) setSheet('选择引擎', errorBannerHtml(e.message)); return; }
  const modelRows = state.providers.map((p) => {
    const info = engineInfo('model:' + p.id);
    const testBit = p.test ? (p.test.ok ? `测试通过${typeof p.test.latency_ms === 'number' ? ` · ${p.test.latency_ms} ms` : ''}` : `测试失败：${esc(p.test.error || '')}`) : '';
    return `<button type="button" class="list-row" data-action="switch-engine" data-engine="model:${esc(p.id)}">
      <div class="list-row-main">
        <div class="list-title">${esc(p.name || p.id)} ${p.configured ? '<span class="pill ok">已配置</span>' : '<span class="pill muted">未配置</span>'}${p.custom ? ' <span class="tag">自定义</span>' : ''}</div>
        <div class="list-sub">${esc(p.base_url || '')}${p.key_hint ? ` · Key ${esc(p.key_hint)}` : ''}</div>
        ${testBit ? `<div class="list-meta">${esc(testBit)}</div>` : ''}
      </div>
      ${info.key === state.engine ? '<span class="pill info">当前</span>' : '<svg class="chevron" viewBox="0 0 24 24"><path d="m9 6 6 6-6 6"/></svg>'}
    </button>`;
  }).join('');
  const agentRows = ['hermes', 'dsh', 'dshmac'].map((k) => {
    const info = ENGINE_META[k];
    return `<button type="button" class="list-row" data-action="switch-engine" data-engine="${k}">
      <div class="list-row-main">
        <div class="list-title">${esc(info.label)}</div>
        <div class="list-sub">${esc(info.sub)} · 具备工具执行能力</div>
      </div>
      ${state.engine === k ? '<span class="pill info">当前</span>' : '<svg class="chevron" viewBox="0 0 24 24"><path d="m9 6 6 6-6 6"/></svg>'}
    </button>`;
  }).join('');
  const codexRow = `<button type="button" class="list-row" data-action="switch-engine" data-engine="codex">
    <div class="list-row-main">
      <div class="list-title">Codex <span class="tag purple">官方应用</span></div>
      <div class="list-sub">独立入口与历史 · SSE · 可跳转 ChatGPT</div>
    </div>
    ${state.engine === 'codex' ? '<span class="pill info">当前</span>' : '<svg class="chevron" viewBox="0 0 24 24"><path d="m9 6 6 6-6 6"/></svg>'}
  </button>`;
  setSheet('选择引擎', `<div class="section-head"><span class="section-title">模型 · API</span><span class="section-actions"><button type="button" class="link-btn" data-action="provider-add">＋ 新增自定义</button></span></div>
    <div class="group list">${modelRows || emptyStateHtml('未读取到供应商', '检查 /api/providers 是否可用。', true)}</div>
    <div class="section-head" style="margin-top:18px"><span class="section-title">智能体 · Agent</span></div>
    <div class="group list">${agentRows}</div>
    <div class="section-head" style="margin-top:18px"><span class="section-title">官方应用</span></div>
    <div class="group list">${codexRow}</div>
    <div class="note-line">三类形态：模型 API（无工具执行） / 智能体（可执行工具） / 官方应用（Codex，可跳转 ChatGPT）。</div>`);
}

/* ---------- 会话创建 / 发送 ---------- */
async function createModelSession(chat) {
  const info = engineInfo(chat.key);
  const p = findProvider(info.provider);
  const model = chat.model || state.modelPref[info.provider] || (p && p.selected_model) || (p && p.models && p.models[0]) || '';
  const res = await api('api/chat/sessions', { method: 'POST', body: { provider: info.provider, model } });
  const s = res.session;
  chat.sessionId = s.id;
  chat.session = s;
  chat.messages = [];
  chat.loadedFor = s.id;
  chat.usage = null;
  chat.model = s.model || model;
  chat.sessions = [s, ...((chat.sessions || []).filter((x) => x.id !== s.id))];
  return s;
}
async function createAgentSession(chat, opts = {}) {
  const kind = chatKindOf(chat);
  const agent = engineAgent(chat);
  let res;
  if (kind === 'dsh') {
    const body = { title: opts.title || '新会话' };
    const cwd = opts.cwd !== undefined ? opts.cwd : chat.cwd;
    if (cwd) body.cwd = cwd;
    res = await api('api/agents/dsh/sessions', { method: 'POST', body });
  } else {
    res = await api(`api/agents/${encodeURIComponent(agent)}/sessions`, { method: 'POST', body: { title: opts.title || '新会话' } });
  }
  const s = res.session;
  chat.sessionId = s.id;
  chat.session = s;
  chat.messages = [];
  chat.loadedFor = s.id;
  chat.activities = [];
  chat.lastError = null;
  if (s.cwd) chat.cwd = s.cwd;
  chat.sessions = [s, ...((chat.sessions || []).filter((x) => x.id !== s.id))];
  if (kind === 'dsh' && chat.dshPendingConfig) {
    try { await applyDshConfig(chat, chat.dshPendingConfig, true); } catch (e) { toast(`模型配置失败：${e.message}`); }
  }
  return s;
}
async function createCodexSession(chat) {
  const res = await api('api/codex/sessions', { method: 'POST', body: { title: '新会话' } });
  const s = res.session;
  chat.sessionId = s.id;
  chat.session = s;
  chat.messages = [];
  chat.loadedFor = s.id;
  chat.activities = [];
  chat.lastError = null;
  chat.sessions = [s, ...((chat.sessions || []).filter((x) => x.id !== s.id))];
  return s;
}
async function newChatSession() {
  const chat = currentChat();
  const info = engineInfo(chat.key);
  if (chat.streaming) { toast('正在生成中，完成后再新建'); return; }
  closeSheet();
  try {
    if (info.kind === 'model') {
      await createModelSession(chat);
      toast('已新建会话');
      renderChatHeader(); renderChatMessages(true); renderComposerMeta();
    } else if (info.kind === 'hermes') {
      await createAgentSession(chat, { title: '新会话' });
      toast('已新建会话');
      renderChatHeader(); renderChatMessages(true); renderComposerMeta();
    } else if (info.kind === 'dsh') {
      state.dshDraft = { title: '', cwd: chat.cwd || '' };
      openDshNewSessionSheet();
    } else if (info.kind === 'codex') {
      await createCodexSession(chat);
      toast('已新建 Codex 会话');
      renderChatHeader(); renderChatMessages(true); renderComposerMeta();
    } else if (info.kind === 'dshmac') {
      chat.sessionId = null;
      chat.session = null;
      chat.cwd = null;
      chat.messages = [];
      chat.loadedFor = null;
      chat.activities = [];
      chat.lastError = null;
      chat.macTask = null;
      chat.macTaskId = null;
      chat.macPending = false;
      chat.streaming = false;
      chat.pending = null;
      if (chat.macTimer) { clearTimeout(chat.macTimer); chat.macTimer = null; }
      renderChatHeader(); renderChatMessages(true); renderComposerMeta();
      toast('已清空当前 Mac 任务上下文');
    }
  } catch (e) {
    if (e.code !== 401) toast(`新建失败：${e.message}`);
  }
}
async function sendModelMessage(chat, text, attachments, input) {
  const info = engineInfo(chat.key);
  if (!chat.sessionId) {
    try { await createModelSession(chat); } catch (e) { toast(`新建会话失败：${e.message}`); return; }
  }
  const sid = chat.sessionId;
  const imageItems = attachments.filter((i) => i.kind === 'image' && i.data);
  const images = imageItems.map((i) => ({ media_type: i.mediaType, data: i.data }));
  chat.messages.push({ role: 'user', text: text || (imageItems.length ? '［图片］' : ''), images: imageItems.map((i) => ({ url: i.preview })), ts: Date.now() });
  chat.pending = { text: '', status: '正在连接…', tools: [], error: null, ts: Date.now() };
  chat.streaming = true;
  chat.attach = [];
  if (input) { input.value = ''; autoGrowTextarea(input); }
  safeSet('nexus.draft.' + chat.key, '');
  haptic(10);
  renderChatHeader(); renderChatMessages(true); renderComposerMeta(); renderAttachPreview('chat');
  chat.abort = new AbortController();
  try {
    await streamPost(`api/chat/sessions/${encodeURIComponent(sid)}/messages`, { text, images }, (ev) => streamEventToChat(chat, ev), { signal: chat.abort.signal });
  } catch (e) {
    if (chat.pending) { chat.pending.error = e.message || '发送失败'; chat.pending.status = ''; }
  } finally {
    chat.abort = null;
    finalizePending(chat);
    renderChatHeader(); renderChatMessages(true); renderComposerMeta();
    refreshSessionsForChat(chat).catch(() => {});
  }
}
async function sendAgentMessage(chat, text, attachments, input) {
  const kind = chatKindOf(chat);
  const agent = engineAgent(chat);
  if (!chat.sessionId) {
    try { await createAgentSession(chat, { title: '新会话' }); } catch (e) { toast(`新建会话失败：${e.message}`); return; }
  }
  const sid = chat.sessionId;
  const uploaded = [];
  try {
    for (const it of attachments) {
      if (!it.file) continue;
      const meta = await uploadAttachment(agent, sid, it.file);
      uploaded.push({ ...meta, _agent: agent, _sid: sid });
    }
  } catch (e) { toast(`附件上传失败：${e.message}`); return; }
  let sendText = text;
  if (uploaded.length) {
    const refs = uploaded.map((a) => a.ref || `[附件] ${a.name} (id=${a.id})`).join('\n');
    sendText = sendText ? `${sendText}\n\n${refs}` : refs;
  }
  const imageItems = attachments.filter((i) => i.kind === 'image' && i.data);
  chat.messages.push({
    role: 'user', text: text || (attachments.length ? '［附件］' : '［图片］'),
    images: imageItems.map((i) => ({ url: i.preview })), attachments: uploaded, ts: Date.now(),
  });
  chat.pending = { text: '', status: '正在连接…', tools: [], error: null, ts: Date.now() };
  chat.streaming = true;
  chat.attach = [];
  if (input) { input.value = ''; autoGrowTextarea(input); }
  safeSet('nexus.draft.' + chat.key, '');
  haptic(10);
  renderChatHeader(); renderChatMessages(true); renderComposerMeta(); renderAttachPreview('chat');
  chat.abort = new AbortController();
  try {
    await streamPost(`api/agents/${encodeURIComponent(agent)}/sessions/${encodeURIComponent(sid)}/message`, {
      text: sendText,
      images: imageItems.map((i) => ({ data: i.data, mediaType: i.mediaType, name: i.name })),
    }, (ev) => streamEventToChat(chat, ev), { signal: chat.abort.signal });
  } catch (e) {
    if (chat.pending) { chat.pending.error = e.message || '发送失败'; chat.pending.status = ''; }
  } finally {
    chat.abort = null;
    finalizePending(chat);
    renderChatHeader(); renderChatMessages(true); renderComposerMeta();
    refreshSessionsForChat(chat).catch(() => {});
    if (kind === 'dsh' && chat.sessionId) loadDshConfig(chat).catch(() => {});
  }
}
async function sendCodexMessage(chat, text, attachments, input) {
  if (attachments.length) { toast('Codex 当前仅支持文本消息'); return; }
  if (!chat.sessionId) {
    try { await createCodexSession(chat); } catch (e) { toast(`新建会话失败：${e.message}`); return; }
  }
  const sid = chat.sessionId;
  chat.messages.push({ role: 'user', text, ts: Date.now() });
  chat.pending = { text: '', status: '正在连接 Codex…', tools: [], error: null, ts: Date.now() };
  chat.streaming = true;
  if (input) { input.value = ''; autoGrowTextarea(input); }
  safeSet('nexus.draft.' + chat.key, '');
  renderChatHeader(); renderChatMessages(true); renderComposerMeta();
  chat.abort = new AbortController();
  try {
    await streamPost(`api/codex/sessions/${encodeURIComponent(sid)}/messages`, { text }, (ev) => streamEventToChat(chat, ev), { signal: chat.abort.signal });
  } catch (e) {
    if (chat.pending) {
      if (e.code === 409 || (e.data && e.data.error === 'busy')) chat.pending.error = 'Codex 正在处理上一轮，请稍候或停止';
      else chat.pending.error = e.message || '发送失败';
      chat.pending.status = '';
    }
  } finally {
    chat.abort = null;
    finalizePending(chat);
    renderChatHeader(); renderChatMessages(true); renderComposerMeta();
    refreshSessionsForChat(chat).catch(() => {});
    loadCodexStatus(chat).catch(() => {});
  }
}
async function stopGenerationFor(chat) {
  if (!chat.streaming) return;
  const kind = chatKindOf(chat);
  if (chat.pending) { chat.pending.status = '正在请求停止…'; scheduleChatRender(chat); }
  try {
    if (kind === 'model') await api(`api/chat/sessions/${encodeURIComponent(chat.sessionId)}/stop`, { method: 'POST', body: {} });
    else if (kind === 'hermes' || kind === 'dsh') await api(`api/agents/${encodeURIComponent(engineAgent(chat))}/sessions/${encodeURIComponent(chat.sessionId)}/stop`, { method: 'POST', body: {} });
    else if (kind === 'codex') await api(`api/codex/sessions/${encodeURIComponent(chat.sessionId)}/stop`, { method: 'POST', body: {} });
    else if (kind === 'dshmac' && chat.macTaskId) await api(`api/dsh-mac/tasks/${encodeURIComponent(chat.macTaskId)}/cancel`, { method: 'POST', body: {} });
    else if (kind === 'dshmac') { chat.streaming = false; chat.macPending = false; if (chat.pending) { chat.pending.error = '已取消'; chat.pending.status = ''; } finalizePending(chat); scheduleChatRender(chat); return; }
    toast('已发送停止请求');
  } catch (e) {
    toast(e.message);
    if (chat.pending) { chat.pending.status = ''; scheduleChatRender(chat); }
  }
}
async function handleSendAction(context) {
  if (context === 'dot') {
    if (state.dotChat.streaming) await stopGenerationFor(state.dotChat);
    else await sendDotMessage();
    return;
  }
  const chat = currentChat();
  if (chat.streaming) { await stopGenerationFor(chat); return; }
  const input = $('#chatInput');
  const text = (input?.value || '').trim();
  const attachments = chat.attach.slice();
  if (!text && !attachments.length) return;
  const kind = chatKindOf(chat);
  if (kind === 'model') await sendModelMessage(chat, text, attachments, input);
  else if (kind === 'hermes' || kind === 'dsh') await sendAgentMessage(chat, text, attachments, input);
  else if (kind === 'codex') await sendCodexMessage(chat, text, attachments, input);
  else if (kind === 'dshmac') await sendDshMacMessage(chat, text, attachments, input);
}

/* ---------- 会话抽屉（列表/切换/新建/重命名/删除/归档） ---------- */
async function openChatSessionsSheet() {
  const chat = currentChat();
  const info = engineInfo(chat.key);
  if (chat.streaming) { toast('正在生成中，完成后再切换会话'); return; }
  openSheet('会话', loadingHtml('读取会话…'), { full: info.kind === 'model' || info.kind === 'dshmac' || info.kind === 'codex' });
  try {
    chat.sessions = await fetchSessionsForChat(chat);
    chat.sessionsError = null;
  } catch (e) {
    if (e.code !== 401) setSheet('会话', errorBannerHtml(e.message));
    return;
  }
  state.sessionsSheet = { engine: chat.key, query: '', showArchived: false };
  renderSessionsSheet();
}
function renderSessionsSheet() {
  const chat = currentChat();
  const info = engineInfo(chat.key);
  const q = String(state.sessionsSheet.query || '').trim().toLowerCase();
  const sessions = chat.sessions || [];
  const isAgent = info.kind === 'hermes' || info.kind === 'dsh';
  const controls = isAgent
    ? `<div style="display:flex;gap:8px;align-items:center;margin-bottom:8px"><input id="sessionSearch" class="input search-input" style="margin:0;flex:1" placeholder="搜索会话…" value="${esc(state.sessionsSheet.query)}" autocomplete="off" aria-label="搜索会话"><label class="checkbox-row" style="white-space:nowrap;font-size:12px"><input id="sessionShowArchived" type="checkbox" ${state.sessionsSheet.showArchived ? 'checked' : ''}> 归档</label></div>`
    : `<input id="sessionSearch" class="input search-input" placeholder="搜索会话…" value="${esc(state.sessionsSheet.query)}" autocomplete="off" aria-label="搜索会话">`;
  const visible = sessions.filter((s) => {
    if (q && !(String(s.title || '').toLowerCase().includes(q) || String(s.id || '').toLowerCase().includes(q))) return false;
    if (isAgent && s.archived && !state.sessionsSheet.showArchived) return false;
    return true;
  }).sort((a, b) => (Number(b.updated_at) || 0) - (Number(a.updated_at) || 0));
  const rows = visible.map((s) => {
    const current = s.id === chat.sessionId;
    const sub = [];
    if (s.model) sub.push(esc(s.model));
    if (s.live) sub.push('运行中');
    if (s.message_count !== undefined && s.message_count !== null) sub.push(`${s.message_count} 条消息`);
    if (s.archived) sub.push('已归档');
    sub.push(esc(timeAgo(s.updated_at || s.created_at)));
    if (info.kind === 'model' && s.provider) sub.push(esc(s.provider));
    if (info.kind === 'dshmac' && s.source) sub.push(esc(s.source));
    let ops = '';
    if (info.kind === 'model') {
      ops = `<button type="button" class="icon-btn small" data-action="rename-model-session" data-sid="${esc(s.id)}" aria-label="重命名">✎</button><button type="button" class="icon-btn small" data-action="delete-model-session" data-sid="${esc(s.id)}" aria-label="删除">×</button>`;
    } else if (isAgent) {
      ops = `<button type="button" class="icon-btn small" data-action="rename-agent-session" data-sid="${esc(s.id)}" aria-label="重命名">✎</button><button type="button" class="icon-btn small" data-action="${s.archived ? 'unarchive-agent-session' : 'archive-agent-session'}" data-sid="${esc(s.id)}" aria-label="${s.archived ? '取消归档' : '归档'}">${s.archived ? '↩' : '▣'}</button>`;
    }
    return `<div class="list-row" style="align-items:center">
      <button type="button" class="session-main-btn" data-action="switch-chat-session" data-sid="${esc(s.id)}">
        <div class="list-title">${esc(s.title || '未命名会话')}${current ? ' <span class="pill info">当前</span>' : ''}</div>
        <div class="list-sub">${sub.filter(Boolean).join(' · ')}</div>
      </button>
      ${ops ? `<div style="display:flex;gap:2px;flex:none">${ops}</div>` : ''}
    </div>`;
  }).join('');
  let footer = '';
  if (info.kind === 'model') footer = `<button type="button" class="btn primary block" data-action="chat-new" style="margin-bottom:10px">＋ 新建会话</button>`;
  else if (info.kind === 'hermes' || info.kind === 'codex') footer = `<button type="button" class="btn primary block" data-action="chat-new" style="margin-bottom:10px">＋ 新建会话</button>`;
  else if (info.kind === 'dsh') footer = `<button type="button" class="btn primary block" data-action="chat-new" style="margin-bottom:10px">＋ 新建 DSH 会话（可选 cwd）</button>`;
  else if (info.kind === 'dshmac') footer = `<button type="button" class="btn primary block" data-action="chat-new" style="margin-bottom:10px">＋ 新任务（清空当前上下文）</button>`;
  const note = info.kind === 'dshmac' && chat.macNote ? `<div class="note-line">${esc(chat.macNote)}</div>` : '';
  const emptyText = info.kind === 'dshmac' ? '没有可读取的 Mac 会话' : (info.kind === 'model' ? '还没有模型会话' : '还没有会话');
  setSheet('会话', `${footer}${controls}${note}<div class="group list">${rows || emptyStateHtml(emptyText, '', true)}</div>`);
}
async function switchChatSession(sid) {
  const chat = currentChat();
  const kind = chatKindOf(chat);
  if (chat.streaming) { toast('正在生成中，完成后再切换'); return; }
  const s = (chat.sessions || []).find((x) => x.id === sid);
  closeSheet();
  chat.sessionId = sid;
  chat.session = s || null;
  chat.loadedFor = null;
  chat.messages = [];
  if (kind === 'model' && s && s.model) chat.model = s.model;
  if (kind === 'dshmac') {
    chat.loadedFor = sid;
    chat.macTask = null;
    chat.macTaskId = null;
    chat.macPending = false;
    renderChatHeader(); renderChatMessages(true); renderComposerMeta();
    return;
  }
  renderChatHeader(); renderChatMessages(); renderComposerMeta();
  await loadChatMessages(chat);
  if (kind === 'dsh') loadDshConfig(chat).catch(() => {});
  if (kind === 'codex') loadCodexStatus(chat).catch(() => {});
  renderChatHeader(); renderChatMessages(true); renderComposerMeta();
}

/* ---------- DSH Server 模型 / 配置 / 信息 ---------- */
async function ensureDshModels(force = false) {
  if (state.dsh.models && !force) return state.dsh.models;
  if (state.dsh.loadingModels) return state.dsh.models;
  state.dsh.loadingModels = true;
  try {
    state.dsh.models = await api('api/dsh-server/models');
    state.dsh.modelsError = null;
  } catch (e) {
    if (e.code !== 401) {
      state.dsh.modelsError = e.message;
      if (!state.dsh.models) state.dsh.models = { default: null, groups: [], count: 0, reasoning_efforts: [] };
    }
  } finally {
    state.dsh.loadingModels = false;
    if (state.view === 'chat' && state.engine === 'dsh') renderComposerMeta();
  }
  return state.dsh.models;
}
function parseDshChoice(v) {
  const s = String(v || '');
  if (!s) return { provider: '', model: '' };
  const idx = s.indexOf('|');
  if (idx < 0) return { provider: '', model: s };
  return { provider: s.slice(0, idx), model: s.slice(idx + 1) };
}
async function loadDshConfig(chat) {
  if (!chat.sessionId) return null;
  const raw = await api(`api/dsh-server/sessions/${encodeURIComponent(chat.sessionId)}/config`);
  const cfg = (raw && raw.config && typeof raw.config === 'object') ? raw.config : (raw || {});
  const provider = cfg.provider || cfg.providerId || '';
  const model = cfg.model || cfg.modelId || '';
  const reasoning = cfg.reasoning_effort || cfg.reasoningEffort || '';
  chat.dshConfig = { provider, model, reasoning_effort: reasoning };
  if (provider || model) {
    chat.dshProvider = provider;
    chat.model = model;
    chat.dshReasoning = reasoning;
    if (provider && model) chat.dshChoice = `${provider}|${model}`;
  }
  if (state.view === 'chat' && state.engine === 'dsh') { renderComposerMeta(); renderChatHeader(); }
  return chat.dshConfig;
}
async function applyDshConfig(chat, cfg, silent = false) {
  if (!chat.sessionId) { chat.dshPendingConfig = cfg; return null; }
  const body = { ...cfg };
  if (body.provider || body.model) {
    if (!body.provider || !body.model) {
      const cur = chat.dshConfig || {};
      if (!body.provider) body.provider = cur.provider || chat.dshProvider;
      if (!body.model) body.model = cur.model || chat.model;
    }
  }
  if (!body.provider || !body.model) {
    if (body.provider === undefined && body.model === undefined) {
      // 仅更新 reasoning
      const cur = chat.dshConfig || {};
      if (cur.provider && cur.model) { body.provider = cur.provider; body.model = cur.model; }
    }
  }
  if (body.reasoning_effort === '') { delete body.reasoning_effort; body.reset_reasoning_effort = true; }
  if (!body.provider || !body.model) {
    if (body.reasoning_effort !== undefined || body.reset_reasoning_effort) {
      if (!chat.sessionId) { chat.dshPendingConfig = cfg; return null; }
      throw new Error('缺少当前模型信息，无法只更新推理档位');
    }
  }
  const res = await api(`api/dsh-server/sessions/${encodeURIComponent(chat.sessionId)}/config`, { method: 'POST', body });
  const out = (res && res.config && typeof res.config === 'object') ? res.config : (res || {});
  const provider = out.provider || out.providerId || body.provider || chat.dshProvider || '';
  const model = out.model || out.modelId || body.model || chat.model || '';
  const reasoning = out.reasoning_effort || out.reasoningEffort || (body.reset_reasoning_effort ? '' : (body.reasoning_effort || ''));
  chat.dshConfig = { provider, model, reasoning_effort: reasoning };
  chat.dshProvider = provider;
  chat.model = model;
  chat.dshReasoning = reasoning;
  if (provider && model) chat.dshChoice = `${provider}|${model}`;
  chat.dshPendingConfig = null;
  if (!silent) toast('模型配置已保存');
  if (state.view === 'chat' && state.engine === 'dsh') { renderComposerMeta(); renderChatHeader(); }
  return chat.dshConfig;
}
async function handleDshModelSelect(v) {
  const chat = currentChat();
  if (!v) return;
  const { provider, model } = parseDshChoice(v);
  chat.dshChoice = v;
  chat.dshProvider = provider;
  chat.model = model;
  const cfg = { provider: provider || undefined, model, ...(chat.dshReasoning ? { reasoning_effort: chat.dshReasoning } : {}) };
  if (!provider) delete cfg.provider;
  if (chat.sessionId) {
    try { await applyDshConfig(chat, cfg); } catch (e) { toast(e.message); }
  } else {
    chat.dshPendingConfig = cfg;
    toast('已选择模型，新建会话后生效');
  }
  renderComposerMeta(); renderChatHeader();
}
async function openDshModelsSheet() {
  const chat = currentChat();
  openSheet('DSH 模型配置', loadingHtml('读取模型目录…'), { full: true });
  try {
    await ensureDshModels(true);
    if (chat.sessionId && !chat.dshConfig) await loadDshConfig(chat).catch(() => {});
  } catch (e) { /* ensureDshModels catches */ }
  const models = state.dsh.models || { groups: [], reasoning_efforts: [], default: null };
  const list = [];
  for (const g of (models.groups || [])) {
    for (const m of (g.models || [])) list.push({ val: `${g.provider || ''}|${m.id}`, label: `${g.provider || 'provider'} / ${m.name || m.id}${m.context_window ? ` · ${fmtTokens(m.context_window)} ctx` : ''}`, raw: m });
  }
  const def = models.default && typeof models.default === 'object' ? models.default : null;
  const chatVal = chat.dshChoice || (chat.dshConfig && chat.dshConfig.model ? `${chat.dshConfig.provider || ''}|${chat.dshConfig.model}` : '');
  const fallbackVal = def && def.provider && def.model ? `${def.provider}|${def.model}` : '';
  const currentVal = chatVal || fallbackVal;
  if (currentVal && !list.some((x) => x.val === currentVal)) list.unshift({ val: currentVal, label: currentVal.replace('|', ' / ') });
  if (!list.length) {
    setSheet('DSH 模型配置', `${state.dsh.modelsError ? errorBannerHtml(`模型加载失败：${state.dsh.modelsError}`) : emptyStateHtml('未获取到 DSH 模型', '检查 DSH Server 是否在线。')}<div class="inline-actions"><button type="button" class="btn small" data-action="dsh-models-retry">重试</button></div>`);
    return;
  }
  const selectedModel = list.find((x) => x.val === currentVal)?.raw || null;
  const efforts = (models.reasoning_efforts && models.reasoning_efforts.length ? models.reasoning_efforts : (selectedModel && selectedModel.reasoning && selectedModel.reasoning.efforts) || ['low', 'medium', 'high']);
  const effortVals = efforts.map((e) => typeof e === 'string' ? e : (e.id || e.value || '')).filter(Boolean);
  const curReason = chat.dshReasoning || (chat.dshConfig && chat.dshConfig.reasoning_effort) || (selectedModel && selectedModel.reasoning && selectedModel.reasoning.default) || '';
  const effortOpts = `<option value="">不设置</option>${effortVals.map((e) => `<option value="${esc(e)}" ${e === curReason ? 'selected' : ''}>${esc(e)}</option>`).join('')}`;
  setSheet('DSH 模型配置', `<div class="form-section">
    <div class="field"><label class="field-label" for="dshCfgModel">模型</label><select id="dshCfgModel" class="select">${list.map((x) => `<option value="${esc(x.val)}" ${x.val === currentVal ? 'selected' : ''}>${esc(x.label)}</option>`).join('')}</select></div>
    <div class="field"><label class="field-label" for="dshCfgReasoning">推理档位 reasoning_effort</label><select id="dshCfgReasoning" class="select">${effortOpts}</select></div>
    <div class="form-actions"><button type="button" class="btn primary small" data-action="dsh-config-save">保存</button></div>
    <div class="note-line">${chat.sessionId ? '保存后对当前会话后续轮次生效。' : '当前未选择会话；保存后将在新建 DSH 会话时应用。'} 默认：${esc(def && def.model ? `${def.provider || ''} / ${def.model}` : NA)}</div>
  </div>`);
}
async function saveDshModelsSheet() {
  const chat = currentChat();
  const v = valOf('dshCfgModel') || ($('#dshCfgModel')?.value || '');
  const reasoning = $('#dshCfgReasoning')?.value || '';
  if (!v) { toast('请选择模型'); return; }
  const { provider, model } = parseDshChoice(v);
  if (!provider || !model) { toast('模型配置缺少 provider 或 model'); return; }
  const cfg = { provider, model };
  if (reasoning) cfg.reasoning_effort = reasoning;
  chat.dshChoice = v; chat.dshProvider = provider; chat.model = model; chat.dshReasoning = reasoning;
  try {
    if (chat.sessionId) await applyDshConfig(chat, cfg);
    else { chat.dshPendingConfig = cfg; toast('已选择，新建 DSH 会话时应用'); }
    closeSheet();
    renderComposerMeta(); renderChatHeader();
  } catch (e) { toast(e.message); }
}
function openDshNewSessionSheet() {
  const chat = currentChat();
  if (!state.dshDraft) state.dshDraft = { title: '', cwd: chat.cwd || '' };
  renderDshNewSessionSheet();
}
function renderDshNewSessionSheet() {
  const d = state.dshDraft || { title: '', cwd: '' };
  setSheet('新建 DSH 会话', `<div class="form-section">
    <div class="field"><label class="field-label" for="dshNewTitle">标题</label><input id="dshNewTitle" class="input" value="${esc(d.title)}" placeholder="新会话"></div>
    <div class="field"><label class="field-label" for="dshNewCwd">工作目录 cwd（可选）</label><input id="dshNewCwd" class="input" value="${esc(d.cwd)}" placeholder="/opt/data/..." autocomplete="off" autocapitalize="off" spellcheck="false"></div>
    <div class="field-hint">留空使用 DSH 默认目录；可 <button type="button" class="link-btn" data-action="dsh-new-browse">浏览工作空间</button> 或 <button type="button" class="link-btn" data-action="dsh-new-workspaces">从工作空间选择</button>。</div>
    <div class="form-actions"><button type="button" class="btn primary small" data-action="dsh-new-create">创建</button><button type="button" class="btn small" data-action="dsh-new-browse">浏览目录</button></div>
  </div>`);
}
function dshDraftFromInputs() {
  state.dshDraft = { title: valOf('dshNewTitle'), cwd: valOf('dshNewCwd') };
}
async function createDshFromSheet() {
  const chat = currentChat();
  const title = valOf('dshNewTitle') || '新会话';
  const cwd = valOf('dshNewCwd');
  try {
    await createAgentSession(chat, { title, cwd });
    state.dshDraft = null;
    closeSheet();
    toast('已新建 DSH 会话');
    renderChatHeader(); renderChatMessages(true); renderComposerMeta(); renderAttachPreview('chat');
  } catch (e) { if (e.code !== 401) toast(`新建失败：${e.message}`); }
}
async function openDshMoreSheet() {
  const chat = currentChat();
  openSheet('DSH Server', loadingHtml('读取 DSH 信息…'), { full: true });
  const reqs = [
    api('api/dsh-server/status').catch((e) => ({ __error: e.message, __code: e.code })),
    api('api/dsh-server/schedules').catch((e) => ({ __error: e.message })),
    api('api/dsh-server/workspaces').catch((e) => ({ __error: e.message })),
    chat.sessionId ? api(`api/dsh-server/usage?sessionId=${encodeURIComponent(chat.sessionId)}`).catch((e) => ({ __error: e.message, __code: e.code })) : Promise.resolve(null),
  ];
  const [status, schedules, workspaces, usage] = await Promise.all(reqs);
  const statusHtml = status && !status.__error ? `
    <div class="kv-list">
      <div class="kv-row"><span class="k">在线</span><span class="v">${status.online ? pill('在线', 'ok', true) : pill('离线', 'muted', true)}</span></div>
      <div class="kv-row"><span class="k">版本</span><span class="v">${esc(orNA(status.version))}${status.plugin_version ? ` · 插件 ${esc(status.plugin_version)}` : ''}</span></div>
      <div class="kv-row"><span class="k">工作空间 / 会话</span><span class="v">${esc(orNA(status.workspaces_count))} / ${esc(orNA(status.sessions_count))}</span></div>
      <div class="kv-row"><span class="k">能力</span><span class="v">${esc((status.capabilities || []).join('、') || NA)}</span></div>
      <div class="kv-row"><span class="k">采样</span><span class="v">${esc(clock(status.fetched_at) || NA)}</span></div>
    </div>` : errorBannerHtml(`状态读取失败：${(status && status.__error) || '未知错误'}`);
  let usageHtml = '';
  if (!chat.sessionId) usageHtml = `<div class="block-note">当前未选择 DSH 会话，选择后显示该会话用量。</div>`;
  else if (!usage) usageHtml = `<div class="block-note">未获取到用量。</div>`;
  else if (usage.__error) {
    usageHtml = usage.__code === 404 ? `<div class="block-note">该会话暂无用量记录（未获取到）。</div>` : errorBannerHtml(`用量读取失败：${usage.__error}`);
  } else {
    const u = usage.usage && typeof usage.usage === 'object' ? usage.usage : usage;
    const rows = [];
    for (const [k, v] of Object.entries(u || {})) {
      if (v === null || v === undefined) continue;
      const text = typeof v === 'object' ? JSON.stringify(v) : String(v);
      rows.push(`<div class="kv-row"><span class="k">${esc(k)}</span><span class="v">${esc(text)}</span></div>`);
    }
    usageHtml = rows.length ? `<div class="kv-list">${rows.join('')}</div>` : `<div class="block-note">未获取到用量。</div>`;
  }
  let schedHtml = '';
  if (schedules && schedules.__error) schedHtml = errorBannerHtml(schedules.__error);
  else {
    const items = (schedules && schedules.items) || [];
    schedHtml = items.length ? `<div class="group list">${items.map((s) => `<div class="list-row"><div class="list-row-main"><div class="list-title">${esc(s.title || s.id || '定时任务')}</div><div class="list-sub">${esc(s.schedule || NA)} · 下次 ${esc(clock(s.next_run_at) || NA)} · 上次 ${esc(clock(s.last_run_at) || NA)}</div></div>${pill(s.running ? '执行中' : (s.enabled ? '已启用' : '已暂停'), s.running ? 'warn' : (s.enabled ? 'ok' : 'muted'), true)}</div>`).join('')}</div>` : emptyStateHtml('没有定时任务', '', true);
  }
  let wsHtml = '';
  if (workspaces && workspaces.__error) wsHtml = errorBannerHtml(workspaces.__error);
  else {
    const items = (workspaces && workspaces.workspaces) || [];
    wsHtml = items.length ? `<div class="group list">${items.map((w) => `<button type="button" class="list-row" data-action="browse-source" data-source="dsh-server" data-path="${esc(w.path || '')}"><div class="list-row-main"><div class="list-title">${esc(w.title || w.path || '工作空间')}</div><div class="list-sub">${esc(w.path || '')}${w.session_ids && w.session_ids.length ? ` · ${w.session_ids.length} 个会话` : ''}</div></div><svg class="chevron" viewBox="0 0 24 24"><path d="m9 6 6 6-6 6"/></svg></button>`).join('')}</div>` : emptyStateHtml('未读取到工作空间', '', true);
  }
  setSheet('DSH Server', `<div class="section-head"><span class="section-title">状态</span></div>${statusHtml}
    <div class="section-head" style="margin-top:16px"><span class="section-title">当前会话用量</span></div>${usageHtml}
    <div class="section-head" style="margin-top:16px"><span class="section-title">定时任务</span></div>${schedHtml}
    <div class="section-head" style="margin-top:16px"><span class="section-title">工作空间与文件</span><span class="section-actions"><button type="button" class="link-btn" data-action="browse-source" data-source="dsh-server">文件浏览</button></span></div>${wsHtml}`);
}

/* ---------- DSH Mac：状态 / 任务轮询 / 信息 / 文件 ---------- */
async function loadDshMacStatus(chat) {
  try {
    const st = await api('api/dsh-mac/status');
    chat.macStatus = st;
    chat.macStatusError = null;
  } catch (e) {
    if (e.code !== 401) { chat.macStatusError = e.message; if (!chat.macStatus) chat.macStatus = null; }
  }
  if (state.view === 'chat' && state.engine === chat.key) { renderComposerMeta(); renderChatHeader(); }
  return chat.macStatus;
}
async function loadDshMacModels(chat) {
  try {
    chat.macModels = await api('api/dsh-mac/models');
    chat.macModelsError = null;
  } catch (e) {
    if (e.code !== 401) { chat.macModelsError = e.message; if (!chat.macModels) chat.macModels = { models: [], default: null, note: '模型读取失败' }; }
  }
  if (state.view === 'chat' && state.engine === chat.key) renderComposerMeta();
  return chat.macModels;
}
const DSHMAC_TERMINAL = ['completed', 'failed', 'cancelled', 'canceled', 'error', 'timeout', 'done', 'success', 'succeeded'];
async function sendDshMacMessage(chat, text, attachments, input) {
  if (chat.streaming) return;
  const uploaded = [];
  try {
    for (const it of attachments) {
      if (!it.file) continue;
      const b64 = await readAsBase64(it.file);
      const r = await api('api/dsh-mac/files/upload', { method: 'POST', body: { name: it.name, content_base64: b64 } });
      uploaded.push(r);
    }
  } catch (e) { toast(`附件上传失败：${e.message}`); return; }
  let prompt = text;
  if (uploaded.length) {
    const refs = uploaded.map((u) => `[附件] ${u.path || u.name || ''}`).join('\n');
    prompt = prompt ? `${prompt}\n\n${refs}` : refs;
  }
  if (!prompt) return;
  chat.messages.push({ role: 'user', text: text || '［附件］', attachments: uploaded.map((u) => ({ id: u.path || u.name || '', name: u.path || u.name || '附件', _agent: 'dshmac', _sid: '' })), ts: Date.now() });
  chat.pending = { text: '', status: '正在创建 Mac 任务…', tools: [], events: [], error: null, ts: Date.now() };
  chat.streaming = true;
  chat.macPending = true;
  chat.macTask = null;
  chat.macTaskId = null;
  chat.macAfter = 0;
  chat.attach = [];
  if (input) { input.value = ''; autoGrowTextarea(input); }
  safeSet('nexus.draft.' + chat.key, '');
  haptic(10);
  renderChatHeader(); renderChatMessages(true); renderComposerMeta(); renderAttachPreview('chat');
  try {
    const body = { prompt };
    if (chat.cwd) body.cwd = chat.cwd;
    if (chat.sessionId) body.session_id = chat.sessionId;
    const res = await api('api/dsh-mac/tasks', { method: 'POST', body });
    const task = res && res.task;
    if (!task || !task.id) throw new Error('未返回 Mac 任务标识');
    chat.macTask = task;
    chat.macTaskId = task.id;
    chat.macAfter = 0;
    await pollDshMacTask(chat, task.id);
  } catch (e) {
    if (e.code !== 401) {
      if (chat.pending) { chat.pending.error = e.message || '创建任务失败'; chat.pending.status = ''; }
      finalizePending(chat);
      chat.macPending = false;
      renderChatHeader(); renderChatMessages(true); renderComposerMeta();
    }
  }
}
function pollDshMacTask(chat, taskId, attempt = 0) {
  return new Promise((resolve) => {
    const tick = async () => {
      if (!chat.streaming || chat.macTaskId !== taskId) { resolve(); return; }
      try {
        const d = await api(`api/dsh-mac/tasks/${encodeURIComponent(taskId)}?after=${chat.macAfter}`);
        if (chat.macTaskId !== taskId) { resolve(); return; }
        const task = d.task || {};
        const events = Array.isArray(d.events) ? d.events : [];
        chat.macTask = task;
        for (const ev of events) {
          const seq = Number(ev.seq) || 0;
          if (seq > chat.macAfter) chat.macAfter = seq;
        }
        const p = chat.pending;
        if (events.length && p) {
          const texts = events.map((ev) => ev.text || ev.type || '').filter(Boolean);
          p.events = [...(p.events || []), ...texts].slice(-6);
        }
        const status = String(task.status || '').toLowerCase();
        const terminal = DSHMAC_TERMINAL.includes(status);
        const out = task.output_excerpt || (p && p.text) || '';
        if (p) {
          if (status === 'running' || status === 'pending' || status === 'queued' || status === '') p.status = 'Mac 任务执行中…';
          else if (!terminal) p.status = `任务状态：${task.status}`;
          if (task.output_excerpt) p.text = task.output_excerpt;
          if (task.error) p.error = String(task.error);
        }
        scheduleChatRender(chat);
        if (terminal) {
          const finalErr = task.error || (status === 'failed' || status === 'error' || status === 'timeout' ? '任务失败' : '');
          if (out) chat.messages.push({ role: 'assistant', text: finalErr && !out.includes(finalErr) ? `${out}\n\n> ⚠️ ${finalErr}` : out, ts: Date.now() });
          else if (finalErr) chat.messages.push({ role: 'assistant', error: true, text: `⚠️ ${finalErr}`, ts: Date.now() });
          else chat.messages.push({ role: 'assistant', text: `（任务${task.status || '已结束'}，未返回输出）`, ts: Date.now() });
          chat.pending = null;
          chat.streaming = false;
          chat.macPending = false;
          chat.macTimer = null;
          renderChatHeader(); renderChatMessages(true); renderComposerMeta();
          refreshSessionsForChat(chat).catch(() => {});
          loadDshMacStatus(chat).catch(() => {});
          resolve();
          return;
        }
        chat.macTimer = setTimeout(tick, 900);
      } catch (e) {
        if (e.code === 401) { resolve(); return; }
        attempt += 1;
        if (attempt >= 4) {
          if (chat.pending) { chat.pending.error = `轮询任务失败：${e.message}`; chat.pending.status = ''; }
          finalizePending(chat);
          chat.macPending = false;
          renderChatHeader(); renderChatMessages(true); renderComposerMeta();
          resolve();
          return;
        }
        chat.macTimer = setTimeout(tick, 1500 * attempt);
      }
    };
    tick();
  });
}
function pickLocalFile(cb) {
  const inp = document.createElement('input');
  inp.type = 'file';
  inp.accept = ATTACH_EXTENSIONS.map((e) => '.' + e).join(',');
  inp.onchange = () => { const f = inp.files && inp.files[0]; if (f) cb(f); };
  inp.click();
}
async function openDshMacCwdSheet() {
  const chat = currentChat();
  openSheet('Mac 工作目录', loadingHtml('读取工作空间…'));
  let ws = [];
  try { ws = (await api('api/dsh-mac/workspaces')).workspaces || []; } catch (e) { if (e.code !== 401) setSheet('Mac 工作目录', errorBannerHtml(e.message)); return; }
  const rows = ws.map((w) => `<button type="button" class="list-row" data-action="dshmac-set-cwd" data-path="${esc(w.path || '')}">
    <div class="list-row-main"><div class="list-title">${esc(w.title || w.path || '工作空间')}</div><div class="list-sub">${esc(w.path || '')}</div></div>
    ${w.exists === false ? pill('不存在', 'muted') : pill('可选', 'ok')}
  </button>`).join('');
  setSheet('Mac 工作目录', `<div class="group list">${rows || emptyStateHtml('未读取到工作空间', '', true)}</div>
    <div class="inline-actions"><button type="button" class="btn small" data-action="browse-source" data-source="dsh-mac" data-pick="1">浏览目录</button><button type="button" class="btn small" data-action="dshmac-clear-cwd">清空工作目录</button></div>
    <div class="note-line">当前：${esc(chat.cwd || '未指定（使用 Mac 默认）')}</div>`);
}
async function openDshMacInfo() {
  const chat = currentChat();
  openSheet('DSH Mac', loadingHtml('读取 Mac 状态…'), { full: true });
  const reqs = [
    api('api/dsh-mac/status').catch((e) => ({ __error: e.message })),
    api('api/dsh-mac/workspaces').catch((e) => ({ __error: e.message })),
    api('api/dsh-mac/models').catch((e) => ({ __error: e.message })),
    api('api/dsh-mac/schedules').catch((e) => ({ __error: e.message })),
    api('api/dsh-mac/tasks').catch((e) => ({ __error: e.message })),
  ];
  const [status, ws, models, sched, tasks] = await Promise.all(reqs);
  let statusHtml = '';
  if (status && !status.__error) {
    chat.macStatus = status;
    const caps = (status.capabilities || []).map((c) => `<div class="kv-row"><span class="k">${esc(c.name || '能力')}</span><span class="v">${c.available ? pill('可用', 'ok') : `${pill('不可用', 'muted')} ${esc(c.reason || c.detail || '')}`}</span></div>`).join('');
    statusHtml = `<div class="kv-list">
      <div class="kv-row"><span class="k">在线</span><span class="v">${status.online ? pill('在线', 'ok', true) : pill('离线', 'muted', true)}</span></div>
      <div class="kv-row"><span class="k">主机 / 系统</span><span class="v">${esc(orNA(status.host))} · ${esc(orNA(status.os))}</span></div>
      <div class="kv-row"><span class="k">桥接</span><span class="v">${status.bridge && status.bridge.ok ? `正常${status.bridge.version ? ' · ' + esc(status.bridge.version) : ''}` : `异常${status.bridge && status.bridge.detail ? ' · ' + esc(status.bridge.detail) : ''}`}</span></div>
      <div class="kv-row"><span class="k">DSH</span><span class="v">${status.dsh && status.dsh.running ? '运行中' : '未运行'}${status.dsh && status.dsh.version ? ' · ' + esc(status.dsh.version) : ''}</span></div>
      <div class="kv-row"><span class="k">Codex</span><span class="v">${esc(orNA(status.codex && status.codex.version))} · ${esc(orNA(status.codex && status.codex.auth))}</span></div>
      <div class="kv-row"><span class="k">工作空间</span><span class="v">${esc(orNA(status.workspaces_count))}</span></div>
      ${caps}
    </div>`;
  } else statusHtml = errorBannerHtml(`状态读取失败：${(status && status.__error) || '未知错误'}`);
  let wsHtml = '';
  if (ws && ws.__error) wsHtml = errorBannerHtml(ws.__error);
  else {
    const items = ws.workspaces || [];
    wsHtml = items.length ? `<div class="group list">${items.map((w) => `<button type="button" class="list-row" data-action="browse-source" data-source="dsh-mac" data-path="${esc(w.path || '')}"><div class="list-row-main"><div class="list-title">${esc(w.title || w.path || '工作空间')}</div><div class="list-sub">${esc(w.path || '')}</div></div>${w.exists === false ? pill('不存在', 'muted') : '<svg class="chevron" viewBox="0 0 24 24"><path d="m9 6 6 6-6 6"/></svg>'}</button>`).join('')}</div>` : emptyStateHtml('未读取到工作空间', '', true);
  }
  let modelsHtml = '';
  if (models && models.__error) modelsHtml = `<div class="block-note">模型读取失败：${esc(models.__error)}</div>`;
  else {
    const list = (models && models.models) || [];
    modelsHtml = list.length ? `<div class="group list">${list.map((m) => `<div class="list-row"><div class="list-row-main"><div class="list-title">${esc(m.name || m.id)}</div><div class="list-sub">${esc(m.provider || '')}${m.id && m.id !== m.name ? ` · ${esc(m.id)}` : ''}${models.default === m.id ? ' · 默认' : ''}</div></div></div>`).join('')}</div>` : `<div class="block-note">${esc((models && models.note) || '未获取到 Mac 模型')}</div>`;
  }
  let schedHtml = '';
  if (sched && sched.__error) schedHtml = errorBannerHtml(sched.__error);
  else {
    const items = sched.items || [];
    schedHtml = items.length ? `<div class="group list">${items.map((s) => `<div class="list-row"><div class="list-row-main"><div class="list-title">${esc(s.name || '定时任务')}</div><div class="list-sub">${esc(s.source || '')}${s.schedule ? ' · ' + esc(s.schedule) : ''}${s.last_exit !== undefined && s.last_exit !== null ? ' · 上次退出 ' + esc(s.last_exit) : ''}</div></div>${pill(s.status || NA, /active|ok|loaded|normal/i.test(String(s.status)) ? 'ok' : 'muted')}</div>`).join('')}</div>` : emptyStateHtml('没有定时任务', '', true);
  }
  let taskHtml = '';
  if (tasks && tasks.__error) taskHtml = errorBannerHtml(tasks.__error);
  else {
    const items = tasks.tasks || [];
    taskHtml = items.length ? `<div class="group list">${items.slice(0, 12).map((t) => `<button type="button" class="list-row" data-action="dshmac-task-open" data-id="${esc(t.id)}"><div class="list-row-main"><div class="list-title">${esc(t.title || t.id || '任务')}</div><div class="list-sub">${esc(t.status || '')}${t.cwd ? ' · ' + esc(t.cwd) : ''} · ${esc(timeAgo(t.created_at))}</div>${t.error ? `<div class="list-meta bad-text">${esc(t.error)}</div>` : ''}</div><svg class="chevron" viewBox="0 0 24 24"><path d="m9 6 6 6-6 6"/></svg></button>`).join('')}</div>` : emptyStateHtml('没有 Mac 任务记录', '', true);
  }
  setSheet('DSH Mac', `<div class="section-head"><span class="section-title">状态</span><span class="section-actions"><button type="button" class="link-btn" data-action="browse-source" data-source="dsh-mac" data-pick="0">文件浏览</button><button type="button" class="link-btn" data-action="dshmac-upload">上传文件</button></span></div>${statusHtml}
    <div class="section-head" style="margin-top:16px"><span class="section-title">模型</span></div>${modelsHtml}
    <div class="section-head" style="margin-top:16px"><span class="section-title">工作空间</span></div>${wsHtml}
    <div class="section-head" style="margin-top:16px"><span class="section-title">定时任务</span></div>${schedHtml}
    <div class="section-head" style="margin-top:16px"><span class="section-title">任务记录</span></div>${taskHtml}`);
}
async function openDshMacTaskDetail(id) {
  openSheet('Mac 任务', loadingHtml('读取任务…'), { full: true });
  try {
    const d = await api(`api/dsh-mac/tasks/${encodeURIComponent(id)}?after=0`);
    const task = d.task || {};
    const events = Array.isArray(d.events) ? d.events : [];
    const terminal = DSHMAC_TERMINAL.includes(String(task.status || '').toLowerCase());
    const eventRows = events.map((ev) => `<div class="timeline-item"><i class="tl-dot"></i><div class="tl-body"><div class="tl-label">${esc(ev.type || '事件')} · #${esc(ev.seq ?? '')}</div>${ev.text ? `<div class="tl-text">${esc(ev.text)}</div>` : ''}<div class="tl-time">${esc(clock(ev.ts) || '')}</div></div></div>`).join('');
    setSheet('Mac 任务', `<div class="kv-list">
      <div class="kv-row"><span class="k">标题</span><span class="v">${esc(orNA(task.title))}</span></div>
      <div class="kv-row"><span class="k">状态</span><span class="v">${esc(orNA(task.status))}</span></div>
      <div class="kv-row"><span class="k">工作目录</span><span class="v">${esc(orNA(task.cwd))}</span></div>
      <div class="kv-row"><span class="k">退出码</span><span class="v">${task.exit_code === null || task.exit_code === undefined ? NA : esc(task.exit_code)}</span></div>
      <div class="kv-row"><span class="k">创建</span><span class="v">${esc(clock(task.created_at) || NA)}</span></div>
      <div class="kv-row"><span class="k">完成</span><span class="v">${esc(clock(task.finished_at) || NA)}</span></div>
      ${task.error ? `<div class="kv-row"><span class="k">错误</span><span class="v bad-text">${esc(task.error)}</span></div>` : ''}
    </div>
    ${task.output_excerpt ? `<div class="section-head" style="margin-top:14px"><span class="section-title">输出摘要</span></div><div class="form-section"><pre class="preview-pre">${esc(task.output_excerpt)}</pre></div>` : ''}
    <div class="section-head" style="margin-top:14px"><span class="section-title">事件<span class="section-count">${events.length}</span></span></div>
    <div class="form-section">${eventRows ? `<div class="timeline">${eventRows}</div>` : emptyStateHtml('未获取到事件', '', true)}</div>
    ${!terminal ? `<div class="inline-actions"><button type="button" class="btn small danger" data-action="dshmac-cancel-task" data-id="${esc(id)}">取消任务</button></div>` : ''}`);
  } catch (e) { if (e.code !== 401) setSheet('Mac 任务', errorBannerHtml(e.message)); }
}

/* ---------- Codex ---------- */
async function loadCodexStatus(chat) {
  try {
    chat.codexStatus = await api('api/codex/status');
    chat.codexStatusError = null;
  } catch (e) {
    if (e.code !== 401) { chat.codexStatusError = e.message; if (!chat.codexStatus) chat.codexStatus = null; }
  }
  if (state.view === 'chat' && state.engine === chat.key) { renderComposerMeta(); renderChatHeader(); }
  return chat.codexStatus;
}
async function openCodexInfoSheet() {
  const chat = currentChat();
  openSheet('Codex', loadingHtml('读取 Codex 状态…'), { full: true });
  const [status, sessions] = await Promise.all([
    api('api/codex/status').catch((e) => ({ __error: e.message })),
    api('api/codex/sessions?limit=20').catch((e) => ({ __error: e.message })),
  ]);
  let statusHtml = '';
  if (status && !status.__error) {
    chat.codexStatus = status;
    statusHtml = `<div class="kv-list">
      <div class="kv-row"><span class="k">在线</span><span class="v">${status.online ? pill('在线', 'ok', true) : pill('离线', 'muted', true)}</span></div>
      <div class="kv-row"><span class="k">版本</span><span class="v">${esc(orNA(status.version))}</span></div>
      <div class="kv-row"><span class="k">认证</span><span class="v">${esc(orNA(status.auth))}</span></div>
      <div class="kv-row"><span class="k">延迟</span><span class="v">${typeof status.latency_ms === 'number' ? `${status.latency_ms} ms` : NA}</span></div>
      <div class="kv-row"><span class="k">详情</span><span class="v">${esc(orNA(status.detail))}</span></div>
      <div class="kv-row"><span class="k">来源</span><span class="v">${esc(orNA(status.source))}</span></div>
    </div>`;
  } else statusHtml = errorBannerHtml(`状态读取失败：${(status && status.__error) || '未知错误'}`);
  let sessHtml = '';
  if (sessions && sessions.__error) sessHtml = errorBannerHtml(sessions.__error);
  else {
    const items = sessions.sessions || [];
    sessHtml = items.length ? `<div class="group list">${items.map((s) => `<button type="button" class="list-row" data-action="codex-open-session" data-sid="${esc(s.id)}"><div class="list-row-main"><div class="list-title">${esc(s.title || '未命名会话')}</div><div class="list-sub">${s.live ? '运行中 · ' : ''}${esc(timeAgo(s.updated_at || s.created_at))}</div></div><svg class="chevron" viewBox="0 0 24 24"><path d="m9 6 6 6-6 6"/></svg></button>`).join('')}</div>` : emptyStateHtml('没有 Codex 会话', '', true);
  }
  setSheet('Codex', `<div class="section-head"><span class="section-title">状态</span><span class="section-actions"><a class="link-btn" href="https://chatgpt.com/" target="_blank" rel="noopener noreferrer">在 ChatGPT 打开</a></span></div>${statusHtml}
    <div class="note-line">Codex 是独立入口与独立历史，属于「官方应用」入口；当前通过 Nexus 适配器执行，不与其他对话混用上下文。</div>
    <div class="section-head" style="margin-top:16px"><span class="section-title">会话<span class="section-count">${(sessions && sessions.sessions && sessions.sessions.length) || 0}</span></span></div>${sessHtml}`);
}

/* ==========================================================================
   6. 任务中心 v2
   ========================================================================== */
const AGENT_LABELS = { hermes: 'Hermes', dsh: 'DSH Server', 'dsh-mac': 'DSH Mac', codex: 'Codex', zero: 'Zero', dshmac: 'DSH Mac' };
const DEVICE_LABELS = { server: '云服务器', mac: 'Mac', 'codex-host': 'Codex 主机', zero: 'Zero', mitv: 'MiTV', c152: 'C152', p4x: 'P4X' };
const DEVICE_IDS = ['server', 'mac', 'zero', 'mitv', 'c152', 'p4x'];
const DEVICE_NAMES = { server: '云服务器', mac: 'Mac', zero: 'Zero', mitv: 'MiTV', c152: 'C152', p4x: 'P4X' };
function agentLabel(a) { return AGENT_LABELS[a] || a || NA; }
function deviceLabel(d) { return DEVICE_LABELS[d] || d || NA; }
function severityClass(s) {
  const v = String(s || '').toLowerCase();
  if (v === 'critical' || v === 'blocker' || v === 'high' || v === 'err') return 'err';
  if (v === 'warning' || v === 'warn' || v === 'medium') return 'warn';
  if (v === 'info' || v === 'low') return 'info';
  return '';
}
function taskStatusClass(status) {
  const v = String(status || '').toLowerCase();
  if (['running', 'in_progress', 'started', 'active', 'queued', 'pending'].includes(v)) return 'info';
  if (['completed', 'success', 'done', 'finished', 'ok', 'succeeded'].includes(v)) return 'ok';
  if (['failed', 'error', 'timeout'].includes(v)) return 'err';
  if (['cancelled', 'canceled', 'stopped'].includes(v)) return 'muted';
  if (['scheduled', 'enabled'].includes(v)) return 'purple';
  return '';
}
function taskStatusText(status) {
  const v = String(status || '').toLowerCase();
  const map = { running: '运行中', in_progress: '进行中', queued: '排队中', pending: '等待中', completed: '已完成', success: '成功', done: '已完成', failed: '失败', error: '出错', timeout: '超时', cancelled: '已取消', canceled: '已取消', scheduled: '已调度', enabled: '已启用' };
  return map[v] || status || NA;
}

async function loadTasksV2(soft = false) {
  if (!soft) { state.tasks.loading = true; if (state.view === 'tasks') renderTasks(); }
  try {
    const data = await api('api/tasks/v2');
    state.tasks.data = {
      tasks: Array.isArray(data.tasks) ? data.tasks : [],
      scheduled: Array.isArray(data.scheduled) ? data.scheduled : [],
      history: Array.isArray(data.history) ? data.history : [],
      errors: data.errors && typeof data.errors === 'object' ? data.errors : {},
      fetched_at: data.fetched_at || null,
    };
    state.tasks.error = null;
    state.tasks.fetchedAt = Date.now();
  } catch (e) {
    if (e.code !== 401) {
      state.tasks.error = e.message || '加载失败';
      if (!state.tasks.data) state.tasks.data = null;
    }
  } finally {
    state.tasks.loading = false;
    if (state.view === 'tasks') renderTasks();
  }
}

function renderTasks() {
  const el = $('#view-tasks');
  if (!el) return;
  const d = state.tasks.data;
  const head = `<div class="page-head"><h1 class="page-title">任务</h1><div class="page-subtitle">运行中 / 定时 / 历史；只展示真实阶段与事件，不伪造进度百分比。</div></div>`;
  if (!d && state.tasks.loading) { el.innerHTML = `<div class="page-inner">${head}${loadingHtml('读取任务…')}</div>`; return; }
  if (!d && state.tasks.error) {
    el.innerHTML = `<div class="page-inner">${head}${errorBannerHtml(`任务加载失败：${state.tasks.error}`)}<div class="inline-actions"><button type="button" class="btn small" data-action="tasks-retry">重试</button></div></div>`;
    return;
  }
  if (!d) { el.innerHTML = `<div class="page-inner">${head}${loadingHtml('读取任务…')}</div>`; return; }
  const active = d.tasks || [];
  const scheduled = d.scheduled || [];
  const history = d.history || [];
  const tab = state.tasks.tab || 'running';
  const errEntries = Object.entries(d.errors || {}).filter(([, v]) => v);
  const errHtml = errEntries.length ? `<div class="warn-banner" style="margin-bottom:10px">部分上游不可达：${esc(errEntries.map(([k, v]) => `${agentLabel(k)}：${v}`).join('；'))}</div>` : '';
  const tabs = `<div class="segmented" role="tablist" aria-label="任务分类">
    <button type="button" role="tab" aria-selected="${tab === 'running'}" class="${tab === 'running' ? 'active' : ''}" data-action="tasks-tab" data-tab="running">运行中 ${active.length}</button>
    <button type="button" role="tab" aria-selected="${tab === 'scheduled'}" class="${tab === 'scheduled' ? 'active' : ''}" data-action="tasks-tab" data-tab="scheduled">定时 ${scheduled.length}</button>
    <button type="button" role="tab" aria-selected="${tab === 'history'}" class="${tab === 'history' ? 'active' : ''}" data-action="tasks-tab" data-tab="history">历史 ${history.length}</button>
  </div>`;
  let body = '';
  if (tab === 'running') {
    body = active.length ? `<div class="group">${active.map(taskCardHtml).join('')}</div>` : emptyStateHtml('没有运行中的任务', '任务执行与定时调度在服务端继续，退出页面不受影响。');
  } else if (tab === 'scheduled') {
    body = scheduled.length ? `<div class="group">${scheduled.map(taskScheduledHtml).join('')}</div>` : emptyStateHtml('没有定时任务', '');
  } else {
    body = history.length ? `<div class="group">${history.map(taskHistoryHtml).join('')}</div>` : emptyStateHtml('没有历史任务', '');
  }
  el.innerHTML = `<div class="page-inner">${head}
    <div class="section-head"><span class="section-title">采样 ${esc(clock(d.fetched_at) || NA)}</span><span class="section-actions"><button type="button" class="link-btn" data-action="tasks-refresh">刷新</button></span></div>
    ${errHtml}${tabs}${body}
    <div class="note-line">数据来源：/api/tasks/v2（Hermes、DSH Server、DSH Mac、Codex、Zero 的真实状态聚合）。</div>
    <div class="spacer-bottom"></div>
  </div>`;
}
function taskCardHtml(t) {
  const agent = t.agent || 'unknown';
  const canStop = !!t.can_stop;
  const stage = t.stage || t.status || NA;
  return `<div class="task-card">
    <div class="task-head">
      ${pill(agentLabel(agent), agent === 'zero' ? 'teal' : 'info')}
      ${t.device ? `<span class="tag">设备 ${esc(deviceLabel(t.device))}</span>` : ''}
      ${pill(stage, taskStatusClass(t.status), true)}
      <span class="task-time" style="margin-left:auto">${esc(timeAgo(t.updated_at || t.started_at))}</span>
    </div>
    <div class="task-title">${esc(t.title || '未命名任务')}</div>
    ${t.goal ? `<div class="task-detail">${esc(t.goal)}</div>` : ''}
    <div class="list-meta">${t.elapsed_sec !== null && t.elapsed_sec !== undefined ? `耗时 ${esc(fmtDuration(t.elapsed_sec))}` : ''}${t.started_at ? ` · 开始 ${esc(clock(t.started_at))}` : ''}${t.kind ? ` · ${esc(t.kind)}` : ''}${t.source ? ` · ${esc(t.source)}` : ''}</div>
    <div class="task-foot">
      <span class="task-time">ID ${esc(String(t.id || '').slice(0, 18))}</span>
      <div class="task-actions">
        <button type="button" class="btn small" data-action="task-detail" data-agent="${esc(agent)}" data-id="${esc(t.id)}">详情</button>
        ${canStop ? `<button type="button" class="btn small danger" data-action="task-stop" data-agent="${esc(agent)}" data-id="${esc(t.id)}" data-title="${esc(t.title || '任务')}" data-kind="${esc(t.kind || '')}">停止</button>` : ''}
      </div>
    </div>
  </div>`;
}
function taskScheduledHtml(t) {
  const agent = t.agent || 'unknown';
  return `<div class="task-card">
    <div class="task-head">
      ${pill(agentLabel(agent), 'info')}
      ${t.device ? `<span class="tag">设备 ${esc(deviceLabel(t.device))}</span>` : ''}
      ${pill(t.running ? '执行中' : (t.enabled === false ? '已暂停' : taskStatusText(t.status)), t.running ? 'warn' : (t.enabled === false ? 'muted' : 'ok'), true)}
      <span class="task-time" style="margin-left:auto">${esc(timeAgo(t.updated_at))}</span>
    </div>
    <div class="task-title">${esc(t.title || '未命名定时任务')}</div>
    <div class="task-detail">${esc(t.schedule || NA)}</div>
    <div class="list-meta">下次 ${esc(clock(t.next_run_at) || NA)} · 上次 ${esc(clock(t.last_run_at) || NA)}${t.goal ? ` · ${esc(t.goal)}` : ''}</div>
    <div class="task-foot">
      <span class="task-time">ID ${esc(String(t.id || '').slice(0, 18))}</span>
      <div class="task-actions"><button type="button" class="btn small" data-action="task-detail" data-agent="${esc(agent)}" data-id="${esc(t.id)}">详情</button></div>
    </div>
  </div>`;
}
function taskHistoryHtml(t) {
  const agent = t.agent || 'unknown';
  const canOpenChat = ['hermes', 'dsh', 'codex'].includes(agent) && t.kind !== 'job';
  return `<div class="task-card">
    <div class="task-head">
      ${pill(agentLabel(agent), 'muted')}
      ${t.device ? `<span class="tag">设备 ${esc(deviceLabel(t.device))}</span>` : ''}
      ${pill(taskStatusText(t.status), taskStatusClass(t.status), false)}
      <span class="task-time" style="margin-left:auto">${esc(timeAgo(t.updated_at || t.finished_at || t.started_at))}</span>
    </div>
    <div class="task-title">${esc(t.title || '未命名任务')}</div>
    ${t.goal ? `<div class="task-detail">${esc(t.goal)}</div>` : ''}
    <div class="list-meta">${t.elapsed_sec !== null && t.elapsed_sec !== undefined ? `耗时 ${esc(fmtDuration(t.elapsed_sec))}` : ''}${t.finished_at ? ` · 完成 ${esc(clock(t.finished_at))}` : ''}</div>
    <div class="task-foot">
      <span class="task-time">ID ${esc(String(t.id || '').slice(0, 18))}</span>
      <div class="task-actions">
        <button type="button" class="btn small" data-action="task-detail" data-agent="${esc(agent)}" data-id="${esc(t.id)}">详情</button>
        ${canOpenChat ? `<button type="button" class="btn small" data-action="open-session-direct" data-agent="${esc(agent)}" data-id="${esc(t.id)}">打开会话</button>` : ''}
      </div>
    </div>
  </div>`;
}

async function stopTaskFor(agent, id, title) {
  if (!agent || !id) { toast('缺少任务标识'); return; }
  const ok = await modalConfirm({ title: '停止任务', message: `确认停止「${title || id}」？\n这会影响服务端正在运行的任务。`, confirmLabel: '停止', danger: true });
  if (!ok) return;
  try {
    if (agent === 'hermes' || agent === 'dsh') {
      await api(`api/agents/${encodeURIComponent(agent)}/sessions/${encodeURIComponent(id)}/stop`, { method: 'POST', body: {} });
    } else if (agent === 'codex') {
      await api(`api/codex/sessions/${encodeURIComponent(id)}/stop`, { method: 'POST', body: {} });
    } else if (agent === 'dsh-mac') {
      await api(`api/dsh-mac/tasks/${encodeURIComponent(id)}/cancel`, { method: 'POST', body: {} });
    } else {
      throw new Error('该来源暂未提供停止接口');
    }
    toast('已发送停止请求');
    await loadTasksV2(true);
    if (state.schema.taskDetail && state.schema.taskDetail.id === id) loadTaskDetail(agent, id, true);
  } catch (e) { if (e.code !== 401) toast(e.message); }
}

async function openTaskDetail(agent, id) {
  if (!agent || !id) { toast('缺少任务标识'); return; }
  state.schema.taskDetail = { agent, id, data: null, error: null };
  openSubpage('任务详情', loadingHtml('读取任务详情…'));
  await loadTaskDetail(agent, id, false);
}
async function loadTaskDetail(agent, id, refresh) {
  if (!state.schema.taskDetail || state.schema.taskDetail.agent !== agent || state.schema.taskDetail.id !== id) {
    state.schema.taskDetail = { agent, id, data: null, error: null };
  }
  if (!refresh) setSubpageContent('任务详情', loadingHtml('读取任务详情…'));
  try {
    const data = await api(`api/tasks/v2/${encodeURIComponent(agent)}/${encodeURIComponent(id)}`);
    state.schema.taskDetail = { agent, id, data, error: null };
    renderTaskDetail(data, agent, id);
  } catch (e) {
    if (e.code !== 401) {
      state.schema.taskDetail = { agent, id, data: null, error: e.message || '加载失败' };
      setSubpageContent('任务详情', `<div class="page-inner">${errorBannerHtml(`任务详情加载失败：${e.message}`)}<div class="inline-actions"><button type="button" class="btn small" data-action="task-detail-retry" data-agent="${esc(agent)}" data-id="${esc(id)}">重试</button></div></div>`);
    }
  }
}
function consumptionText(c) {
  if (!c || typeof c !== 'object') return NA;
  const parts = [];
  if (c.tokens !== null && c.tokens !== undefined) parts.push(`tokens ${fmtTokens(c.tokens)}`);
  if (c.cost_usd !== null && c.cost_usd !== undefined) parts.push(`费用 $${Number(c.cost_usd).toFixed(4)}`);
  if (c.source) parts.push(`来源 ${c.source}`);
  return parts.length ? parts.join(' · ') : NA;
}
function listText(items) {
  if (!Array.isArray(items) || !items.length) return NA;
  return items.map((x) => String(x)).join('；');
}
function deliverableRowHtml(item, kind, idx) {
  const name = item.name || `${kind === 'results' ? '成果' : '交付物'} ${idx + 1}`;
  const text = item.text || '';
  const url = safeUrl(item.url);
  return `<div class="list-row">
    <div class="list-row-main">
      <div class="list-title">${esc(name)}</div>
      ${text ? `<div class="list-sub" style="white-space:pre-wrap;max-height:5.4em;overflow:hidden">${esc(String(text).slice(0, 240))}</div>` : ''}
      ${url ? `<div class="list-meta"><a href="${esc(url)}" target="_blank" rel="noopener noreferrer">${esc(url)}</a></div>` : ''}
    </div>
    <div class="list-row-side" style="max-width:none">
      ${text ? `<button type="button" class="btn small" data-action="preview-task-item" data-kind="${kind}" data-idx="${idx}">预览</button>` : ''}
      ${text ? `<button type="button" class="btn small" data-action="copy-task-item" data-kind="${kind}" data-idx="${idx}">复制</button>` : ''}
    </div>
  </div>`;
}
function renderTaskDetail(data, agentFallback, idFallback) {
  const task = (data && data.task) || {};
  const events = Array.isArray(data && data.events) ? data.events : [];
  const timeline = Array.isArray(data && data.timeline) ? data.timeline : [];
  const agent = task.agent || agentFallback || NA;
  const id = task.id || idFallback || '';
  const consumption = consumptionText(task.consumption);
  const completed = Array.isArray(task.completed) ? task.completed : [];
  const blockers = Array.isArray(task.blockers) ? task.blockers : [];
  const actions = Array.isArray(task.actions) ? task.actions : [];
  const results = Array.isArray(task.results) ? task.results : [];
  const deliverables = Array.isArray(task.deliverables) ? task.deliverables : [];
  const q = (label, value, left = false) => `<div class="kv-row"><span class="k">${esc(label)}</span><span class="v${left ? ' left' : ''}">${esc(value)}</span></div>`;
  const actionsHtml = actions.length ? actions.map((a) => `<div class="kv-row stack"><span class="k">${esc(clock(a.ts) || '')}${a.status ? ` · ${esc(a.status)}` : ''}</span><span class="v">${esc(a.name || '动作')}${a.detail ? ` · ${esc(a.detail)}` : ''}</span></div>`).join('') : `<div class="block-note">${NA}</div>`;
  const eventRows = events.map((ev) => {
    let detail = '';
    if (ev.data !== undefined && ev.data !== null) {
      const raw = typeof ev.data === 'string' ? ev.data : JSON.stringify(ev.data);
      detail = String(raw).slice(0, 600);
    }
    return `<div class="timeline-item"><i class="tl-dot ${taskStatusClass(ev.type === 'task.failed' ? 'failed' : 'running')}"></i><div class="tl-body"><div class="tl-label">${esc(ev.type || '事件')}${ev.seq !== undefined ? ` · #${esc(ev.seq)}` : ''}</div>${detail ? `<div class="tl-text">${esc(detail)}</div>` : ''}<div class="tl-time">${esc(clock(ev.ts) || '')}</div></div></div>`;
  }).join('');
  const timelineRows = timeline.map((t) => `<div class="timeline-item"><i class="tl-dot"></i><div class="tl-body"><div class="tl-label">${esc(t.label || t.type || '')}</div>${t.text ? `<div class="tl-text">${esc(t.text)}</div>` : ''}<div class="tl-time">${esc(clock(t.ts) || '')}</div></div></div>`).join('');
  const canOpenSession = ['hermes', 'dsh', 'codex'].includes(agent) && task.kind !== 'job';
  const html = `<div class="page-inner">
    <div class="page-head">
      <h1 class="page-title" style="font-size:22px">${esc(task.title || '任务详情')}</h1>
      <div class="section-actions" style="margin-top:8px">
        ${pill(agentLabel(agent), 'info')}
        ${pill(task.stage || task.status || NA, taskStatusClass(task.status), true)}
        ${task.device ? `<span class="tag">设备 ${esc(deviceLabel(task.device))}</span>` : ''}
        ${task.kind ? `<span class="tag">${esc(task.kind)}</span>` : ''}
      </div>
      <div class="inline-actions">
        ${task.can_stop ? `<button type="button" class="btn small danger" data-action="task-stop" data-agent="${esc(agent)}" data-id="${esc(id)}" data-title="${esc(task.title || '任务')}">停止任务</button>` : ''}
        ${canOpenSession ? `<button type="button" class="btn small" data-action="open-session-direct" data-agent="${esc(agent)}" data-id="${esc(id)}">在对话中打开</button>` : ''}
        <button type="button" class="btn small" data-action="task-detail-retry" data-agent="${esc(agent)}" data-id="${esc(id)}">刷新</button>
      </div>
    </div>
    <div class="kv-list">
      ${q('目标', orNA(task.goal), true)}
      ${q('智能体', agentLabel(agent))}
      ${q('执行设备', task.device ? deviceLabel(task.device) : NA)}
      ${q('阶段', orNA(task.stage))}
      ${q('状态', orNA(task.status))}
      ${q('耗时', task.elapsed_sec !== null && task.elapsed_sec !== undefined ? fmtDuration(task.elapsed_sec) : NA)}
      ${q('开始 / 更新', `${clock(task.started_at) || NA} / ${clock(task.updated_at) || NA}`)}
      ${q('完成时间', clock(task.finished_at) || NA)}
      ${q('消耗', consumption)}
      ${q('下一步', orNA(task.next_plan), true)}
      ${q('来源', orNA(task.source))}
    </div>
    <div class="detail-section"><div class="detail-title">已完成</div><div class="kv-list">${completed.length ? completed.map((x) => `<div class="kv-row"><span class="v left">✓ ${esc(x)}</span></div>`).join('') : `<div class="block-note">${NA}</div>`}</div></div>
    <div class="detail-section"><div class="detail-title">阻塞</div><div class="kv-list">${blockers.length ? blockers.map((x) => `<div class="kv-row"><span class="v left warn-text">${esc(x)}</span></div>`).join('') : `<div class="block-note">${NA}</div>`}</div></div>
    <div class="detail-section"><div class="detail-title">动作</div><div class="kv-list">${actionsHtml}</div></div>
    <div class="detail-section"><div class="detail-title">成果</div><div class="kv-list list">${results.length ? results.map((x, i) => deliverableRowHtml(x, 'results', i)).join('') : `<div class="block-note">${NA}</div>`}</div></div>
    <div class="detail-section"><div class="detail-title">交付物</div><div class="kv-list list">${deliverables.length ? deliverables.map((x, i) => deliverableRowHtml(x, 'deliverables', i)).join('') : `<div class="block-note">${NA}</div>`}</div></div>
    <div class="detail-section"><div class="detail-title">事件<span class="section-count">${events.length}</span></div><div class="kv-list" style="padding:12px 14px">${eventRows ? `<div class="timeline">${eventRows}</div>` : `<div class="block-note" style="padding:0">${NA}</div>`}</div></div>
    ${timeline.length ? `<div class="detail-section"><div class="detail-title">时间线</div><div class="kv-list" style="padding:12px 14px"><div class="timeline">${timelineRows}</div></div></div>` : ''}
    <div class="note-line">数据来源：/api/tasks/v2/${esc(agent)}/${esc(id)}${data && data.fetched_at ? ` · 采样 ${esc(clock(data.fetched_at))}` : ''}</div>
    <div class="spacer-bottom"></div>
  </div>`;
  setSubpageContent('任务详情', html);
}

/* ==========================================================================
   7. 工程中心 v2
   ========================================================================== */
async function loadProjectsV2(soft = false) {
  if (!soft) { state.projects.loading = true; if (state.view === 'projects') renderProjectsView(); }
  try {
    const data = await api('api/projects/v2');
    state.projects.data = data && Array.isArray(data.projects) ? data : { projects: [], fetched_at: null };
    state.projects.error = null;
  } catch (e) {
    if (e.code !== 401) {
      state.projects.error = e.message || '加载失败';
      if (!state.projects.data) state.projects.data = null;
    }
  } finally {
    state.projects.loading = false;
    if (state.view === 'projects') renderProjectsView();
  }
}
function renderProjectsView() {
  const el = $('#view-projects');
  if (!el) return;
  const d = state.projects.data;
  const head = `<div class="page-head"><h1 class="page-title">工程</h1><div class="page-subtitle">以目标 / 能力 / 资产 / 阶段 / 成果 / 问题 / 下一步为主；Git、文档、会话作为二级追溯。</div></div>`;
  if (!d && state.projects.loading) { el.innerHTML = `<div class="page-inner">${head}${loadingHtml('读取工程档案…')}</div>`; return; }
  if (!d && state.projects.error) {
    el.innerHTML = `<div class="page-inner">${head}${errorBannerHtml(`工程档案加载失败：${state.projects.error}`)}<div class="inline-actions"><button type="button" class="btn small" data-action="projects-retry">重试</button></div></div>`;
    return;
  }
  if (!d) { el.innerHTML = `<div class="page-inner">${head}${loadingHtml('读取工程档案…')}</div>`; return; }
  el.innerHTML = `<div class="page-inner">${head}
    <div class="section-head"><span class="section-title">项目<span class="section-count">${d.projects.length}</span></span><span class="section-actions"><button type="button" class="link-btn" data-action="projects-refresh">刷新</button></span></div>
    <input id="projectSearch" class="input search-input" type="search" placeholder="搜索项目名称、别名、目标、状态…" value="${esc(state.projects.query || '')}" autocomplete="off" aria-label="搜索工程">
    <div id="projectsList"></div>
    <div class="note-line">来源：/api/projects/v2${d.fetched_at ? ` · 采样 ${esc(clock(d.fetched_at))}` : ''}。证据路径均来自真实工程档案。</div>
    <div class="spacer-bottom"></div>
  </div>`;
  renderProjectList();
}
function renderProjectList() {
  const box = $('#projectsList');
  if (!box) return;
  const d = state.projects.data;
  if (!d) { box.innerHTML = ''; return; }
  const q = String(state.projects.query || '').trim().toLowerCase();
  const projects = (d.projects || []).filter((p) => {
    if (!q) return true;
    const hay = [p.name, p.title, p.id, p.status, p.stage, p.goal, ...(p.aliases || [])].filter(Boolean).join(' ').toLowerCase();
    return hay.includes(q);
  });
  if (!projects.length) { box.innerHTML = emptyStateHtml(q ? '没有匹配的工程' : '暂无工程档案', ''); return; }
  box.innerHTML = `<div class="group list">${projects.map((p) => {
    const caps = Array.isArray(p.capabilities) ? p.capabilities.length : 0;
    const assets = Array.isArray(p.assets) ? p.assets.length : 0;
    const outcomes = Array.isArray(p.outcomes) ? p.outcomes.length : 0;
    const issues = Array.isArray(p.issues) ? p.issues.length : 0;
    const nexts = Array.isArray(p.next_actions) ? p.next_actions.length : 0;
    const stageText = p.stage || p.status || NA;
    const statusCls = /完成|done|live|运行|active/i.test(String(p.status || '')) ? 'ok' : (/暂停|阻塞|blocked|paused/i.test(String(p.status || '')) ? 'warn' : (/归档|archived/i.test(String(p.status || '')) ? 'muted' : 'info'));
    return `<button type="button" class="project-card project-card-btn" data-action="project-detail" data-id="${esc(p.id)}">
      <div class="task-head">
        <span class="project-name">${esc(p.name || p.title || p.id || '未命名项目')}</span>
        ${pill(p.status || NA, statusCls)}
        ${p.priority ? `<span class="tag">优先级 ${esc(p.priority)}</span>` : ''}
        <span class="task-time" style="margin-left:auto">${esc(p.updated ? timeAgo(p.updated) : timeAgo(d.fetched_at))}</span>
      </div>
      <div class="project-goal">${esc(p.goal || '目标未获取到')}</div>
      <div class="project-dims">
        <span class="tag">目标</span>
        <span class="tag">能力 ${caps}</span>
        <span class="tag">资产 ${assets}</span>
        <span class="tag accent">阶段 ${esc(stageText)}</span>
        <span class="tag">成果 ${outcomes}</span>
        <span class="tag ${issues ? 'warn' : ''}">问题 ${issues}</span>
        <span class="tag">下一步 ${nexts}</span>
      </div>
      <div class="list-meta">${esc(p.id || '')}${(p.aliases || []).length ? ` · 别名 ${esc((p.aliases || []).join('、'))}` : ''}</div>
    </button>`;
  }).join('')}</div>`;
}
async function openProjectDetail(pid) {
  if (!pid) return;
  state.schema.projectId = pid;
  state.projects.detail = null;
  openSubpage('工程详情', loadingHtml('读取工程档案…'));
  try {
    const d = await api(`api/projects/v2/${encodeURIComponent(pid)}`);
    state.projects.detail = d;
    renderProjectDetail(d);
  } catch (e) {
    if (e.code !== 401) setSubpageContent('工程详情', `<div class="page-inner">${errorBannerHtml(`工程详情加载失败：${e.message}`)}<div class="inline-actions"><button type="button" class="btn small" data-action="project-detail-retry" data-id="${esc(pid)}">重试</button></div></div>`);
  }
}
function dimItemHtml(list, renderer) {
  if (!Array.isArray(list) || !list.length) return `<div class="block-note">${NA}</div>`;
  return list.map(renderer).join('');
}
function evidencePathHtml(ev) {
  if (!ev) return '';
  const arr = Array.isArray(ev) ? ev : [ev];
  const text = arr.map((x) => typeof x === 'string' ? x : (x.path || x.location || x.url || '')).filter(Boolean).join('；');
  if (!text) return '';
  return `<div class="evidence-line">证据：<code class="path">${esc(text)}</code></div>`;
}
function renderProjectDetail(d) {
  const p = (d && d.project) || {};
  const rel = p.secondary || {};
  const caps = dimItemHtml(p.capabilities, (c) => `<div class="dim-item"><div class="dim-item-title">${esc(c.name || '能力')}</div>${c.detail ? `<div class="dim-item-sub">${esc(c.detail)}</div>` : ''}${evidencePathHtml(c.evidence)}</div>`);
  const assets = dimItemHtml(p.assets, (a) => `<div class="dim-item"><div class="dim-item-title">${esc(a.name || '资产')}${a.kind ? ` <span class="tag">${esc(a.kind)}</span>` : ''}</div>${a.location ? `<div class="dim-item-sub"><code class="path">${esc(a.location)}</code></div>` : ''}${evidencePathHtml(a.evidence)}</div>`);
  const outcomes = dimItemHtml(p.outcomes, (o) => `<div class="dim-item"><div class="dim-item-title">${esc(o.name || '成果')}</div>${evidencePathHtml(o.evidence)}</div>`);
  const issues = dimItemHtml(p.issues, (x) => `<div class="dim-item"><div class="dim-item-title">${esc(x.title || '问题')}</div>${x.detail ? `<div class="dim-item-sub">${esc(x.detail)}</div>` : ''}${evidencePathHtml(x.evidence)}</div>`);
  const nexts = dimItemHtml(p.next_actions, (x) => `<div class="dim-item"><div class="dim-item-title">${esc(x.action || '下一步')}</div>${evidencePathHtml(x.evidence)}</div>`);
  const evidenceRows = Array.isArray(p.evidence) && p.evidence.length ? p.evidence.map((e) => `<div class="list-row"><div class="list-row-main"><div class="list-title">${esc(e.label || '证据')}</div>${e.path ? `<div class="list-sub"><code class="path">${esc(e.path)}</code></div>` : ''}${e.url ? `<div class="list-meta"><a href="${esc(safeUrl(e.url))}" target="_blank" rel="noopener noreferrer">${esc(e.url)}</a></div>` : ''}</div>${e.path ? `<button type="button" class="btn small" data-action="copy-path" data-path="${esc(e.path)}">复制路径</button>` : ''}</div>`).join('') : emptyStateHtml('未获取到证据列表', '', true);
  const gitRows = (Array.isArray(rel.git) ? rel.git : []).length ? rel.git.map((g) => `<div class="list-row"><div class="list-row-main"><div class="list-title mono" style="font-size:12px">${esc(g.hash || '')}</div><div class="list-sub">${esc(g.subject || '')}</div><div class="list-meta">${esc(clock(g.at) || '')}</div></div></div>`).join('') : emptyStateHtml('未获取到 Git 记录', '', true);
  const docRows = (Array.isArray(rel.docs) ? rel.docs : []).length ? rel.docs.map((x) => `<div class="list-row"><div class="list-row-main"><div class="list-title">${esc(x.title || '文档')}</div><div class="list-sub"><code class="path">${esc(x.path || '')}</code></div></div></div>`).join('') : emptyStateHtml('未获取到文档', '', true);
  const relSessions = Array.isArray(d.related_sessions) ? d.related_sessions : [];
  const relTasks = Array.isArray(d.related_tasks) ? d.related_tasks : [];
  const sessionRows = relSessions.length ? relSessions.map((s) => `<button type="button" class="list-row" data-action="open-session-direct" data-agent="${esc(s.agent || 'hermes')}" data-id="${esc(s.id)}"><div class="list-row-main"><div class="list-title">${esc(s.title || '未命名会话')}</div><div class="list-sub">${esc(agentLabel(s.agent))}${s.live ? ' · 运行中' : ''} · ${esc(timeAgo(s.updated_at))}</div></div><svg class="chevron" viewBox="0 0 24 24"><path d="m9 6 6 6-6 6"/></svg></button>`).join('') : emptyStateHtml('未匹配到相关会话', '', true);
  const taskRows = relTasks.length ? relTasks.map((t) => `<button type="button" class="list-row" data-action="task-detail" data-agent="${esc(t.agent || 'hermes')}" data-id="${esc(t.id)}"><div class="list-row-main"><div class="list-title">${esc(t.title || '任务')}</div><div class="list-sub">${esc(agentLabel(t.agent))} · ${esc(t.stage || t.status || NA)}</div></div><svg class="chevron" viewBox="0 0 24 24"><path d="m9 6 6 6-6 6"/></svg></button>`).join('') : emptyStateHtml('未匹配到相关任务', '', true);
  const md = d.project_md ? `<details class="form-section"><summary style="cursor:pointer;font-size:14px;font-weight:600">PROJECT.md</summary><div class="md" style="margin-top:10px">${mdToHtml(d.project_md)}</div></details>` : '';
  const html = `<div class="page-inner">
    <div class="page-head">
      <h1 class="page-title" style="font-size:22px">${esc(p.name || p.title || p.id || '工程详情')}</h1>
      <div class="section-actions" style="margin-top:8px">
        ${pill(p.status || NA, /完成|done|active|运行/i.test(String(p.status || '')) ? 'ok' : (/阻塞|blocked|暂停/i.test(String(p.status || '')) ? 'warn' : 'info'))}
        ${p.stage ? `<span class="tag accent">阶段 ${esc(p.stage)}</span>` : ''}
        ${p.priority ? `<span class="tag">优先级 ${esc(p.priority)}</span>` : ''}
        <span class="tag">${esc(p.id || '')}</span>
      </div>
      <div class="list-meta">${p.updated ? `更新 ${esc(timeAgo(p.updated))}` : ''}${(p.aliases || []).length ? ` · 别名 ${esc((p.aliases || []).join('、'))}` : ''}${p.source ? ` · 来源 ${esc(p.source)}` : ''}</div>
    </div>
    <div class="dim-grid">
      <div class="dim wide"><div class="dim-label">目标</div><div class="dim-value">${esc(orNA(p.goal))}</div></div>
      <div class="dim"><div class="dim-label">阶段</div><div class="dim-value">${esc(orNA(p.stage))} · ${esc(orNA(p.status))}</div></div>
      <div class="dim"><div class="dim-label">更新</div><div class="dim-value">${esc(p.updated ? timeAgo(p.updated) : NA)}</div></div>
    </div>
    <div class="detail-section"><div class="detail-title">能力</div><div class="kv-list">${caps}</div></div>
    <div class="detail-section"><div class="detail-title">资产</div><div class="kv-list">${assets}</div></div>
    <div class="detail-section"><div class="detail-title">成果</div><div class="kv-list">${outcomes}</div></div>
    <div class="detail-section"><div class="detail-title">问题</div><div class="kv-list">${issues}</div></div>
    <div class="detail-section"><div class="detail-title">下一步</div><div class="kv-list">${nexts}</div></div>
    <div class="detail-section"><div class="detail-title">证据</div><div class="kv-list list">${evidenceRows}</div></div>
    <div class="detail-section"><div class="detail-title">二级追溯：Git</div><div class="kv-list list">${gitRows}</div></div>
    <div class="detail-section"><div class="detail-title">二级追溯：文档</div><div class="kv-list list">${docRows}</div></div>
    <div class="detail-section"><div class="detail-title">二级追溯：相关会话<span class="section-count">${relSessions.length}</span></div><div class="kv-list list">${sessionRows}</div></div>
    <div class="detail-section"><div class="detail-title">二级追溯：相关任务<span class="section-count">${relTasks.length}</span></div><div class="kv-list list">${taskRows}</div></div>
    ${md ? `<div class="detail-section">${md}</div>` : ''}
    <div class="note-line">只读来源：/api/projects/v2/${esc(p.id || '')}${d.fetched_at ? ` · 采样 ${esc(clock(d.fetched_at))}` : ''}</div>
    <div class="spacer-bottom"></div>
  </div>`;
  setSubpageContent('工程详情', html);
}

/* ---------- 文本预览 / 附件预览 ---------- */
function openTextPreview(title, text, kind = 'markdown') {
  state.previewText = String(text ?? '');
  const body = kind === 'json'
    ? `<div class="preview-pane"><pre class="preview-pre">${esc(state.previewText)}</pre></div>`
    : `<div class="preview-pane md">${mdToHtml(state.previewText)}</div>`;
  openSheet(title || '预览', `<div class="preview-meta">安全渲染（HTML 已转义，链接仅允许 http/https）</div>${body}<div class="inline-actions"><button type="button" class="btn small" data-action="copy-text-inline">复制文本</button></div>`);
}
async function openAttachmentPreview(agent, sid, aid, name, chatKey) {
  if (agent === 'dshmac') {
    const path = name || aid;
    openSheet(name || '附件', `<div class="kv-list"><div class="kv-row"><span class="k">路径</span><span class="v"><code class="path">${esc(path)}</code></span></div></div><div class="inline-actions"><a class="btn small" href="api/dsh-mac/files/download?path=${encodeURIComponent(path)}" download>下载文件</a></div>`);
    return;
  }
  if (!agent || !sid || !aid) { toast('缺少附件标识'); return; }
  openSheet(name || '附件预览', loadingHtml('正在加载附件…'));
  try {
    const p = await api(`api/agents/${encodeURIComponent(agent)}/sessions/${encodeURIComponent(sid)}/attachments/${encodeURIComponent(aid)}/preview`);
    state.previewText = p.text || '';
    $('#sheetTitle').textContent = p.name || name || '附件预览';
    let body = '';
    if (p.kind === 'image') {
      const u = safeUrl(p.url, true);
      body = u ? `<div class="preview-pane"><img class="preview-image" src="${esc(u)}" alt="${esc(p.name || '')}"></div>` : emptyStateHtml('图片地址不可用', '');
    } else if (p.kind === 'markdown') body = `<div class="preview-pane md">${mdToHtml(p.text || '')}</div>`;
    else if (p.kind === 'json') {
      let pretty = p.text || '';
      try { pretty = JSON.stringify(JSON.parse(pretty), null, 2); } catch { /* 保留原文 */ }
      body = `<div class="preview-pane"><pre class="preview-pre">${esc(pretty)}</pre></div>`;
    } else if (p.kind === 'text') body = `<div class="preview-pane"><pre class="preview-pre">${esc(p.text || '')}</pre></div>`;
    else body = emptyStateHtml(p.note || '此类型不支持在线预览，请下载查看', '');
    const meta = `<div class="preview-meta">${esc(p.media_type || '')} · ${esc(fmtSize(p.size))}${p.truncated ? ' · 内容超过 256KB，仅显示前 256KB' : ''}</div>`;
    const dl = safeUrl(p.download_url);
    setSheet(p.name || name || '附件预览', `${meta}${body}
      <div class="inline-actions">
        ${dl ? `<a class="btn small" href="${esc(dl)}" download>下载原件</a>` : ''}
        ${p.kind !== 'image' ? '<button type="button" class="btn small" data-action="copy-text-inline">复制文本</button>' : ''}
        <button type="button" class="btn small danger" data-action="delete-attachment" data-agent="${esc(agent)}" data-sid="${esc(sid)}" data-id="${esc(aid)}" data-chat="${esc(chatKey || '')}">删除附件</button>
      </div>`);
  } catch (e) {
    if (e.code !== 401) setSheet(name || '附件预览', errorBannerHtml(e.message || '附件预览加载失败'));
  }
}

/* ---------- 目标定位 ---------- */
function normalizeDeviceId(id) {
  const s = String(id || '').toLowerCase();
  if (DEVICE_IDS.includes(s)) return s;
  const nameMap = { '云服务器': 'server', server: 'server', mac: 'mac', zero: 'zero', mitv: 'mitv', c152: 'c152', p4x: 'p4x' };
  if (nameMap[s]) return nameMap[s];
  for (const [k, p] of Object.entries(state.devices.panels || {})) {
    const dev = p && p.device ? p.device : p;
    if (dev && String(dev.name || dev.id || '').toLowerCase() === s) return k;
  }
  return null;
}
async function openEngineSession(engineKey, sid) {
  if (!engineKey) { navigate('chat'); return; }
  if (String(engineKey).startsWith('model:') && !findProvider(engineKey.slice(6))) {
    try { await ensureProviders(); } catch { /* ignore */ }
  }
  state.engine = engineKey;
  safeSet('nexus.engine', engineKey);
  const chat = getChat(engineKey);
  if (sid) {
    chat.sessionId = sid;
    chat.session = null;
    chat.loadedFor = null;
    chat.messages = [];
    chat.sessionOverride = null;
  }
  closeSheet();
  navigate('chat');
}
async function navigateTarget(target) {
  if (!target || typeof target !== 'object') { toast('没有可定位的目标'); return; }
  const type = String(target.type || '').toLowerCase();
  let id = target.id !== undefined && target.id !== null ? String(target.id) : '';
  if (['incident', 'attention', 'alert', 'ops', 'notification'].includes(type)) {
    closeSheet();
    navigate('ops');
    return;
  }
  if (type === 'task') {
    let agent = target.agent || target.agent_id || '';
    let tid = id;
    if (id.includes(':')) {
      const idx = id.indexOf(':');
      const prefix = id.slice(0, idx);
      const rest = id.slice(idx + 1);
      if (!agent || prefix === agent || ['hermes', 'dsh', 'dsh-mac', 'dshmac', 'codex', 'zero'].includes(prefix)) {
        agent = agent || prefix;
        tid = rest;
      }
    }
    if (!agent) {
      const data = state.tasks.data;
      const all = [...((data && data.tasks) || []), ...((data && data.scheduled) || []), ...((data && data.history) || [])];
      const found = all.find((t) => String(t.id) === id);
      if (found) agent = found.agent;
    }
    closeSheet();
    if (agent && tid) { await openTaskDetail(agent, tid); return; }
    navigate('tasks');
    return;
  }
  if (type === 'project') {
    closeSheet();
    navigate('projects');
    if (id) await openProjectDetail(id);
    return;
  }
  if (type === 'device') {
    const dev = normalizeDeviceId(id);
    closeSheet();
    navigate('devices');
    if (dev) await openDeviceDetail(dev);
    return;
  }
  if (type === 'message') {
    const n = (state.ops.notifications && state.ops.notifications.items || []).find((x) => String(x.id) === id);
    if (n) { closeSheet(); await handleNotificationOpen(n); } else { closeSheet(); navigate('ops'); }
    return;
  }
  if (['session', 'chat', 'model', 'hermes', 'dsh', 'codex', 'dsh-mac', 'dshmac'].includes(type)) {
    let engine = target.engine || target.agent || target.agent_id || type;
    if (type === 'session' || type === 'chat') engine = target.engine || target.agent || target.agent_id || '';
    if (engine === 'model' && target.provider) engine = 'model:' + target.provider;
    if (engine === 'dsh-mac') engine = 'dshmac';
    if (engine === 'dshmac' || engine === 'codex' || engine === 'hermes' || engine === 'dsh' || String(engine).startsWith('model:')) {
      closeSheet();
      await openEngineSession(engine, id || null);
      return;
    }
    closeSheet(); navigate('chat'); return;
  }
  toast(`暂不支持定位目标类型：${type || '未知'}`);
}

async function handleNotificationOpen(n) {
  if (!n) return;
  const id = n.id !== undefined && n.id !== null ? String(n.id) : '';
  if (n.unread !== false && id) {
    try { await api('api/notifications/read', { method: 'POST', body: { ids: [id] } }); } catch { /* ignore */ }
    n.unread = false;
    state.notificationsUnread = Math.max(0, (Number(state.notificationsUnread) || 0) - 1);
    updateBadge();
  }
  if (n.target) { await navigateTarget(n.target); return; }
  if (n.sessionId && ['hermes', 'dsh', 'codex'].includes(n.agent)) { closeSheet(); await openEngineSession(n.agent, n.sessionId); return; }
  navigate('ops');
}

/* ==========================================================================
   8. 设备中心与文件浏览
   ========================================================================== */
function deviceIconSvg(id) {
  const icons = {
    server: '<rect x="3" y="4" width="18" height="7" rx="2"/><rect x="3" y="13" width="18" height="7" rx="2"/><path d="M7 7.5h.01M7 16.5h.01"/>',
    mac: '<rect x="4" y="5" width="16" height="11" rx="2"/><path d="M2 19h20"/>',
    tv: '<rect x="3" y="5" width="18" height="12" rx="2"/><path d="M8 21h8M12 17v4"/>',
    c152: '<rect x="7" y="3" width="10" height="18" rx="3"/><path d="M11 7h2M10 12h4M10 16h4"/>',
    chip: '<rect x="7" y="7" width="10" height="10" rx="2"/><path d="M9 3v4M15 3v4M9 17v4M15 17v4M3 9h4M3 15h4M17 9h4M17 15h4"/>',
  };
  const iconKey = id === 'mac' ? 'mac' : id === 'mitv' ? 'tv' : id === 'c152' ? 'c152' : id === 'server' ? 'server' : 'chip';
  return `<svg viewBox="0 0 24 24">${icons[iconKey]}</svg>`;
}
const DEVICE_STATUS_TEXT = { online: '在线', offline: '离线', fault: '故障', unconfigured: '未配置', unavailable: '未接入' };
function deviceStatusLabel(status, online) {
  if (status && DEVICE_STATUS_TEXT[status]) return DEVICE_STATUS_TEXT[status];
  if (online === true) return '在线';
  if (online === false) return '离线';
  return NA;
}
function deviceStatusClass(status, online) {
  const v = status || (online ? 'online' : 'offline');
  if (v === 'online') return 'ok';
  if (v === 'fault') return 'err';
  if (v === 'offline') return 'muted';
  if (v === 'unavailable' || v === 'unconfigured') return 'muted';
  return '';
}
function pctOf(used, total) {
  const u = Number(used); const t = Number(total);
  if (!Number.isFinite(u) || !Number.isFinite(t) || t <= 0) return null;
  return Math.max(0, Math.min(100, Math.round((u / t) * 100)));
}
function barClassFor(pct) { if (pct === null || pct === undefined) return ''; return pct >= 90 ? 'bad' : pct >= 75 ? 'warn' : ''; }
function pctText(pct) { return pct === null || pct === undefined ? NA : `${pct}%`; }
function kvObjectRows(obj, skip = []) {
  if (!obj || typeof obj !== 'object') return `<div class="block-note">${NA}</div>`;
  const rows = [];
  for (const [k, v] of Object.entries(obj)) {
    if (skip.includes(k) || v === null || v === undefined) continue;
    let text;
    if (typeof v === 'object') { try { text = JSON.stringify(v); } catch { text = String(v); } }
    else text = String(v);
    rows.push(`<div class="kv-row"><span class="k">${esc(k)}</span><span class="v">${esc(text)}</span></div>`);
  }
  return rows.length ? `<div class="kv-list">${rows.join('')}</div>` : `<div class="block-note">${NA}</div>`;
}

function devicePanelPath(id) {
  if (id === 'server') return 'api/devices/server/panel';
  if (id === 'mac') return 'api/devices/mac/panel';
  return `api/devices/${encodeURIComponent(id)}/panel`;
}
async function loadDevices(force = false, soft = false) {
  if (!soft) { state.devices.loading = true; if (state.view === 'devices') renderDevices(); }
  const results = await Promise.allSettled(DEVICE_IDS.map((id) => api(devicePanelPath(id))));
  results.forEach((r, i) => {
    const id = DEVICE_IDS[i];
    if (r.status === 'fulfilled') { state.devices.panels[id] = r.value; delete state.devices.errors[id]; }
    else if (r.reason && r.reason.code !== 401) { state.devices.errors[id] = r.reason.message || '加载失败'; }
  });
  state.devices.loading = false;
  state.devices.fetchedAt = Date.now();
  if (state.view === 'devices') {
    renderDevices();
    if (!soft && state.subpage && state.schema.deviceId) renderDeviceDetail(state.schema.deviceId);
  }
}
function deviceSummary(id) {
  const panel = state.devices.panels[id];
  const err = state.devices.errors[id];
  if (id === 'server') {
    const p = panel || null;
    return {
      name: '云服务器',
      sub: p ? [p.hostname, p.os, p.kernel].filter(Boolean).join(' · ') : '物理/云主机',
      online: p ? !!p.online : null,
      status: p ? (p.online ? 'online' : 'offline') : '',
      summary: p ? (p.online ? `CPU ${p.metrics && p.metrics.cpu ? orNA(p.metrics.cpu.usage_pct, (v) => v + '%') : NA} · 内存 ${p.metrics && p.metrics.memory ? pctText(pctOf(p.metrics.memory.used, p.metrics.memory.total)) : NA} · 磁盘 ${p.metrics && p.metrics.disk ? orNA(p.metrics.disk.pct, (v) => v + '%') : NA}` : '主机离线') : (err ? `面板加载失败：${err}` : NA),
    };
  }
  if (id === 'mac') {
    const p = panel || null;
    return {
      name: 'Mac',
      sub: p ? [p.hostname, p.os, p.model].filter(Boolean).join(' · ') : 'Mac 桌面',
      online: p ? !!p.online : null,
      status: p ? (p.online ? 'online' : 'offline') : '',
      summary: p ? (p.online ? `DSH ${p.dsh && p.dsh.running ? '运行中' : '未运行'} · 桥接 ${p.dsh && p.dsh.bridge_ok ? '正常' : '异常'} · ${(p.projects || []).length} 个项目` : 'Mac 离线') : (err ? `面板加载失败：${err}` : NA),
    };
  }
  const dev = panel && panel.device ? panel.device : null;
  return {
    name: (dev && dev.name) || DEVICE_NAMES[id] || id,
    sub: dev ? [dev.id || id, dev.status].filter(Boolean).join(' · ') : (id === 'zero' ? '天枢 Zero' : id === 'mitv' ? '电视端' : id === 'c152' ? '对讲桥接' : 'P4X 设备'),
    online: dev ? dev.online : (panel ? panel.online : null),
    status: dev && dev.status ? dev.status : (dev ? (dev.online ? 'online' : 'offline') : ''),
    summary: dev ? (dev.summary || dev.detail || NA) : (err ? `面板加载失败：${err}` : NA),
  };
}
function renderDevices() {
  const el = $('#view-devices');
  if (!el) return;
  const head = `<div class="page-head"><h1 class="page-title">设备</h1><div class="page-subtitle">每台设备按真实能力呈现独立面板；不可用项显示原因，控制动作需确认与解锁。</div></div>`;
  const any = Object.keys(state.devices.panels).length > 0 || Object.keys(state.devices.errors).length > 0;
  if (!any && state.devices.loading) { el.innerHTML = `<div class="page-inner">${head}${loadingHtml('探测设备面板…')}</div>`; return; }
  const rows = DEVICE_IDS.map((id) => {
    const s = deviceSummary(id);
    const err = state.devices.errors[id];
    const panel = state.devices.panels[id];
    return `<button type="button" class="list-row device-row" data-action="device-open" data-id="${id}">
      <div class="device-icon">${deviceIconSvg(id)}</div>
      <div class="list-row-main">
        <div class="device-name">${esc(s.name)} ${panel ? pill(deviceStatusLabel(s.status, s.online), deviceStatusClass(s.status, s.online), true) : (err ? pill('加载失败', 'err') : pill(NA, 'muted'))}</div>
        <div class="device-sub">${esc(s.sub || '')}</div>
        <div class="list-sub">${esc(s.summary || NA)}</div>
      </div>
      <svg class="chevron" viewBox="0 0 24 24"><path d="m9 6 6 6-6 6"/></svg>
    </button>`;
  }).join('');
  el.innerHTML = `<div class="page-inner">${head}
    <div class="section-head"><span class="section-title">我的设备<span class="section-count">${DEVICE_IDS.length}</span></span><span class="section-actions"><button type="button" class="link-btn" data-action="devices-refresh">重新探测</button></span></div>
    <div class="group list">${rows}</div>
    <div class="note-line">面板来自 /api/devices/{server|mac|zero|mitv|c152|p4x}/panel${state.devices.fetchedAt ? ` · 采样 ${esc(clock(state.devices.fetchedAt))}` : ''}。</div>
    <div class="spacer-bottom"></div>
  </div>`;
}
async function openDeviceDetail(id) {
  if (!DEVICE_IDS.includes(id)) { toast('未知设备'); return; }
  state.schema.deviceId = id;
  openSubpage(DEVICE_NAMES[id] || id, loadingHtml('读取设备面板…'));
  try {
    const res = await api(devicePanelPath(id));
    state.devices.panels[id] = res;
    delete state.devices.errors[id];
  } catch (e) {
    if (e.code !== 401) state.devices.errors[id] = e.message || '加载失败';
  }
  renderDeviceDetail(id);
}
function renderDeviceDetail(id) {
  const panel = state.devices.panels[id];
  const err = state.devices.errors[id];
  const title = DEVICE_NAMES[id] || id;
  if (!panel) {
    setSubpageContent(title, `<div class="page-inner">${errorBannerHtml(`设备面板加载失败：${err || '未获取到数据'}`)}<div class="inline-actions"><button type="button" class="btn small" data-action="device-open" data-id="${esc(id)}">重试</button></div></div>`);
    return;
  }
  let html = '';
  if (id === 'server') html = renderServerPanel(panel, err);
  else if (id === 'mac') html = renderMacPanel(panel, err);
  else html = renderSimpleDevicePanel(panel, err);
  setSubpageContent(title, html);
}

function renderServerPanel(p, err) {
  const m = p.metrics || {};
  const cpu = m.cpu || {};
  const mem = m.memory || {};
  const disk = m.disk || {};
  const net = m.network || {};
  const memPct = pctOf(mem.used, mem.total);
  const cpuPct = typeof cpu.usage_pct === 'number' ? Math.max(0, Math.min(100, Math.round(cpu.usage_pct))) : null;
  const diskPct = typeof disk.pct === 'number' ? Math.max(0, Math.min(100, Math.round(disk.pct))) : pctOf(disk.used, disk.total);
  const load = Array.isArray(cpu.load) ? cpu.load.map((x) => typeof x === 'number' ? x.toFixed(2) : x).join(' / ') : NA;
  const containers = Array.isArray(p.containers) ? p.containers : [];
  const allowed = Array.isArray(p.actions_allowed) ? p.actions_allowed.map((x) => typeof x === 'string' ? x : (x.action || x.name || '')).filter(Boolean) : [];
  const containerActions = allowed.filter((a) => ['container_restart', 'container_start', 'container_stop'].includes(a));
  const containersHtml = containers.length ? containers.map((c) => `<div class="list-row">
    <div class="list-row-main">
      <div class="list-title">${esc(c.name || '容器')} ${pill(c.state || c.status || NA, /running/i.test(String(c.state || c.status)) ? 'ok' : (/exit|dead|stop/i.test(String(c.state || c.status)) ? 'muted' : 'warn'))}</div>
      <div class="list-sub">${esc(c.image || NA)}</div>
      <div class="list-meta">${c.status ? esc(c.status) : ''}${c.ports ? ` · 端口 ${esc(typeof c.ports === 'string' ? c.ports : JSON.stringify(c.ports))}` : ''}</div>
    </div>
    <div class="list-row-side" style="max-width:none">
      <button type="button" class="btn small" data-action="container-logs" data-name="${esc(c.name)}">日志</button>
      ${containerActions.length ? `<button type="button" class="btn small" data-action="container-action-menu" data-name="${esc(c.name)}">操作</button>` : ''}
    </div>
  </div>`).join('') : emptyStateHtml('未获取到容器列表', '', true);
  const images = Array.isArray(p.images) ? p.images : [];
  const imagesHtml = images.length ? images.map((im) => `<div class="list-row"><div class="list-row-main"><div class="list-title mono" style="font-size:12.5px">${esc(im.repo || '')}${im.tag ? ':' + esc(im.tag) : ''}</div><div class="list-sub">${esc(im.id || '')}</div></div><span class="tag">${esc(fmtSize(im.size))}</span></div>`).join('') : `<div class="block-note">${NA}</div>`;
  const services = Array.isArray(p.services) ? p.services : [];
  const servicesHtml = services.length ? services.map((s) => `<div class="list-row"><div class="list-row-main"><div class="list-title">${esc(s.name || '服务')}</div>${s.sub ? `<div class="list-sub">${esc(s.sub)}</div>` : ''}</div>${pill(s.state || NA, /active|running/i.test(String(s.state)) ? 'ok' : 'muted')}</div>`).join('') : `<div class="block-note">${NA}</div>`;
  const cron = Array.isArray(p.cron) ? p.cron : [];
  const cronHtml = cron.length ? cron.map((c) => `<div class="list-row"><div class="list-row-main"><div class="list-title mono" style="font-size:12px">${esc(c.schedule || '')}</div><div class="list-sub">${esc(c.command || '')}</div><div class="list-meta">${esc(c.user || '')}</div></div></div>`).join('') : `<div class="block-note">${NA}</div>`;
  const agents = Array.isArray(p.agents) ? p.agents : [];
  const agentsHtml = agents.length ? agents.map((a) => `<div class="list-row"><div class="list-row-main"><div class="list-title">${esc(a.name || '智能体')}</div>${a.pid ? `<div class="list-sub">PID ${esc(a.pid)}</div>` : ''}</div>${pill(a.status || NA, /online|running|active/i.test(String(a.status)) ? 'ok' : 'muted', true)}</div>`).join('') : `<div class="block-note">${NA}</div>`;
  const health = Array.isArray(p.api_health) ? p.api_health : [];
  const healthHtml = health.length ? health.map((h) => `<div class="list-row"><div class="list-row-main"><div class="list-title">${esc(h.name || '接口')}</div><div class="list-sub"><code class="path">${esc(h.url || '')}</code></div></div><div class="list-row-side"><span>${pill(h.ok ? '正常' : '异常', h.ok ? 'ok' : 'err')}</span><span class="list-meta">${h.status !== undefined && h.status !== null ? `HTTP ${esc(h.status)}` : ''}${typeof h.latency_ms === 'number' ? ` · ${h.latency_ms} ms` : ''}</span></div></div>`).join('') : `<div class="block-note">${NA}</div>`;
  const storage = Array.isArray(p.storage) ? p.storage : [];
  const storageHtml = storage.length ? storage.map((s) => { const pct = s.pct !== undefined ? Number(s.pct) : pctOf(s.used, s.total); return `<div class="list-row"><div class="list-row-main"><div class="list-title mono" style="font-size:12.5px">${esc(s.mount || '')}</div><div class="list-sub">已用 ${esc(fmtSize(s.used))} / 总 ${esc(fmtSize(s.total))} · 可用 ${esc(fmtSize(s.available))}</div><div class="bar ${barClassFor(pct)}"><i style="width:${Number.isFinite(pct) ? Math.max(0, Math.min(100, pct)) : 0}%"></i></div></div><span class="tag">${pctText(Number.isFinite(pct) ? Math.round(pct) : null)}</span></div>`; }).join('') : `<div class="block-note">${NA}</div>`;
  const backups = Array.isArray(p.backups) ? p.backups : [];
  const backupsHtml = backups.length ? backups.map((b) => `<div class="list-row"><div class="list-row-main"><div class="list-title mono" style="font-size:11.5px;overflow-wrap:anywhere">${esc(b.path || '')}</div><div class="list-sub">${esc(fmtSize(b.size))} · ${esc(clock(b.mtime) || NA)}</div></div></div>`).join('') : `<div class="block-note">${NA}</div>`;
  return `<div class="page-inner">
    <div class="page-head">
      <div class="section-actions">${p.online ? pill('在线', 'ok', true) : pill('离线', 'muted', true)}<span class="tag">${esc(p.hostname || '主机')}</span><span class="tag">${esc(p.os || '')}</span><span class="tag">${esc(p.kernel || '')}</span></div>
      <div class="list-meta" style="margin-top:6px">运行时长 ${esc(fmtUptime(p.uptime_sec))} · 采样 ${esc(clock(p.fetched_at) || NA)} · 来源 ${esc(p.source || NA)}</div>
      <div class="inline-actions"><button type="button" class="btn small" data-action="device-refresh" data-id="server">刷新面板</button></div>
    </div>
    ${err ? errorBannerHtml(err) : ''}
    <div class="stat-grid two">
      <div class="stat"><div class="stat-label">CPU</div><div class="stat-value">${esc(cpuPct === null ? NA : `${cpuPct}%`)}</div><div class="stat-sub">${esc(cpu.cores ?? NA)} 核 · 负载 ${esc(load)}</div>${cpuPct === null ? '' : `<div class="bar ${barClassFor(cpuPct)}"><i style="width:${cpuPct}%"></i></div>`}</div>
      <div class="stat"><div class="stat-label">内存</div><div class="stat-value">${esc(pctText(memPct))}</div><div class="stat-sub">${esc(fmtSize(mem.used))} / ${esc(fmtSize(mem.total))} · 可用 ${esc(fmtSize(mem.available))}</div>${memPct === null ? '' : `<div class="bar ${barClassFor(memPct)}"><i style="width:${memPct}%"></i></div>`}</div>
      <div class="stat"><div class="stat-label">磁盘</div><div class="stat-value">${esc(pctText(diskPct))}</div><div class="stat-sub">${esc(fmtSize(disk.used))} / ${esc(fmtSize(disk.total))} · 可用 ${esc(fmtSize(disk.available))}</div>${diskPct === null ? '' : `<div class="bar ${barClassFor(diskPct)}"><i style="width:${diskPct}%"></i></div>`}</div>
      <div class="stat"><div class="stat-label">网络</div><div class="stat-value" style="font-size:15px">${esc(fmtSize(net.rx_rate))} / ${esc(fmtSize(net.tx_rate))}</div><div class="stat-sub">累计 RX ${esc(fmtSize(net.rx_bytes))} · TX ${esc(fmtSize(net.tx_bytes))} · 接口 ${esc(Array.isArray(net.interfaces) ? net.interfaces.map((i) => typeof i === 'string' ? i : (i.name || '')).filter(Boolean).join(', ') : NA)}</div></div>
    </div>
    <div class="detail-section"><div class="detail-title">容器<span class="section-count">${containers.length}</span></div><div class="kv-list list">${containersHtml}</div><div class="note-line">白名单动作：${esc(allowed.length ? allowed.join('、') : '未开放')}。执行前需二次确认与口令解锁，写入审计。</div></div>
    <div class="detail-section"><div class="detail-title">存储</div><div class="kv-list list">${storageHtml}</div></div>
    <div class="detail-section"><div class="detail-title">镜像<span class="section-count">${images.length}</span></div><div class="kv-list list">${imagesHtml}</div></div>
    <div class="detail-section"><div class="detail-title">服务</div><div class="kv-list list">${servicesHtml}</div></div>
    <div class="detail-section"><div class="detail-title">定时任务</div><div class="kv-list list">${cronHtml}</div></div>
    <div class="detail-section"><div class="detail-title">智能体</div><div class="kv-list list">${agentsHtml}</div></div>
    <div class="detail-section"><div class="detail-title">API 健康</div><div class="kv-list list">${healthHtml}</div></div>
    <div class="detail-section"><div class="detail-title">备份</div><div class="kv-list list">${backupsHtml}</div></div>
    <div class="spacer-bottom"></div>
  </div>`;
}

function renderMacPanel(p, err) {
  const m = p.metrics || {};
  const mem = m.memory || {};
  const disk = m.disk || {};
  const net = m.network || {};
  const memPct = pctOf(mem.used, mem.total);
  const diskPct = typeof disk.pct === 'number' ? Math.round(disk.pct) : pctOf(disk.used, disk.total);
  const projects = Array.isArray(p.projects) ? p.projects : [];
  const processes = Array.isArray(p.processes) ? p.processes : [];
  const services = Array.isArray(p.services) ? p.services : [];
  const caps = Array.isArray(p.capabilities) ? p.capabilities : [];
  const allowed = Array.isArray(p.actions_allowed) ? p.actions_allowed.map((x) => typeof x === 'string' ? x : (x.action || x.name || '')).filter(Boolean) : [];
  const projectsHtml = projects.length ? projects.map((pr) => `<div class="list-row"><div class="list-row-main"><div class="list-title">${esc(pr.name || pr.path || '项目')}</div><div class="list-sub"><code class="path">${esc(pr.path || '')}</code></div><div class="list-meta">${pr.branch ? `分支 ${esc(pr.branch)}` : ''}${pr.last_commit ? ` · ${esc(pr.last_commit)}` : ''}</div></div></div>`).join('') : `<div class="block-note">${NA}</div>`;
  const procHtml = processes.length ? processes.map((x) => `<div class="list-row"><div class="list-row-main"><div class="list-title">${esc(x.name || '进程')} <span class="tag">PID ${esc(orNA(x.pid))}</span></div></div><div class="list-row-side"><span class="list-meta">CPU ${esc(orNA(x.cpu))} · 内存 ${esc(orNA(x.mem))}</span></div></div>`).join('') : `<div class="block-note">${NA}</div>`;
  const svcHtml = services.length ? services.map((x) => `<div class="list-row"><div class="list-row-main"><div class="list-title">${esc(x.label || '服务')}</div></div>${pill(x.status || NA, /run|ok|active/i.test(String(x.status)) ? 'ok' : 'muted')}</div>`).join('') : `<div class="block-note">${NA}</div>`;
  const capsHtml = caps.length ? caps.map((c) => `<div class="list-row"><div class="list-row-main"><div class="list-title">${esc(c.name || '能力')}</div><div class="list-sub">${esc(c.detail || '')}${!c.available && c.reason ? `<br><span class="warn-text">${esc(c.reason)}</span>` : ''}</div></div>${c.available ? pill('可用', 'ok') : pill('不可用', 'muted')}</div>`).join('') : `<div class="block-note">${NA}</div>`;
  return `<div class="page-inner">
    <div class="page-head">
      <div class="section-actions">${p.online ? pill('在线', 'ok', true) : pill('离线', 'muted', true)}<span class="tag">${esc(p.hostname || 'Mac')}</span><span class="tag">${esc(p.os || '')}</span><span class="tag">${esc(p.model || '')}</span></div>
      <div class="list-meta" style="margin-top:6px">运行时长 ${esc(fmtUptime(p.uptime_sec))} · 采样 ${esc(clock(p.fetched_at) || NA)} · 来源 ${esc(p.source || NA)}</div>
      <div class="inline-actions">
        <button type="button" class="btn small" data-action="device-refresh" data-id="mac">刷新面板</button>
        <button type="button" class="btn small" data-action="browse-source" data-source="devices-mac">文件浏览</button>
        <button type="button" class="btn small" data-action="mac-upload">上传到收件箱</button>
        ${allowed.includes('bridge_restart') ? '<button type="button" class="btn small danger" data-action="mac-bridge-restart">重启桥接</button>' : ''}
      </div>
    </div>
    ${err ? errorBannerHtml(err) : ''}
    <div class="stat-grid two">
      <div class="stat"><div class="stat-label">CPU 负载</div><div class="stat-value" style="font-size:16px">${esc(Array.isArray(m.cpu_load) ? m.cpu_load.map((x) => typeof x === 'number' ? x.toFixed(2) : x).join(' / ') : orNA(m.cpu_load))}</div><div class="stat-sub">1 / 5 / 15 分钟</div></div>
      <div class="stat"><div class="stat-label">内存</div><div class="stat-value">${esc(pctText(memPct))}</div><div class="stat-sub">${esc(fmtSize(mem.used))} / ${esc(fmtSize(mem.total))}</div>${memPct === null ? '' : `<div class="bar ${barClassFor(memPct)}"><i style="width:${memPct}%"></i></div>`}</div>
      <div class="stat"><div class="stat-label">磁盘</div><div class="stat-value">${esc(pctText(diskPct))}</div><div class="stat-sub">${esc(fmtSize(disk.used))} / ${esc(fmtSize(disk.total))}</div>${diskPct === null ? '' : `<div class="bar ${barClassFor(diskPct)}"><i style="width:${diskPct}%"></i></div>`}</div>
      <div class="stat"><div class="stat-label">网络</div><div class="stat-value" style="font-size:14px">RX ${esc(fmtSize(net.rx_bytes))}</div><div class="stat-sub">TX ${esc(fmtSize(net.tx_bytes))}${net.rx_rate !== undefined ? ` · ${esc(fmtSize(net.rx_rate))}/s` : ''}</div></div>
    </div>
    <div class="detail-section"><div class="detail-title">DSH / Codex</div><div class="kv-list">
      <div class="kv-row"><span class="k">DSH</span><span class="v">${p.dsh && p.dsh.running ? '运行中' : '未运行'}${p.dsh && p.dsh.version ? ' · ' + esc(p.dsh.version) : ''}</span></div>
      <div class="kv-row"><span class="k">桥接</span><span class="v">${p.dsh && p.dsh.bridge_ok ? '正常' : '异常'}</span></div>
      <div class="kv-row"><span class="k">Codex</span><span class="v">${esc(orNA(p.codex && p.codex.version))} · 认证 ${esc(orNA(p.codex && p.codex.auth))}</span></div>
    </div></div>
    <div class="detail-section"><div class="detail-title">项目<span class="section-count">${projects.length}</span></div><div class="kv-list list">${projectsHtml}</div></div>
    <div class="detail-section"><div class="detail-title">能力</div><div class="kv-list list">${capsHtml}</div></div>
    <div class="detail-section"><div class="detail-title">进程</div><div class="kv-list list">${procHtml}</div></div>
    <div class="detail-section"><div class="detail-title">服务</div><div class="kv-list list">${svcHtml}</div></div>
    <div class="detail-section"><div class="detail-title">文件根目录</div><div class="kv-list">${(p.files_roots || []).length ? (p.files_roots || []).map((r) => `<div class="kv-row"><span class="v left"><code class="path">${esc(typeof r === 'string' ? r : (r.path || ''))}</code></span></div>`).join('') : `<div class="block-note">${NA}</div>`}</div></div>
    <div class="note-line">白名单动作：${esc(allowed.length ? allowed.join('、') : '未开放')}；文件操作限制在白名单根目录内，上传仅写入 ~/Downloads/nexus-inbox/。</div>
    <div class="spacer-bottom"></div>
  </div>`;
}

function renderSimpleDevicePanel(panel, err) {
  const dev = panel.device || panel;
  const caps = Array.isArray(dev.capabilities) ? dev.capabilities : (Array.isArray(panel.capabilities) ? panel.capabilities : []);
  const capsHtml = caps.length ? caps.map((c) => `<div class="list-row"><div class="list-row-main"><div class="list-title">${esc(c.name || '能力')}</div>${c.detail ? `<div class="list-sub">${esc(c.detail)}</div>` : ''}${!c.available && c.reason ? `<div class="list-meta warn-text">${esc(c.reason)}</div>` : ''}</div>${c.available ? pill('可用', 'ok') : pill('不可用', 'muted')}</div>`).join('') : emptyStateHtml('未获取到能力列表', '', true);
  const detailObj = dev.detail && typeof dev.detail === 'object' ? dev.detail : null;
  return `<div class="page-inner">
    <div class="page-head">
      <div class="section-actions">${pill(deviceStatusLabel(dev.status, dev.online), deviceStatusClass(dev.status, dev.online), true)}<span class="tag">${esc(dev.id || '')}</span></div>
      <div class="page-subtitle">${esc(dev.summary || NA)}</div>
      <div class="list-meta" style="margin-top:6px">采样 ${esc(clock(dev.fetched_at || panel.fetched_at) || NA)} · 来源 ${esc(dev.source || panel.source || NA)}</div>
      <div class="inline-actions"><button type="button" class="btn small" data-action="device-refresh" data-id="${esc(dev.id || '')}">刷新面板</button></div>
    </div>
    ${err ? errorBannerHtml(err) : ''}
    <div class="detail-section"><div class="detail-title">设备状态</div><div class="kv-list">
      <div class="kv-row"><span class="k">设备</span><span class="v">${esc(orNA(dev.name))}</span></div>
      <div class="kv-row"><span class="k">状态</span><span class="v">${esc(orNA(dev.status))} · ${dev.online ? '在线' : '离线'}</span></div>
      <div class="kv-row stack"><span class="k">摘要</span><span class="v left">${esc(orNA(dev.summary))}</span></div>
    </div></div>
    <div class="detail-section"><div class="detail-title">能力<span class="section-count">${caps.length}</span></div><div class="kv-list list">${capsHtml}</div></div>
    ${detailObj ? `<div class="detail-section"><div class="detail-title">详情</div>${kvObjectRows(detailObj)}</div>` : ''}
    <div class="spacer-bottom"></div>
  </div>`;
}

/* ---------- 文件浏览 ---------- */
const BROWSER_SOURCES = {
  'dsh-server': { title: 'DSH Server 文件', workspaces: 'api/dsh-server/workspaces', dirs: 'api/dsh-server/directories', file: 'api/dsh-server/files', download: null },
  'dsh-mac': { title: 'DSH Mac 文件', workspaces: 'api/dsh-mac/workspaces', dirs: 'api/dsh-mac/directories', file: 'api/dsh-mac/files', download: 'api/dsh-mac/files/download' },
  'devices-mac': { title: 'Mac 文件', workspaces: null, dirs: 'api/devices/mac/directories', file: 'api/devices/mac/files', download: 'api/devices/mac/files/download' },
};
function normalizeRoots(arr) {
  if (!Array.isArray(arr)) return [];
  return arr.map((x) => typeof x === 'string' ? { path: x, title: x } : { path: x.path || '', title: x.title || x.path || '' }).filter((x) => x.path);
}
async function openBrowser(source, opts = {}) {
  const cfg = BROWSER_SOURCES[source];
  if (!cfg) { toast('未知文件来源'); return; }
  state.browser = { source, path: opts.path || null, data: null, loading: false, error: null, file: null, fileLoading: false, roots: null, rootsLoading: true, pickMode: !!opts.pickDir, onPick: opts.onPick || null };
  openSheet(cfg.title + (opts.pickDir ? ' · 选择目录' : ''), loadingHtml('读取目录…'), { full: true });
  try {
    if (source === 'devices-mac') {
      let roots = state.devices.panels.mac && state.devices.panels.mac.files_roots;
      if (!roots) {
        try { const p = await api('api/devices/mac/panel'); state.devices.panels.mac = p; roots = p.files_roots; } catch { /* ignore */ }
      }
      state.browser.roots = normalizeRoots(roots);
    } else {
      const res = await api(cfg.workspaces);
      state.browser.roots = normalizeRoots(res.workspaces || []);
    }
  } catch (e) { state.browser.rootsError = e.message; }
  state.browser.rootsLoading = false;
  if (opts.path) await loadBrowserPath(opts.path);
  else renderBrowser();
}
async function loadBrowserPath(path) {
  const b = state.browser;
  const cfg = BROWSER_SOURCES[b.source];
  if (!cfg) return;
  b.path = path;
  b.loading = true;
  b.error = null;
  b.file = null;
  renderBrowser();
  try {
    b.data = await api(`${cfg.dirs}?path=${encodeURIComponent(path)}`);
    b.error = null;
  } catch (e) {
    if (e.code !== 401) { b.error = e.message || '目录读取失败'; b.data = null; }
  } finally {
    b.loading = false;
    renderBrowser();
  }
}
async function browserOpenFile(path) {
  const b = state.browser;
  const cfg = BROWSER_SOURCES[b.source];
  if (!cfg) return;
  b.fileLoading = true;
  b.file = null;
  b.error = null;
  renderBrowser();
  try {
    b.file = await api(`${cfg.file}?path=${encodeURIComponent(path)}`);
  } catch (e) {
    if (e.code !== 401) b.error = e.message || '文件读取失败';
  } finally {
    b.fileLoading = false;
    renderBrowser();
  }
}
function renderBrowser() {
  const b = state.browser;
  const cfg = BROWSER_SOURCES[b.source];
  if (!cfg) return;
  let body = '';
  const title = cfg.title + (b.pickMode ? ' · 选择目录' : '');
  if (b.fileLoading) body = loadingHtml('读取文件…');
  else if (b.file) {
    const f = b.file;
    const dl = cfg.download ? `${cfg.download}?path=${encodeURIComponent(f.path || b.path || '')}` : '';
    body = `<div class="path-bar"><button type="button" class="btn small" data-action="browser-back-dir">返回目录</button><span>${esc(f.path || '')}</span></div>
      ${b.error ? errorBannerHtml(b.error) : ''}
      <div class="form-section"><pre class="preview-pre">${esc(f.content || '')}</pre></div>
      ${f.truncated ? '<div class="note-line">内容已截断。</div>' : ''}
      <div class="inline-actions">${dl ? `<a class="btn small" href="${esc(dl)}" download>下载文件</a>` : ''}<button type="button" class="btn small" data-action="copy-text-inline">复制内容</button></div>`;
    state.previewText = f.content || '';
  } else if (b.loading) body = loadingHtml('读取目录…');
  else if (b.error) body = `${errorBannerHtml(b.error)}<div class="inline-actions"><button type="button" class="btn small" data-action="browser-back-dir">返回目录</button></div>`;
  else {
    const roots = (b.roots && b.roots.length) ? `<div class="browser-roots">${b.roots.map((r) => `<button type="button" class="btn small" data-action="browser-goto" data-path="${esc(r.path)}">${esc(r.title || r.path)}</button>`).join('')}</div>` : (b.rootsLoading ? loadingHtml('读取工作空间…') : '');
    const pathBar = b.path ? `<div class="path-bar"><button type="button" class="btn small" data-action="browser-up">返回上级</button><span>${esc(b.path)}</span></div>` : '';
    const manual = `<div style="display:flex;gap:6px;margin-bottom:8px"><input id="browserPathInput" class="input" style="min-height:34px;font-size:13px" value="${esc(b.path || '')}" placeholder="输入绝对路径" autocomplete="off" autocapitalize="off" spellcheck="false" aria-label="目录路径"><button type="button" class="btn small" data-action="browser-go-path">前往</button></div>`;
    let listing = '';
    if (b.data) {
      const dirs = Array.isArray(b.data.dirs) ? b.data.dirs : [];
      const files = Array.isArray(b.data.files) ? b.data.files : [];
      const dirRows = dirs.map((d) => `<button type="button" class="list-row" data-action="browser-goto" data-path="${esc(d.path)}"><span class="tag">目录</span><div class="list-row-main"><div class="list-title">${esc(d.name || d.path)}</div></div><svg class="chevron" viewBox="0 0 24 24"><path d="m9 6 6 6-6 6"/></svg></button>`).join('');
      const fileRows = files.map((f) => `<button type="button" class="list-row" data-action="browser-open-file" data-path="${esc(f.path)}"><div class="list-row-main"><div class="list-title">${esc(f.name || f.path)}</div><div class="list-sub">${esc(fmtSize(f.size))}${f.mtime_ms ? ` · ${esc(clock(f.mtime_ms))}` : ''}</div></div><svg class="chevron" viewBox="0 0 24 24"><path d="m9 6 6 6-6 6"/></svg></button>`).join('');
      listing = `<div class="group list">${dirRows}${fileRows}${!dirRows && !fileRows ? emptyStateHtml('目录为空', '', true) : ''}</div>`;
    }
    const pick = b.pickMode && b.path ? `<div class="form-actions"><button type="button" class="btn primary small" data-action="browser-pick">使用当前目录：${esc(b.path)}</button></div>` : '';
    body = `${roots}${manual}${pathBar}${pick}${listing || (b.rootsLoading ? '' : emptyStateHtml('请选择工作空间或输入路径', '', true))}`;
  }
  setSheet(title, body);
}

/* ==========================================================================
   9. 设备 / 容器 / 桥接动作
   ========================================================================== */
async function openContainerLogs(name) {
  openSheet(`容器日志 · ${name}`, loadingHtml('读取日志…'), { full: true });
  try {
    const res = await api(`api/devices/server/containers/${encodeURIComponent(name)}/logs?tail=100`);
    setSheet(`容器日志 · ${name}`, `<div class="preview-meta">${esc(res.name || name)} · tail 100</div><div class="form-section"><pre class="preview-pre">${esc(res.logs || '')}</pre></div>`);
  } catch (e) { if (e.code !== 401) setSheet(`容器日志 · ${name}`, errorBannerHtml(e.message)); }
}
async function openContainerActionMenu(name) {
  const panel = state.devices.panels.server || {};
  const allowed = Array.isArray(panel.actions_allowed) ? panel.actions_allowed.map((x) => typeof x === 'string' ? x : (x.action || x.name || '')).filter((a) => ['container_restart', 'container_start', 'container_stop'].includes(a)) : [];
  if (!allowed.length) { toast('未开放容器白名单动作'); return; }
  const labels = { container_restart: '重启容器', container_start: '启动容器', container_stop: '停止容器' };
  openSheet(`容器操作 · ${name}`, `<div class="note-line">目标容器：${esc(name)}。仅白名单动作，执行前需二次确认与口令解锁。</div><div class="group list" style="margin-top:10px">${allowed.map((a) => `<button type="button" class="list-row" data-action="container-action-run" data-name="${esc(name)}" data-act="${esc(a)}"><div class="list-row-main"><div class="list-title">${esc(labels[a] || a)}</div><div class="list-sub">${esc(a)}</div></div><svg class="chevron" viewBox="0 0 24 24"><path d="m9 6 6 6-6 6"/></svg></button>`).join('')}</div>`);
}
async function runContainerAction(name, action) {
  const labels = { container_restart: '重启容器', container_start: '启动容器', container_stop: '停止容器' };
  const note = await modalPrompt({
    title: `${labels[action] || action} · ${name}`,
    message: '确认在云服务器上执行该白名单操作？动作将写入审计日志。',
    label: '备注（可选）', placeholder: '操作原因', confirmLabel: '确认执行', danger: true,
  });
  if (note === null) return;
  try {
    const body = { action, target: name, confirm: true };
    if (note.trim()) body.note = note.trim();
    const r = await withElevation(() => api('api/devices/server/action', { method: 'POST', body }));
    if (r === null) return;
    if (r.ok === false) { toast(r.need_confirm ? '服务端要求二次确认' : (r.error || r.detail || '操作未执行')); return; }
    toast('动作已执行');
    closeSheet();
    await openDeviceDetail('server');
  } catch (e) { if (e.code !== 401) toast(e.message); }
}
async function runMacBridgeRestart() {
  const ok = await modalConfirm({ title: '重启 Mac 桥接', message: '将重启 Mac 桥接服务（执行前会备份），进行中的连接会短暂中断。', confirmLabel: '确认重启', danger: true });
  if (!ok) return;
  try {
    const r = await withElevation(() => api('api/devices/mac/action', { method: 'POST', body: { action: 'bridge_restart', confirm: true } }));
    if (r === null) return;
    if (r.ok === false) { toast(r.need_confirm ? '服务端要求二次确认' : (r.error || r.detail || '操作未执行')); return; }
    toast('桥接重启请求已执行');
    await openDeviceDetail('mac');
  } catch (e) { if (e.code !== 401) toast(e.message); }
}
async function macUploadFile(file) {
  if (!file) return;
  if (file.size > 10 * 1024 * 1024) { toast('文件不能超过 10MB'); return; }
  try {
    const b64 = await readAsBase64(file);
    const r = await api('api/devices/mac/files/upload', { method: 'POST', body: { name: file.name || 'file', content_base64: b64 } });
    toast(`已上传到 ${r.path || '收件箱'}`);
  } catch (e) { if (e.code !== 401) toast(`上传失败：${e.message}`); }
}

/* ==========================================================================
   10. 运维消息（太医事故 + 关注事项 + 通知）
   ========================================================================== */
function isAttentionRead(key) { return state.readAttention.has(key); }
function markAttentionRead(key) {
  state.readAttention.add(key);
  saveList('nexus.readAttention', state.readAttention);
  updateBadge();
}
function qRow(label, value) {
  const text = hasVal(value) ? String(value) : NA;
  return `<div class="q-item"><div class="q-label">${esc(label)}</div><div class="q-value${text === NA ? ' muted' : ''}">${esc(text)}</div></div>`;
}
function attentionCardHtml(it, idx) {
  const key = `att:${it.id}`;
  const read = isAttentionRead(key);
  const resolved = it.resolved === true;
  return `<div class="ops-card">
    <div class="ops-card-head">
      <div class="ops-card-title">${read ? '' : '<i class="unread-mark" style="display:inline-block;margin-right:6px"></i>'}${esc(it.title || '关注事项')}</div>
      <div style="display:flex;gap:4px;flex-wrap:wrap;justify-content:flex-end">
        ${it.severity ? pill(it.severity, severityClass(it.severity)) : ''}
        ${resolved ? pill('已解决', 'ok') : pill('未解决', 'warn')}
        ${it.need_user ? pill('需要你', 'err') : pill('无需操作', 'muted')}
      </div>
    </div>
    <div class="q-list">
      ${qRow('发生了什么', it.what)}
      ${qRow('影响', it.impact)}
      ${qRow('是否解决', resolved ? '是' : '否')}
      ${qRow('太医操作', Array.isArray(it.taiyi_actions) && it.taiyi_actions.length ? it.taiyi_actions.join('；') : '')}
      ${qRow('是否需要你', it.need_user ? '需要' : '不需要')}
      ${qRow('如何处理', it.how_to_handle)}
    </div>
    <div class="ops-actions">
      ${read ? '<span class="tag">已读</span>' : `<button type="button" class="btn small" data-action="ops-mark-read" data-kind="attention" data-id="${esc(it.id)}">标记已读</button>`}
      <button type="button" class="btn small" data-action="ops-locate-attention" data-idx="${idx}">定位目标</button>
      ${it.source ? `<span class="tag">${esc(it.source)}</span>` : ''}
      ${it.ts ? `<span class="task-time">${esc(timeAgo(it.ts))}</span>` : ''}
    </div>
  </div>`;
}
function incidentCardHtml(inc) {
  const key = `inc:${inc.id}`;
  const read = isAttentionRead(key) || inc.resolved === true;
  const resolved = inc.resolved === true;
  const actions = Array.isArray(inc.actions) ? inc.actions : [];
  const actionsText = actions.length
    ? actions.map((a) => [clock(a.ts), a.action_id || '动作', a.status || '', a.detail || ''].filter(Boolean).join(' · ')).join('\n')
    : '';
  const resolvedText = resolved
    ? `是${inc.resolved_at ? ` · ${clock(inc.resolved_at)}` : ''}${inc.resolution ? ` · ${inc.resolution}` : ''}`
    : `否${inc.status ? ` · ${inc.status}` : ''}`;
  const needText = inc.need_user ? `需要${inc.need_user_reason ? ` · ${inc.need_user_reason}` : ''}` : '不需要';
  return `<div class="ops-card">
    <div class="ops-card-head">
      <div class="ops-card-title">${!read ? '<i class="unread-mark" style="display:inline-block;margin-right:6px"></i>' : ''}${esc(inc.title || inc.what_happened || '太医事故')}</div>
      <div style="display:flex;gap:4px;flex-wrap:wrap;justify-content:flex-end">
        ${inc.severity ? pill(inc.severity, severityClass(inc.severity)) : ''}
        ${resolved ? pill('已解决', 'ok') : pill('未解决', 'warn')}
        ${inc.need_user ? pill('需要你', 'err') : ''}
      </div>
    </div>
    <div class="q-list">
      ${qRow('发生了什么', inc.what_happened)}
      ${qRow('影响', inc.impact)}
      ${qRow('是否解决', resolvedText)}
      ${qRow('太医操作', actionsText)}
      ${qRow('是否需要你', needText)}
      ${qRow('如何处理', inc.how_to_handle)}
    </div>
    <div class="ops-actions">
      ${!read && !resolved ? `<button type="button" class="btn small" data-action="ops-mark-read" data-kind="incident" data-id="${esc(inc.id)}">标记已读</button>` : ''}
      <button type="button" class="btn small" data-action="ops-locate-incident" data-id="${esc(inc.id)}">定位目标</button>
      ${!resolved ? `<button type="button" class="btn small danger" data-action="ops-resolve" data-id="${esc(inc.id)}">标记已解决</button>` : ''}
      <span class="tag">${esc(inc.id || '')}</span>
      ${inc.timestamps && inc.timestamps.last_seen ? `<span class="task-time">${esc(timeAgo(inc.timestamps.last_seen))}</span>` : ''}
    </div>
  </div>`;
}
function notificationCardHtml(n) {
  const id = String(n.id ?? '');
  const unread = n.unread !== false;
  return `<button type="button" class="notif-item ${unread ? 'unread' : ''}" data-action="notif-open" data-id="${esc(id)}">
    <i class="status-dot ${unread ? 'fault' : 'offline'}" style="margin-top:5px"></i>
    <div class="notif-body">
      <div class="notif-title">${esc(n.title || '通知')}</div>
      ${n.detail ? `<div class="notif-detail">${esc(n.detail)}</div>` : ''}
      <div class="notif-meta">${n.agent ? `<span class="tag">${esc(agentLabel(n.agent))}</span>` : ''}${n.kind ? `<span>${esc(n.kind)}</span>` : ''}<span>${esc(timeAgo(n.time))}</span>${n.actionable ? '<span class="tag accent">可处理</span>' : ''}${n.target && n.target.type ? `<span class="tag">${esc(n.target.type)}</span>` : ''}</div>
    </div>
    <svg class="chevron" viewBox="0 0 24 24"><path d="m9 6 6 6-6 6"/></svg>
  </button>`;
}
async function loadOpsCenter(soft = false) {
  if (!soft) { state.ops.loading = true; if (state.view === 'ops') renderOps(); }
  const reqs = [
    api('api/ops/incidents').catch((e) => ({ __error: e.message || '加载失败', __code: e.code })),
    api('api/attention').catch((e) => ({ __error: e.message || '加载失败', __code: e.code })),
    api('api/notifications').catch((e) => ({ __error: e.message || '加载失败', __code: e.code })),
  ];
  const [inc, att, notif] = await Promise.all(reqs);
  state.ops.errors = {};
  if (inc && !inc.__error) state.ops.incidents = inc; else { state.ops.errors.incidents = (inc && inc.__error) || '加载失败'; if (!state.ops.incidents) state.ops.incidents = null; }
  if (att && !att.__error) { state.ops.attention = att; state.attention = att; } else { state.ops.errors.attention = (att && att.__error) || '加载失败'; }
  if (notif && !notif.__error) {
    state.ops.notifications = notif;
    state.notificationsUnread = Number(notif.unread) || (notif.items || []).filter((x) => x.unread).length || 0;
  } else { state.ops.errors.notifications = (notif && notif.__error) || '加载失败'; }
  state.ops.loading = false;
  state.ops.fetchedAt = Date.now();
  updateBadge();
  if (state.view === 'ops') renderOps();
}
function renderOps() {
  const el = $('#view-ops');
  if (!el) return;
  const head = `<div class="page-head"><h1 class="page-title">运维消息</h1><div class="page-subtitle">太医事故、需要关注事项与既有通知；没有事项时保持安静。</div></div>`;
  const o = state.ops;
  if (o.loading && !o.incidents && !o.attention && !o.notifications) { el.innerHTML = `<div class="page-inner">${head}${loadingHtml('读取运维消息…')}</div>`; return; }
  const incs = (o.incidents && Array.isArray(o.incidents.incidents)) ? o.incidents.incidents : [];
  const atts = (o.attention && Array.isArray(o.attention.items)) ? o.attention.items : [];
  const notifs = (o.notifications && Array.isArray(o.notifications.items)) ? o.notifications.items : [];
  const errs = [];
  if (o.errors.incidents) errs.push(`太医事故：${o.errors.incidents}`);
  if (o.errors.attention) errs.push(`关注事项：${o.errors.attention}`);
  if (o.errors.notifications) errs.push(`通知：${o.errors.notifications}`);
  if (!incs.length && !atts.length && !notifs.length && !errs.length) {
    el.innerHTML = `<div class="page-inner">${head}${emptyStateHtml('没有需要处理的事项', '安静运行中；有新事故、告警或通知时会出现在这里。')}<div class="spacer-bottom"></div></div>`;
    return;
  }
  const errHtml = errs.length ? `<div class="warn-banner" style="margin-bottom:10px">${esc(errs.join('；'))}</div>` : '';
  const sections = [];
  if (atts.length) sections.push(`<div class="section-head" style="margin-top:16px"><h2 class="section-title">需要关注<span class="section-count">${atts.length}</span></h2><button type="button" class="link-btn" data-action="ops-read-all">全部已读</button></div><div class="group list">${atts.map(attentionCardHtml).join('')}</div>`);
  if (incs.length) sections.push(`<div class="section-head" style="margin-top:16px"><h2 class="section-title">太医事故<span class="section-count">${incs.length}</span></h2>${o.incidents && o.incidents.quiet ? '<span class="tag">安静</span>' : ''}</div><div class="group list">${incs.map(incidentCardHtml).join('')}</div>`);
  if (notifs.length) sections.push(`<div class="section-head" style="margin-top:16px"><h2 class="section-title">通知<span class="section-count">${notifs.length}</span></h2><button type="button" class="link-btn" data-action="ops-read-all">全部已读</button></div><div class="group list">${notifs.map(notificationCardHtml).join('')}</div>`);
  el.innerHTML = `<div class="page-inner">${head}${errHtml}${sections.join('')}
    <div class="note-line">来源：/api/ops/incidents + /api/attention + /api/notifications${o.fetchedAt ? ` · 采样 ${esc(clock(o.fetchedAt))}` : ''}。事故解决调用太医真实接口并需二次确认。</div>
    <div class="spacer-bottom"></div>
  </div>`;
}
async function markReadAttention(kind, id) {
  if (!id) return;
  const key = kind === 'incident' ? `inc:${id}` : `att:${id}`;
  markAttentionRead(key);
  if (state.view === 'ops') renderOps();
}
async function markSingleNotificationRead(id) {
  if (!id) return;
  try { await api('api/notifications/read', { method: 'POST', body: { ids: [String(id)] } }); } catch { /* ignore */ }
  const list = (state.ops.notifications && state.ops.notifications.items) || [];
  const item = list.find((x) => String(x.id) === String(id));
  if (item) item.unread = false;
  state.notificationsUnread = Math.max(0, (Number(state.notificationsUnread) || 0) - 1);
  updateBadge();
  if (state.view === 'ops') renderOps();
}
async function markAllOpsRead() {
  try { await api('api/notifications/read', { method: 'POST', body: { all: true } }); } catch { /* ignore */ }
  const notifs = (state.ops.notifications && state.ops.notifications.items) || [];
  for (const n of notifs) n.unread = false;
  state.notificationsUnread = 0;
  const atts = (state.ops.attention && state.ops.attention.items) || [];
  for (const a of atts) state.readAttention.add(`att:${a.id}`);
  const incs = (state.ops.incidents && state.ops.incidents.incidents) || [];
  for (const i of incs) state.readAttention.add(`inc:${i.id}`);
  saveList('nexus.readAttention', state.readAttention);
  updateBadge();
  if (state.view === 'ops') renderOps();
  toast('已全部标记为已读');
}
async function resolveIncident(id) {
  const inc = ((state.ops.incidents && state.ops.incidents.incidents) || []).find((x) => String(x.id) === String(id));
  const note = await modalPrompt({
    title: '标记事故已解决',
    message: `${inc ? (inc.title || inc.what_happened || id) : id}\n确认调用太医真实接口解决该事故？此操作需二次确认并写入审计。`,
    label: '处理备注 note', placeholder: '填写处理说明（必填）', confirmLabel: '确认解决', danger: true,
  });
  if (note === null) return;
  if (!note.trim()) { toast('请填写处理备注'); return; }
  try {
    const r = await withElevation(() => api(`api/ops/incidents/${encodeURIComponent(id)}/resolve`, { method: 'POST', body: { note: note.trim(), confirm: true } }));
    if (r === null) return;
    if (r.ok === false) { toast(r.error || r.detail || '解决失败'); return; }
    toast('已提交解决请求');
    await loadOpsCenter();
  } catch (e) { if (e.code !== 401) toast(e.message); }
}
function locateAttention(idx) {
  const item = ((state.attention && state.attention.items) || [])[idx];
  if (!item || !item.target) { toast('没有可定位的目标'); return; }
  navigateTarget(item.target);
}
function locateIncident(id) {
  const inc = ((state.ops.incidents && state.ops.incidents.incidents) || []).find((x) => String(x.id) === String(id));
  if (!inc) { toast('未找到事故'); return; }
  const rel = inc.related || {};
  if (rel.task) {
    const t = rel.task;
    if (typeof t === 'string') navigateTarget({ type: 'task', id: t });
    else navigateTarget({ type: 'task', id: t.id, agent: t.agent });
    return;
  }
  if (rel.project) navigateTarget({ type: 'project', id: typeof rel.project === 'string' ? rel.project : rel.project.id });
  else if (rel.device) navigateTarget({ type: 'device', id: typeof rel.device === 'string' ? rel.device : rel.device.id });
  else if (inc.target && inc.target.type && inc.target.type !== 'incident') navigateTarget(inc.target);
  else toast('该事故没有关联的设备 / 工程 / 任务目标');
}

/* ==========================================================================
   11. 设置
   ========================================================================== */
const PWA_VERSION = '0.4.0';
async function loadSettings(soft = false) {
  if (!soft) { state.settings.loading = true; if (state.view === 'settings') renderSettings(); }
  const reqs = [
    api('api/core/snapshot').catch((e) => ({ __error: e.message || '加载失败', __code: e.code })),
    api('api/security/status').catch((e) => ({ __error: e.message || '加载失败', __code: e.code })),
    api('api/dot/status').catch((e) => ({ __error: e.message || '加载失败' })),
    api('api/dsh-server/status').catch((e) => ({ __error: e.message || '加载失败' })),
    api('api/dsh-mac/status').catch((e) => ({ __error: e.message || '加载失败' })),
    api('api/codex/status').catch((e) => ({ __error: e.message || '加载失败' })),
  ];
  const [snap, sec, dot, dsh, mac, codex] = await Promise.all(reqs);
  state.settings.snapshot = snap && !snap.__error ? snap : null;
  state.settings.snapshotError = snap && snap.__error ? snap.__error : null;
  state.settings.security = sec && !sec.__error ? sec : null;
  state.settings.securityError = sec && sec.__error ? sec.__error : null;
  state.settings.statuses = {
    hermes: dot && !dot.__error ? { online: !!dot.online, detail: dot.error || (dot.online ? 'Hermes 在线' : 'Hermes 离线') } : { online: null, error: (dot && dot.__error) || '未获取到' },
    dsh: dsh && !dsh.__error ? { online: !!dsh.online, detail: dsh.version ? `v${dsh.version}` : '' } : { online: null, error: (dsh && dsh.__error) || '未获取到' },
    dshmac: mac && !mac.__error ? { online: !!mac.online, detail: mac.bridge && mac.bridge.ok ? '桥接正常' : '桥接异常' } : { online: null, error: (mac && mac.__error) || '未获取到' },
    codex: codex && !codex.__error ? { online: !!codex.online, detail: codex.version ? `v${codex.version}` : '' } : { online: null, error: (codex && codex.__error) || '未获取到' },
  };
  state.settings.loading = false;
  if (state.view === 'settings') renderSettings();
}
function renderSettings() {
  const el = $('#view-settings');
  if (!el) return;
  const s = state.settings;
  const snap = s.snapshot;
  const sec = s.security;
  const mode = state.themeMode || 'auto';
  const modeBtn = (m, label) => `<button type="button" class="${mode === m ? 'active' : ''}" data-action="set-theme" data-mode="${m}" aria-pressed="${mode === m}">${label}</button>`;
  const statusRow = (key, label) => {
    const st = s.statuses[key];
    if (!st) return `<div class="list-row"><div class="list-row-main"><div class="list-title">${esc(label)}</div></div><span class="tag">未获取到</span></div>`;
    const cls = st.online === true ? 'ok' : st.online === false ? 'muted' : 'muted';
    const text = st.online === true ? '在线' : st.online === false ? '离线' : NA;
    return `<div class="list-row"><div class="list-row-main"><div class="list-title">${esc(label)}</div>${st.detail || st.error ? `<div class="list-sub">${esc(st.detail || st.error)}</div>` : ''}</div>${pill(text, cls, st.online !== null)}</div>`;
  };
  const audit = sec && Array.isArray(sec.audit) ? sec.audit.slice(0, 8) : [];
  const auditHtml = audit.length ? audit.map((a) => `<div class="list-row"><div class="list-row-main"><div class="list-title">${esc(a.event || '事件')}</div>${a.detail ? `<div class="list-sub">${esc(a.detail)}</div>` : ''}</div><span class="task-time">${esc(timeAgo(a.ts))}${a.ip ? ` · ${esc(a.ip)}` : ''}</span></div>`).join('') : `<div class="block-note">${NA}</div>`;
  const elevated = state.elevatedRemaining > 0 ? `已解锁 · 剩余 ${Math.ceil(state.elevatedRemaining / 60)} 分钟` : '未解锁';
  const httpsText = sec ? (sec.https ? '是（HTTPS）' : '否（HTTP）') : NA;
  const version = (snap && snap.version) || PWA_VERSION;
  el.innerHTML = `<div class="page-inner">
    <div class="page-head"><h1 class="page-title">设置</h1><div class="page-subtitle">外观、服务状态、安全与账号。PWA 版本 v${esc(PWA_VERSION)}。</div></div>
    <div class="section-head"><span class="section-title">关于</span></div>
    <div class="kv-list">
      <div class="kv-row"><span class="k">应用</span><span class="v">天枢 Nexus · PWA 备用客户端</span></div>
      <div class="kv-row"><span class="k">版本</span><span class="v">${esc(version)}${snap && snap.version && snap.version !== PWA_VERSION ? ` · PWA ${esc(PWA_VERSION)}` : ''}</span></div>
      <div class="kv-row"><span class="k">服务时间</span><span class="v">${esc(snap && snap.server_time ? clock(snap.server_time) || snap.server_time : NA)}</span></div>
      <div class="kv-row"><span class="k">离线壳缓存</span><span class="v">nexus-shell-v4</span></div>
    </div>
    <div class="section-head" style="margin-top:18px"><span class="section-title">外观</span></div>
    <div class="segmented" role="group" aria-label="主题">${modeBtn('auto', '跟随系统')}${modeBtn('light', '浅色')}${modeBtn('dark', '深色')}</div>
    <div class="section-head" style="margin-top:18px"><span class="section-title">服务状态</span><span class="section-actions"><button type="button" class="link-btn" data-action="settings-refresh">刷新</button></span></div>
    ${s.snapshotError ? `<div class="note-line" style="margin-bottom:6px">统一快照不可读：${esc(s.snapshotError)}</div>` : ''}
    <div class="group list">${statusRow('hermes', 'Hermes')}${statusRow('dsh', 'DSH Server')}${statusRow('dshmac', 'DSH Mac')}${statusRow('codex', 'Codex')}</div>
    <div class="section-head" style="margin-top:18px"><span class="section-title">安全</span></div>
    ${s.securityError ? errorBannerHtml(`安全状态读取失败：${s.securityError}`) : ''}
    <div class="kv-list">
      <div class="kv-row"><span class="k">敏感操作授权</span><span class="v ${state.elevatedRemaining > 0 ? 'ok-text' : ''}">${esc(elevated)}</span></div>
      <div class="kv-row"><span class="k">HTTPS</span><span class="v">${esc(httpsText)}</span></div>
      <div class="kv-row"><span class="k">访问口令</span><span class="v">由服务端管理，本页不提供修改入口</span></div>
    </div>
    <div class="inline-actions">
      <button type="button" class="btn small" data-action="settings-unlock">解锁敏感操作</button>
      <button type="button" class="btn small danger" data-action="settings-revoke-all">撤销全部会话</button>
    </div>
    <div class="section-head" style="margin-top:14px"><span class="section-title">最近安全审计</span></div>
    <div class="group list">${auditHtml}</div>
    <div class="section-head" style="margin-top:18px"><span class="section-title">账号</span></div>
    <div class="group list"><button type="button" class="list-row" data-action="logout"><div class="list-row-main"><div class="list-title bad-text">退出登录</div><div class="list-sub">清除本机页面状态，需要口令重新进入</div></div><svg class="chevron" viewBox="0 0 24 24"><path d="m9 6 6 6-6 6"/></svg></button></div>
    <div class="spacer-bottom"></div>
  </div>`;
}

/* ==========================================================================
   12. 事件委托 / 视图路由 / 启动
   ========================================================================== */
function handleChatExtra() {
  const info = engineInfo(state.engine);
  if (info.kind === 'model') openProviderSettings(info.provider);
  else if (info.kind === 'dsh') openDshMoreSheet();
  else if (info.kind === 'dshmac') openDshMacInfo();
  else if (info.kind === 'codex') openCodexInfoSheet();
}
function renderView(view) {
  if (view === 'dot') loadDotView();
  else if (view === 'chat') ensureChatView();
  else if (view === 'tasks') loadTasksV2(false);
  else if (view === 'projects') loadProjectsV2(false);
  else if (view === 'devices') loadDevices(false, false);
  else if (view === 'ops') loadOpsCenter(false);
  else if (view === 'settings') loadSettings(false);
}

async function handleAction(action, target, ev) {
  const data = target.dataset;
  /* 通用：附件 / 发送 */
  if (action === 'attach') {
    state.attachContext = data.context === 'dot' ? 'dot' : 'chat';
    $('#attachInput')?.click();
    return;
  }
  if (action === 'send') { await handleSendAction(data.context === 'dot' ? 'dot' : 'chat'); return; }
  if (action === 'remove-attach') {
    const ctx = data.context === 'dot' ? 'dot' : 'chat';
    const chat = ctx === 'dot' ? state.dotChat : currentChat();
    chat.attach.splice(Number(data.idx), 1);
    renderAttachPreview(ctx);
    return;
  }
  if (action === 'preview-attachment') {
    await openAttachmentPreview(data.agent, data.sid, data.id, data.name || '', data.chat || '');
    return;
  }
  if (action === 'delete-attachment') {
    const ok = await modalConfirm({ title: '删除附件', message: '确认删除这个附件？删除后不可恢复。', confirmLabel: '删除', danger: true });
    if (!ok) return;
    await api(`api/agents/${encodeURIComponent(data.agent)}/sessions/${encodeURIComponent(data.sid)}/attachments/${encodeURIComponent(data.id)}`, { method: 'DELETE' });
    for (const chat of [state.dotChat, ...Object.values(state.chats)]) {
      for (const m of chat.messages || []) {
        if (m.attachments) m.attachments = m.attachments.filter((a) => String(a.id) !== String(data.id));
      }
    }
    closeSheet();
    if (state.view === 'dot') renderDotMessages();
    if (state.view === 'chat') renderChatMessages();
    toast('附件已删除');
    return;
  }
  if (action === 'copy-msg') {
    const chat = getChatByKey(data.chat);
    const m = (chat.messages || [])[Number(data.idx)];
    if (m) copyText(msgText(m));
    return;
  }
  if (action === 'copy-code') {
    const code = target.closest('.codeblock')?.querySelector('code')?.textContent || '';
    copyText(code);
    return;
  }
  if (action === 'copy-text-inline') { copyText(state.previewText || ''); return; }

  /* Dot */
  if (action === 'dot-sessions') { await openDotSessionsSheet(); return; }
  if (action === 'dot-new') {
    if (state.dotChat.streaming) { toast('正在生成中，完成后再新建'); return; }
    closeSheet();
    try { await createDotSession(); toast('已新建 Dot 会话'); renderDotChatHeader(); renderDotMessages(true); } catch (e) { if (e.code !== 401) toast(`新建 Dot 会话失败：${e.message}`); }
    return;
  }
  if (action === 'dot-switch-session') { await dotSwitchSession(data.sid); return; }
  if (action === 'dot-memory-toggle') {
    state.dot.memoryOpen = !state.dot.memoryOpen;
    if (state.dot.memoryOpen) {
      renderDotStatus();
      renderDotMemory();
      if (!state.dot.memory && !state.dot.loadingMemory) loadDotMemory();
    } else {
      renderDotStatus();
      renderDotMemory();
    }
    return;
  }
  if (action === 'dot-retry') { await Promise.allSettled([loadDotStatus(), loadDotBriefing()]); return; }
  if (action === 'dot-briefing-retry') { await loadDotBriefing(); return; }
  if (action === 'dot-memory-retry') { await loadDotMemory(); return; }
  if (action === 'dot-brief-target') {
    const it = ((state.dot.briefing && state.dot.briefing.items) || [])[Number(data.idx)];
    if (it) await navigateTarget(it.target);
    return;
  }
  if (action === 'go-ops') { closeSheet(); navigate('ops'); return; }

  /* 对话：引擎 / 供应商 */
  if (action === 'pick-engine') { await openEnginePicker(); return; }
  if (action === 'switch-engine') { await switchEngine(data.engine); return; }
  if (action === 'chat-sessions') { await openChatSessionsSheet(); return; }
  if (action === 'chat-new') { await newChatSession(); return; }
  if (action === 'chat-extra') { handleChatExtra(); return; }
  if (action === 'provider-settings') {
    const pid = data.pid || engineInfo(state.engine).provider || state.providerEdit || '';
    await openProviderSettings(pid);
    return;
  }
  if (action === 'provider-select') { state.providerEdit = data.pid; state.providerFormMode = 'edit'; renderProviderSettings(); return; }
  if (action === 'provider-add') { state.providerFormMode = 'new'; if ($('#sheet')?.classList.contains('hidden')) openSheet('供应商设置', '', { full: true }); renderProviderSettings(); return; }
  if (action === 'provider-cancel-new') { state.providerFormMode = 'edit'; renderProviderSettings(); return; }
  if (action === 'provider-save') { await providerAction('save', data.pid); return; }
  if (action === 'provider-test') { await providerAction('test', data.pid); return; }
  if (action === 'provider-sync') { await providerAction('sync', data.pid); return; }
  if (action === 'provider-delete') { await providerAction('delete', data.pid); return; }
  if (action === 'provider-clear-key') { await providerAction('clear-key', data.pid); return; }
  if (action === 'provider-create') { await providerAction('create'); return; }

  /* 会话列表操作 */
  if (action === 'switch-chat-session') { await switchChatSession(data.sid); return; }
  if (action === 'rename-model-session') {
    const chat = currentChat();
    const item = (chat.sessions || []).find((x) => x.id === data.sid);
    const next = await modalPrompt({ title: '重命名会话', label: '标题', value: item?.title || '未命名会话', confirmLabel: '保存' });
    if (next === null) return;
    const title = next.trim();
    if (!title) { toast('标题不能为空'); return; }
    await api(`api/chat/sessions/${encodeURIComponent(data.sid)}`, { method: 'PATCH', body: { title } });
    await refreshSessionsForChat(chat);
    if (chat.sessionId === data.sid) chat.session = { ...(chat.session || {}), title };
    renderChatHeader();
    if (!$('#sheet')?.classList.contains('hidden')) renderSessionsSheet();
    toast('已重命名');
    return;
  }
  if (action === 'delete-model-session') {
    const chat = currentChat();
    const item = (chat.sessions || []).find((x) => x.id === data.sid);
    const ok = await modalConfirm({ title: '删除会话', message: `确认删除会话「${item?.title || data.sid}」？消息记录将一并删除。`, confirmLabel: '删除', danger: true });
    if (!ok) return;
    if (chat.streaming && chat.sessionId === data.sid) { toast('该会话正在生成，请先停止'); return; }
    await api(`api/chat/sessions/${encodeURIComponent(data.sid)}`, { method: 'DELETE' });
    chat.sessions = (chat.sessions || []).filter((x) => x.id !== data.sid);
    if (chat.sessionId === data.sid) { chat.sessionId = null; chat.session = null; chat.messages = []; chat.loadedFor = null; chat.usage = null; }
    renderChatHeader(); renderChatMessages(true); renderComposerMeta();
    if (!$('#sheet')?.classList.contains('hidden')) renderSessionsSheet();
    toast('已删除会话');
    return;
  }
  if (action === 'rename-agent-session' || action === 'archive-agent-session' || action === 'unarchive-agent-session') {
    const chat = currentChat();
    const agent = engineAgent(chat);
    const sid = data.sid;
    if (action === 'rename-agent-session') {
      const item = (chat.sessions || []).find((x) => x.id === sid);
      const next = await modalPrompt({ title: '重命名会话（本地覆盖）', label: '标题', value: item?.title || '未命名会话', confirmLabel: '保存' });
      if (next === null) return;
      if (!next.trim()) { toast('标题不能为空'); return; }
      if (next.trim().length > 80) { toast('会话标题不能超过 80 字'); return; }
      const r = await api(`api/agents/${encodeURIComponent(agent)}/sessions/${encodeURIComponent(sid)}/overlay`, { method: 'PATCH', body: { title: next.trim() } });
      applyOverlayLocal(chat, sid, r.overlay);
      if (chat.sessionId === sid) chat.session = { ...(chat.session || {}), title: next.trim() };
      toast('已重命名');
    } else {
      const archived = action === 'archive-agent-session';
      const r = await api(`api/agents/${encodeURIComponent(agent)}/sessions/${encodeURIComponent(sid)}/overlay`, { method: 'PATCH', body: { archived } });
      applyOverlayLocal(chat, sid, r.overlay);
      toast(archived ? '已归档' : '已取消归档');
    }
    renderChatHeader();
    if (!$('#sheet')?.classList.contains('hidden')) renderSessionsSheet();
    return;
  }
  if (action === 'codex-open-session') { closeSheet(); await openEngineSession('codex', data.sid); return; }
  if (action === 'open-session-direct') {
    const agent = data.agent || 'hermes';
    const key = agent === 'dsh-mac' ? 'dshmac' : agent;
    closeSheet();
    await openEngineSession(key, data.id);
    return;
  }

  /* DSH Server */
  if (action === 'dsh-models') { await openDshModelsSheet(); return; }
  if (action === 'dsh-models-retry') { await openDshModelsSheet(); return; }
  if (action === 'dsh-config-save') { await saveDshModelsSheet(); return; }
  if (action === 'dsh-browse') { await openBrowser('dsh-server', {}); return; }
  if (action === 'dsh-new-browse' || action === 'dsh-new-workspaces') {
    if (!$('#sheet')?.classList.contains('hidden')) dshDraftFromInputs();
    await openBrowser('dsh-server', { pickDir: true, onPick: (p) => { state.dshDraft = { ...(state.dshDraft || { title: '', cwd: '' }), cwd: p }; state.browser.onPick = null; renderDshNewSessionSheet(); } });
    return;
  }
  if (action === 'dsh-new-create') { await createDshFromSheet(); return; }

  /* DSH Mac */
  if (action === 'dshmac-cwd') { await openDshMacCwdSheet(); return; }
  if (action === 'dshmac-set-cwd') { closeSheet(); const chat = currentChat(); chat.cwd = data.path || null; renderComposerMeta(); renderChatHeader(); toast('已设置工作目录'); return; }
  if (action === 'dshmac-clear-cwd') { closeSheet(); const chat = currentChat(); chat.cwd = null; renderComposerMeta(); renderChatHeader(); toast('已清空工作目录'); return; }
  if (action === 'dshmac-upload') {
    pickLocalFile(async (f) => {
      try {
        const b64 = await readAsBase64(f);
        const r = await api('api/dsh-mac/files/upload', { method: 'POST', body: { name: f.name || 'file', content_base64: b64 } });
        toast(`已上传到 ${r.path || '收件箱'}`);
      } catch (e) { if (e.code !== 401) toast(`上传失败：${e.message}`); }
    });
    return;
  }
  if (action === 'dshmac-task-open') { await openDshMacTaskDetail(data.id); return; }
  if (action === 'dshmac-cancel-task') {
    const ok = await modalConfirm({ title: '取消 Mac 任务', message: '确认取消该 Mac 任务？将终止对应进程组。', confirmLabel: '取消任务', danger: true });
    if (!ok) return;
    try { await api(`api/dsh-mac/tasks/${encodeURIComponent(data.id)}/cancel`, { method: 'POST', body: {} }); toast('已发送取消请求'); await openDshMacTaskDetail(data.id); } catch (e) { if (e.code !== 401) toast(e.message); }
    return;
  }

  /* 任务 */
  if (action === 'tasks-tab') { state.tasks.tab = data.tab || 'running'; renderTasks(); return; }
  if (action === 'tasks-refresh') { await loadTasksV2(false); return; }
  if (action === 'tasks-retry') { await loadTasksV2(false); return; }
  if (action === 'task-detail') { await openTaskDetail(data.agent, data.id); return; }
  if (action === 'task-detail-retry') { await loadTaskDetail(data.agent, data.id, false); return; }
  if (action === 'task-stop') { await stopTaskFor(data.agent, data.id, data.title || '任务'); return; }
  if (action === 'preview-task-item') {
    const td = state.schema.taskDetail && state.schema.taskDetail.data;
    const task = td && td.task;
    const list = task && Array.isArray(task[data.kind]) ? task[data.kind] : [];
    const item = list[Number(data.idx)];
    if (item) openTextPreview(item.name || '预览', item.text || '');
    return;
  }
  if (action === 'copy-task-item') {
    const td = state.schema.taskDetail && state.schema.taskDetail.data;
    const task = td && td.task;
    const list = task && Array.isArray(task[data.kind]) ? task[data.kind] : [];
    const item = list[Number(data.idx)];
    if (item) copyText(item.text || '');
    return;
  }

  /* 工程 */
  if (action === 'projects-refresh') { await loadProjectsV2(false); return; }
  if (action === 'projects-retry') { await loadProjectsV2(false); return; }
  if (action === 'project-detail') { await openProjectDetail(data.id); return; }
  if (action === 'project-detail-retry') { await openProjectDetail(data.id); return; }
  if (action === 'copy-path') { copyText(data.path || ''); return; }

  /* 设备 */
  if (action === 'devices-refresh') { await loadDevices(false, false); return; }
  if (action === 'device-open') { await openDeviceDetail(data.id); return; }
  if (action === 'device-refresh') {
    const id = data.id;
    try {
      const res = await api(devicePanelPath(id));
      state.devices.panels[id] = res;
      delete state.devices.errors[id];
    } catch (e) { if (e.code !== 401) state.devices.errors[id] = e.message; }
    renderDeviceDetail(id);
    return;
  }
  if (action === 'container-logs') { await openContainerLogs(data.name); return; }
  if (action === 'container-action-menu') { await openContainerActionMenu(data.name); return; }
  if (action === 'container-action-run') { await runContainerAction(data.name, data.act); return; }
  if (action === 'mac-upload') { pickLocalFile(macUploadFile); return; }
  if (action === 'mac-bridge-restart') { await runMacBridgeRestart(); return; }

  /* 文件浏览 */
  if (action === 'browse-source') {
    const source = data.source || '';
    const pick = data.pick === '1';
    const opts = { pickDir: pick, path: data.path || null };
    if (pick && source === 'dsh-mac') {
      opts.onPick = (p) => { state.browser.onPick = null; closeSheet(); const chat = currentChat(); chat.cwd = p; renderComposerMeta(); renderChatHeader(); toast('已设置工作目录'); };
    } else if (pick && source === 'dsh-server') {
      opts.onPick = (p) => { state.browser.onPick = null; state.dshDraft = { ...(state.dshDraft || { title: '', cwd: '' }), cwd: p }; renderDshNewSessionSheet(); };
    }
    await openBrowser(source, opts);
    return;
  }
  if (action === 'browser-back-dir') { state.browser.file = null; state.browser.error = null; renderBrowser(); return; }
  if (action === 'browser-goto') { await loadBrowserPath(data.path || '/'); return; }
  if (action === 'browser-up') {
    const b = state.browser;
    let parent = b.data && b.data.parent;
    if (!parent && b.path) {
      const p = String(b.path).replace(/\/+$/, '');
      const idx = p.lastIndexOf('/');
      parent = idx > 0 ? p.slice(0, idx) : '/';
    }
    if (parent) await loadBrowserPath(parent);
    return;
  }
  if (action === 'browser-go-path') {
    const p = valOf('browserPathInput');
    if (!p || !p.startsWith('/')) { toast('请输入以 / 开头的绝对路径'); return; }
    await loadBrowserPath(p);
    return;
  }
  if (action === 'browser-open-file') { await browserOpenFile(data.path || ''); return; }
  if (action === 'browser-pick') {
    const b = state.browser;
    if (!b.path) { toast('请先进入要选择的目录'); return; }
    const cb = b.onPick;
    b.onPick = null;
    if (cb) cb(b.path); else closeSheet();
    return;
  }

  /* 运维消息 */
  if (action === 'ops-mark-read') {
    if (data.kind === 'incident') await markReadAttention('incident', data.id);
    else await markReadAttention('attention', data.id);
    return;
  }
  if (action === 'ops-locate-attention') { locateAttention(Number(data.idx)); return; }
  if (action === 'ops-locate-incident') { locateIncident(data.id); return; }
  if (action === 'ops-resolve') { await resolveIncident(data.id); return; }
  if (action === 'ops-read-all') { await markAllOpsRead(); return; }
  if (action === 'notif-open') {
    const n = ((state.ops.notifications && state.ops.notifications.items) || []).find((x) => String(x.id) === String(data.id));
    if (n) await handleNotificationOpen(n);
    return;
  }

  /* 设置 */
  if (action === 'set-theme') { applyTheme(data.mode || 'auto'); renderSettings(); return; }
  if (action === 'settings-refresh') { await Promise.allSettled([loadSettings(false), refreshUnread()]); return; }
  if (action === 'settings-unlock') {
    const pw = await modalPrompt({ title: '解锁敏感操作', label: '访问口令', type: 'password', message: '解锁后 10 分钟内可执行设备动作与事故解决。', confirmLabel: '解锁' });
    if (pw === null) return;
    if (!pw) { toast('请输入口令'); return; }
    try {
      const r = await api('api/security/unlock', { method: 'POST', body: { password: pw } });
      state.elevatedRemaining = Number(r.elevated_remaining) || 600;
      toast('已解锁 10 分钟');
      renderSettings();
    } catch (e) { if (e.code !== 401) toast(e.message); }
    return;
  }
  if (action === 'settings-revoke-all') {
    const pw = await modalPrompt({ title: '撤销全部会话', label: '访问口令', type: 'password', message: '将轮换服务端会话签名密钥并撤销全部历史会话（包括当前设备），之后需重新登录。', confirmLabel: '撤销全部', danger: true });
    if (pw === null) return;
    if (!pw) { toast('请输入口令'); return; }
    try {
      await api('api/security/revoke-all', { method: 'POST', body: { password: pw } });
      resetDataState();
      closeSheet();
      showLogin();
      const err = $('#loginErr');
      if (err) err.textContent = '全部会话已撤销，请重新登录';
    } catch (e) { if (e.code !== 401) toast(e.message); }
    return;
  }
  if (action === 'logout') { await doLogout(); return; }
}

function bind() {
  document.addEventListener('click', async (ev) => {
    const target = ev.target.closest('[data-action]');
    if (!target) return;
    try {
      await handleAction(target.dataset.action, target, ev);
    } catch (e) {
      if (e && e.code !== 401) toast((e && e.message) || '操作失败');
    }
  });
  document.addEventListener('change', async (ev) => {
    const t = ev.target;
    if (!t || !t.id) return;
    try {
      if (t.id === 'modelSelect') {
        const chat = currentChat();
        const model = t.value;
        if (!model) return;
        chat.model = model;
        const info = engineInfo(chat.key);
        if (info.provider) state.modelPref[info.provider] = model;
        if (chat.sessionId) {
          try {
            const r = await api(`api/chat/sessions/${encodeURIComponent(chat.sessionId)}`, { method: 'PATCH', body: { model } });
            if (r.session) chat.session = { ...(chat.session || {}), ...r.session };
            const item = (chat.sessions || []).find((x) => x.id === chat.sessionId);
            if (item) item.model = model;
            toast(`已切换模型：${model}`);
          } catch (e) { if (e.code !== 401) toast(e.message); }
        }
        renderChatHeader(); renderComposerMeta();
      } else if (t.id === 'dshModelSelect') {
        await handleDshModelSelect(t.value);
      } else if (t.id === 'sessionShowArchived') {
        state.sessionsSheet.showArchived = !!t.checked;
        renderSessionsSheet();
      }
    } catch (e) { if (e && e.code !== 401) toast((e && e.message) || '操作失败'); }
  });
  document.addEventListener('input', (ev) => {
    const t = ev.target;
    if (!t || !t.id) return;
    if (t.id === 'chatInput') {
      autoGrowTextarea(t);
      safeSet('nexus.draft.' + state.engine, t.value);
    } else if (t.id === 'dotInput') {
      autoGrowTextarea(t);
      safeSet('nexus.draft.dot', t.value);
    } else if (t.id === 'sessionSearch') {
      state.sessionsSheet.query = t.value;
      const pos = t.selectionStart;
      renderSessionsSheet();
      const inp = $('#sessionSearch');
      if (inp) { try { inp.focus(); inp.setSelectionRange(pos, pos); } catch { /* ignore */ } }
    } else if (t.id === 'dotMemorySearch') {
      state.dot.memoryQuery = t.value;
      renderDotMemoryList();
    } else if (t.id === 'projectSearch') {
      state.projects.query = t.value;
      renderProjectList();
    }
  });
  document.addEventListener('submit', async (ev) => {
    if (ev.target && ev.target.id === 'loginForm') {
      ev.preventDefault();
      doLogin();
    } else if (ev.target && ev.target.id === 'modalForm') {
      ev.preventDefault();
      const hasInput = state.modal.hasInput;
      const value = hasInput ? ($('#modalInput')?.value ?? '') : true;
      closeModal(value);
    }
  });
  document.addEventListener('keydown', (ev) => {
    if (ev.key === 'Escape') {
      if (!$('#modal')?.classList.contains('hidden')) { ev.preventDefault(); closeModal(null); return; }
      if (!$('#sheet')?.classList.contains('hidden')) { ev.preventDefault(); closeSheet(); return; }
      return;
    }
    const t = ev.target;
    if (!t || t.tagName !== 'TEXTAREA') return;
    if (ev.key === 'Enter' && !ev.shiftKey && !ev.isComposing && ev.keyCode !== 229) {
      if (t.id === 'chatInput') { ev.preventDefault(); handleSendAction('chat'); }
      else if (t.id === 'dotInput') { ev.preventDefault(); handleSendAction('dot'); }
    }
  });
  $('#btnTheme')?.addEventListener('click', toggleTheme);
  $('#btnMessages')?.addEventListener('click', () => { closeSheet(); navigate('ops'); });
  $('#btnSettings')?.addEventListener('click', () => { closeSheet(); navigate('settings'); });
  $('#btnBack')?.addEventListener('click', goBack);
  $('#sheetClose')?.addEventListener('click', closeSheet);
  $('#sheetBackdrop')?.addEventListener('click', closeSheet);
  $('#modalCancel')?.addEventListener('click', () => closeModal(null));
  $('#modalBackdrop')?.addEventListener('click', () => closeModal(null));
  $$('.tab').forEach((t) => t.addEventListener('click', () => { closeSheet(); navigate(t.dataset.view); }));
  const attachInput = $('#attachInput');
  attachInput?.addEventListener('change', async (ev) => {
    const f = ev.target.files && ev.target.files[0];
    ev.target.value = '';
    if (!f) return;
    try { await attachFile(state.attachContext === 'dot' ? 'dot' : 'chat', f); } catch (e) { toast(e.message || '附件读取失败'); }
  });
  document.addEventListener('visibilitychange', () => {
    if (!document.hidden && $('#app') && !$('#app').classList.contains('hidden')) {
      refreshCurrentViewSoft();
      if (!state.events.source) connectEvents();
    }
  });
  window.addEventListener('popstate', handleRoute);
  window.addEventListener('hashchange', handleRoute);
}

let _booted = false;
async function enterApp() {
  $('#login')?.classList.add('hidden');
  $('#app')?.classList.remove('hidden');
  const initial = parseHashView();
  if (!/^#\/[a-z]+/.test(location.hash)) {
    try { history.replaceState({ nexusView: initial }, '', `${location.pathname}${location.search}#/${initial}`); } catch { /* ignore */ }
  }
  state.lastTab = TABS.includes(initial) ? initial : 'dot';
  updateBadge();
  startRealtime();
  await refreshUnread().catch(() => {});
  setView(initial);
  if (String(state.engine).startsWith('model:')) ensureProviders().catch(() => {});
}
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
    if (me.authenticated) {
      state.csrf = me.csrf || null;
      state.elevatedRemaining = Number(me.elevated_remaining) || 0;
      await enterApp();
    } else showLogin();
  } catch { showLogin(); }
}
document.addEventListener('DOMContentLoaded', boot);
if (document.readyState !== 'loading') setTimeout(boot, 0);
