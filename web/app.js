'use strict';
const API = '/api/crunchco/v1', SC = API + '/sco';  // SCO reads go through our read-only pass-through
const $ = (s) => document.querySelector(s);
const r1 = (n) => (Math.round(n * 10) / 10).toFixed(1);

// DOM helpers: text always goes through textContent (API data is never parsed as HTML)
function h(tag, attrs, ...kids) {
  const e = document.createElement(tag);
  for (const [k, v] of Object.entries(attrs || {})) {
    if (v == null || v === false) continue;
    if (k.startsWith('on')) e.addEventListener(k.slice(2), v);
    else if (k === 'class') e.className = v;
    else if (k === 'style') e.style.cssText = v;
    else e.setAttribute(k, v === true ? '' : v);
  }
  for (const c of kids.flat()) if (c != null && c !== false) e.append(c instanceof Node ? c : String(c));
  return e;
}
const NS = 'http://www.w3.org/2000/svg';
function s(tag, attrs, ...kids) {
  const e = document.createElementNS(NS, tag);
  for (const [k, v] of Object.entries(attrs || {})) if (v != null) e.setAttribute(k, v);
  for (const c of kids.flat()) if (c != null) e.append(c instanceof Node ? c : String(c));
  return e;
}
const icon = (d, size = 16) => s('svg', { width: size, height: size, viewBox: '0 0 24 24', fill: 'none', stroke: '#fff', 'stroke-width': 2, 'stroke-linecap': 'round', 'aria-hidden': 'true' }, s('path', { d }));
const I = {
  grid: 'M3 3h7v7H3zM14 3h7v7h-7zM3 14h7v7H3zM14 14h7v7h-7z', truck: 'M1 4h13v11H1zM14 8h4l3 3v4h-7M5 19a2 2 0 1 0 0-.1M17 19a2 2 0 1 0 0-.1',
  clock: 'M12 7v5l3 2M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18', drop: 'M12 3s6 7 6 11a6 6 0 0 1-12 0c0-4 6-11 6-11z', bell: 'M6 8a6 6 0 1 1 12 0c0 7 3 8 3 8H3s3-1 3-8M10 20a2 2 0 0 0 4 0',
  box: 'M3 7l9-4 9 4v10l-9 4-9-4zM3 7l9 4 9-4M12 11v10', home: 'M3 21V9l9-6 9 6v12M9 21v-6h6v6'
};
const css = (v) => getComputedStyle(document.documentElement).getPropertyValue(v).trim();

// ---- auth: the page is public (static files) but shows only the sign-in screen until the credentials are accepted; every API needs Basic auth ----
const authHeaders = () => { const c = sessionStorage.getItem('cc-auth'); return c ? { Authorization: 'Basic ' + c } : {}; };
let timer = null, pingTimer = null;
function showGate(msg) {
  clearInterval(timer); clearInterval(pingTimer); timer = pingTimer = null;
  $('#app').hidden = true; $('#gate').hidden = false; userMenu(false); $('#reset-dlg').close(); $('#act-dlg').close();
  const e = $('#login-error'); e.hidden = !msg; e.textContent = msg || ''; delete e.dataset.w;
  $('#login-btn').disabled = false;
  renderGate(); fillDemo();
  (SV.s?.demo ? $('#login-btn') : $('#login-user')).focus();
}
function signOut(msg) { sessionStorage.removeItem('cc-auth'); showGate(reloading() ? null : msg); }
async function enter() { // credential check only (one light call), then the dashboard
  let res;
  try { res = await fetch(API + '/humidity/status', { headers: { Accept: 'application/json', ...authHeaders() }, credentials: 'omit' }); }
  catch (e) { return showGate('Could not reach the server: ' + e.message); }
  if (res.status === 401) return signOut(sessionStorage.getItem('cc-auth') && !reloading() ? 'Wrong user or password.' : null);
  if (!res.ok) return showGate('The server answered HTTP ' + res.status + '.');
  $('#gate').hidden = true; $('#app').hidden = false; $('#login-error').hidden = true;
  markNav('today'); // the page opens at the top; scrolling takes over from here
  refresh(); timer = setInterval(refresh, 10000);
  $('#user-name').textContent = atob(sessionStorage.getItem('cc-auth')).split(':')[0];
  ping(); pingTimer = setInterval(ping, 30000); renderServer(); renderReset();
}
async function get(url) {
  const nc = (url.includes('?') ? '&' : '?') + 'nocache=' + Math.random().toString(36).slice(2); // bypass any cache
  const res = await fetch(url + nc, { headers: { Accept: 'application/json', ...authHeaders() }, credentials: 'omit' });
  if (res.status === 401) { signOut('Your session is no longer valid. Sign in again.'); throw Object.assign(new Error('401 unauthorized'), { status: 401 }); }
  if (!res.ok) throw Object.assign(new Error(url + ' -> HTTP ' + res.status), { status: res.status });
  return res.json();
}
$('#login').addEventListener('submit', (e) => {
  e.preventDefault();
  $('#login-btn').disabled = true;
  sessionStorage.setItem('cc-auth', btoa($('#login-user').value + ':' + $('#login-pass').value));
  $('#login-pass').value = '';
  enter();
});
$('#signout').addEventListener('click', () => signOut(null));

// ---- state (warehouse kept in the URL so reload and links keep the view) ----
const st = { pending: {}, pick: {}, notice: '', wh: new URLSearchParams(location.search).get('wh') || 'ALL', zone: null, win: 30, open: false, q: '', tq: '', country: 'ALL', sort: 'urgency', dir: -1, allWh: false, allLots: false, ship: null, view: null, allTransit: false };
const D = { opts: {}, whs: [], status: [], issues: [], lots: [], ship: {}, defs: {}, readings: {}, summary: null, sup: [], net: null, brief: null, kpis: null, transit: [], err: {} };
function setState(patch, refetch) {
  Object.assign(st, patch);
  if ('wh' in patch) {
    const u = new URL(location.href);
    if (st.wh === 'ALL') u.searchParams.delete('wh'); else u.searchParams.set('wh', st.wh);
    history.replaceState(null, '', u);
  }
  if (refetch) load().then(render); else render();
}

// ---- data ----
const settle = (p) => p.then((v) => [v, null], (e) => [null, e]);
const whQuery = () => st.wh === 'ALL' ? '' : '?warehouse=' + encodeURIComponent(st.wh);
async function loadBrief() { // the Today card, with SCO's options for its issues
  const wh = st.wh, [brief, e] = await settle(get(API + '/brief' + whQuery()));
  if (st.wh !== wh) return; // another warehouse was picked meanwhile: its own call fills the card
  D.err.brief = e;
  if (brief) { D.brief = brief; D.opts = brief.options; }
}
const PARTS = { warehouses: 'whs', forecast: 'fc', suppliers: 'sup', ships: 'ship' }; // part of /page -> key in D, where they differ
async function loadPage() { // everything else
  const wh = st.wh, [page, e] = await settle(get(API + '/page' + whQuery()));
  if (st.wh !== wh) return;
  if (e?.status === 404 && !all()) { setState({ wh: 'ALL' }); return load(); } // the link names a warehouse that does not exist
  for (const k of ['warehouses', 'status', 'readings', 'forecast', 'issues', 'ships', 'lots', 'summary', 'suppliers', 'net', 'defs', 'kpis', 'transit']) {
    const key = PARTS[k] || k;
    D.err[key] = e || (page.errors[k] ? new Error(page.errors[k]) : null);
    if (page?.[k]) D[key] = page[k];
  }
  if (page?.tracking && !st.simBusy && !(D.tracking?.now > page.tracking.now)) { D.tracking = page.tracking; D.trackAt = Date.now(); st.simErr = ''; } // not an answer older than the speed just chosen
}
const load = () => Promise.all([loadBrief(), loadPage()]);
let busy = false, ready = false; // ready: everything was loaded once
async function refresh() {
  if (busy || $('#app').hidden || reloading() || (ready && document.hidden)) return; busy = true;
  try {
    const brief = loadBrief();
    if (!ready && all()) brief.then(render); // first load: the Today card does not wait for the rest
    await Promise.all([brief, loadPage()]); ready = true;
    // the sections are drawn again: a keyboard user keeps the focus on the same control
    const f = document.activeElement, box = f.closest('main section, main .card'), ctl = () => [...box.querySelectorAll('button, input, a')], i = box ? ctl().indexOf(f) : -1;
    render();
    if (i >= 0 && !f.isConnected && ctl()[i]?.textContent === f.textContent) ctl()[i].focus({ preventScroll: true });
    const bad = Object.values(D.err).some(Boolean);
    $('#live-dot').classList.toggle('off', bad); $('#live-say').textContent = bad ? 'not live: some data could not be loaded' : 'live';
    if (!bad) $('#updated').textContent = new Date().toLocaleString();
  } finally { busy = false; followRounds(); }
}

// ---- actions: close an SCO issue from the page, after a question in #act-dlg ----
const MON = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
const dMon = (iso) => (iso ? parseInt(iso.slice(8, 10), 10) + ' ' + MON[parseInt(iso.slice(5, 7), 10) - 1] : '');
// a lot is named by its real lot number; official data has none (lotNumber = uid), so by best-before day
const realLot = (l) => (l.lotNumber && l.lotNumber !== l.inventoryId ? l.lotNumber : '');
const lotCell = (l) => realLot(l) || 'best before ' + dMon(l.expirationDate);
const lotName = (l) => realLot(l) ? l.productName + ' lot ' + realLot(l) : l.productName + ' - best before ' + dMon(l.expirationDate) + ' - ' + n0(l.quantity) + ' pcs';
// the option that goes to SCO with the close: the one picked on the card, else the recommended one; null when SCO is not waiting for a choice
function chosen(id) {
  const an = D.opts[id];
  if (!an || an.analysisStatus !== 'workflow') return null;
  return an.options.find((o) => o.number === st.pick[id]) || an.options.find((o) => o.recommended) || null;
}
function closeBody(a) {
  const o = chosen(a.issueId);
  return JSON.stringify(o ? { note: (a.note + ' (option ' + o.number + ': ' + o.name + ')').slice(0, 200), option: o.number } : { note: a.note });
}
let noticeTimer = 0;
// the page answers at once: the action moves to "Done" as "saving", and comes back with the error if SCO refuses (SCO takes up to 10 s to close an issue)
async function closeIssue(a, body) {
  st.pending[a.issueId] = a; st.notice = ''; st.failed = false; clearTimeout(noticeTimer); render(); $('#done').focus({ preventScroll: true });
  try {
    const res = await fetch(API + '/issues/' + encodeURIComponent(a.issueId) + '/close', { method: 'POST', credentials: 'omit',
      headers: { 'Content-Type': 'application/json', Accept: 'application/json', ...authHeaders() }, body });
    if (res.status === 401) { signOut('Your session is no longer valid. Sign in again.'); return; }
    const j = await res.json().catch(() => ({}));
    if (res.ok) D.brief.done = [{ issueId: a.issueId, note: a.note, user: 'you', at: new Date().toISOString().slice(0, 16).replace('T', ' '), order: j.order }, ...(D.brief.done || [])]; // until the next refresh brings SCO's own
    else { st.failed = true; st.notice = (res.status === 409 ? 'SCO did not accept it, the issue may be closed already: ' : 'Could not close the issue: ') + a.note + ' (' + (j.error || 'HTTP ' + res.status) + ')'; }
  } catch (e) { st.failed = true; st.notice = 'Could not close the issue: ' + a.note + ' (' + e.message + ')'; }
  // the refresh that brings the next card: wait for one already running, its answer may be older than this close
  while (busy) await new Promise((r) => setTimeout(r, 100));
  await refresh();
  delete st.pending[a.issueId];
  if (!st.notice && !Object.keys(st.pending).length) { st.notice = '\u2713 Saved in SCO'; noticeTimer = setTimeout(() => { st.notice = ''; render(); }, 4000); } // an error stays until the next action
  render();
}
// takes a decision back: SCO opens the same issue again, so its card returns
async function undoIssue(x) {
  st.undoing = x.issueId; st.notice = ''; st.failed = false; clearTimeout(noticeTimer); render(); $('#done').focus({ preventScroll: true });
  try {
    const res = await fetch(API + '/issues/' + encodeURIComponent(x.issueId) + '/reopen', { method: 'POST', credentials: 'omit', headers: { Accept: 'application/json', ...authHeaders() } });
    if (res.status === 401) { st.undoing = ''; signOut('Your session is no longer valid. Sign in again.'); return; }
    const j = await res.json().catch(() => ({}));
    if (res.ok) delete st.pick[x.issueId];
    else { st.failed = true; st.notice = 'Could not undo: ' + x.note + ' (' + (j.error || 'HTTP ' + res.status) + ')'; }
  } catch (e) { st.failed = true; st.notice = 'Could not undo: ' + x.note + ' (' + e.message + ')'; }
  while (busy) await new Promise((r) => setTimeout(r, 100));
  await refresh();
  st.undoing = '';
  if (!st.notice) { st.notice = '\u2713 Open again in SCO. New options take a few minutes'; noticeTimer = setTimeout(() => { st.notice = ''; render(); }, 6000); }
  render();
}
const actionBtn = (a) => h('button', { type: 'button', class: 'btn act', 'data-issue': a.issueId, disabled: reloading(), onclick: (e) => askClose(a, e) }, a.label);
// the question before an issue is closed. It opens with Yes under the pointer, so the mouse does not have to move; from the keyboard it opens in the middle with the focus on Yes
let asked = null;
function askClose(a, e) {
  const o = a.label === 'Unload' ? null : chosen(a.issueId);
  const what = o ? o.name[0].toLowerCase() + o.name.slice(1) : a.label.toLowerCase();
  asked = { a, body: closeBody(a), at: performance.now() }; // what is sent is what was shown, even if a refresh changes the options meanwhile
  $('#act-title').textContent = (a.target ? a.target + ': ' + what : o ? o.name : a.note) + '?';
  $('#act-why').textContent = o ? o.description.split(' Days and cost from SCO')[0] : ''; $('#act-why').hidden = !o;
  $('#act-what').textContent = o?.order ? 'This creates the purchase order in SCO and closes the issue. Nothing is sent to the supplier.' : 'SCO records it and closes the issue.';
  openAsk(e, o?.order ? 'Yes, create it' : 'Yes');
}
function askUndo(x, e) {
  asked = { a: x, undo: true, at: performance.now() };
  $('#act-title').textContent = 'Undo: ' + x.note + '?';
  $('#act-why').hidden = true;
  $('#act-what').textContent = (x.order ? 'This deletes the purchase order from SCO and opens the issue again.' : 'SCO opens the issue again.') + ' The undo stays on record.';
  openAsk(e, 'Yes, undo');
}
function openAsk(e, label) {
  const d = $('#act-dlg'), yes = $('#act-yes');
  yes.textContent = label;
  d.style.margin = ''; d.style.left = d.style.top = ''; d.classList.remove('flip');
  d.showModal();
  if (!e.detail || innerWidth <= 640) return; // keyboard, or the sheet at the bottom of a phone
  d.classList.toggle('flip', e.clientY < d.offsetHeight); // no room above the pointer: the buttons go first
  const b = d.getBoundingClientRect(), y = yes.getBoundingClientRect(), fit = (v, size, max) => Math.max(8, Math.min(v, max - size - 8));
  d.style.margin = '0';
  d.style.left = fit(e.clientX - (y.x - b.x) - y.width / 2, b.width, document.documentElement.clientWidth) + 'px';
  d.style.top = fit(e.clientY - (y.y - b.y) - y.height / 2, b.height, innerHeight) + 'px';
}
$('#act-no').addEventListener('click', () => $('#act-dlg').close());
$('#act-yes').addEventListener('click', () => {
  if (performance.now() - asked.at < 400) return; // the second half of a double click on the card's button is not an answer
  $('#act-dlg').close();
  if (asked.undo) undoIssue(asked.a); else closeIssue(asked.a, asked.body);
});
$('#act-dlg').addEventListener('close', () => { if (document.activeElement === document.body) document.querySelector('[data-issue="' + CSS.escape(asked.a.issueId) + '"]')?.focus({ preventScroll: true }); }); // a refresh may have replaced the button

// ---- public demo: the server's state (state.json, no login) and "Reset demo data" ----
// The Loader writes state.json while it reloads the data; the file is absent on a normal install and everything here stays out of the way.
const SV = { s: null, soon: 0, fresh: 0, others: 0, msg: '', asked: 0 };
const reloading = () => SV.s?.phase === 'data';
const STEPS = 7;
const uuid = () => ([1e7] + -1e3 + -4e3 + -8e3 + -1e11).replace(/[018]/g, (c) => (c ^ crypto.getRandomValues(new Uint8Array(1))[0] & 15 >> c / 4).toString(16));
// a duplicated tab copies sessionStorage, so the id is claimed with a Web Lock (held while the tab lives): a taken id means a new one
let tabId = sessionStorage.getItem('cc-tab') || uuid();
const tabReady = (async () => {
  for (; navigator.locks;) {
    if (await new Promise((res) => navigator.locks.request('cc-tab-' + tabId, { ifAvailable: true }, (l) => { res(!!l); return l ? new Promise(() => {}) : null; }))) break;
    tabId = uuid();
  }
  sessionStorage.setItem('cc-tab', tabId);
})();
async function demoPost(path, more) {
  await tabReady;
  return fetch(API + path, { method: 'POST', credentials: 'omit', headers: { 'Content-Type': 'application/json', Accept: 'application/json', ...authHeaders() }, body: JSON.stringify({ tab: tabId, ...more }) });
}
async function ping() { // only a tab in sight counts as present: a forgotten one must not stop a reset
  if (document.hidden || $('#app').hidden || !SV.s?.canReset) return;
  try {
    const res = await demoPost('/demo/presence');
    if (res.status === 401) return signOut('Your session is no longer valid. Sign in again.');
    if (res.ok) { SV.others = (await res.json()).others; renderReset(); }
  } catch (e) { /* the next ping tries again */ }
}
document.addEventListener('visibilitychange', () => { if (!document.hidden) { ping(); refresh(); } });
async function doReset() {
  const force = $('#reset-force').checked;
  SV.msg = '';
  try {
    const res = await demoPost('/demo/reset', { force });
    if (res.status === 401) return signOut('Your session is no longer valid. Sign in again.');
    if (res.status !== 202) { const j = await res.json().catch(() => ({})); SV.msg = j.error || 'The reset was not accepted (HTTP ' + res.status + ').'; if (j.others != null) SV.others = j.others; }
    else { // say so at once: the card turns to "Reset requested" without waiting for the server's next state
      $('#reset-force').checked = false;
      SV.asked = Date.now(); applyState({ ...SV.s, phase: 'starting', step: 'Reset requested', n: 0 }); pollNow();
      return true;
    }
  } catch (e) { SV.msg = 'Could not ask for the reset: ' + e.message; }
  renderReset();
}
function renderReset() {
  const s = SV.s, o = SV.others, busy = !!s && ['starting', 'data'].includes(s.phase), blocked = o > 0 || !!SV.msg;
  $('#demo-reset').hidden = !s?.canReset;
  $('#reset-force-box').hidden = busy || !blocked; if (!blocked) $('#reset-force').checked = false;
  $('#reset-btn').disabled = busy || (blocked && !$('#reset-force').checked);
  const note = busy ? 'A reset is in progress.' : SV.msg || (o ? othersText() : '');
  if ($('#reset-note').textContent !== note) $('#reset-note').textContent = note;
}
const othersText = () => SV.others + ' other ' + (SV.others === 1 ? 'person is' : 'people are') + ' using the demo.';
function userMenu(open) { $('#user-menu').hidden = !open; $('#user-btn').setAttribute('aria-expanded', String(open)); }
$('#user-btn').addEventListener('click', () => userMenu($('#user-menu').hidden));
document.addEventListener('click', (e) => { if (!e.target.closest('.user, #reset-dlg')) userMenu(false); });
$('.user').addEventListener('keydown', (e) => { if (e.key === 'Escape' && !$('#user-menu').hidden) { userMenu(false); $('#user-btn').focus(); } });
$('#reset-force').addEventListener('change', renderReset);
$('#reset-btn').addEventListener('click', () => {
  $('#reset-who').hidden = !SV.others; $('#reset-who').textContent = othersText() + ' They will lose what they are doing.';
  resetDialog(false); $('#reset-yes').disabled = false; $('#reset-yes').textContent = 'Yes, reset';
  $('#reset-dlg').showModal();
});
function resetDialog(accepted) { $('#reset-ask').hidden = accepted; $('#reset-ok').hidden = !accepted; $('#reset-title').textContent = accepted ? '\u2713 Reset accepted' : 'Reset the demo data?'; }
for (const b of ['#reset-no', '#reset-close']) $(b).addEventListener('click', () => $('#reset-dlg').close());
$('#reset-yes').addEventListener('click', async () => {
  $('#reset-yes').disabled = true; $('#reset-yes').textContent = 'Sending...';
  if (!await doReset()) return $('#reset-dlg').close();  // refused: the menu, still open, says why
  resetDialog(true); userMenu(false); $('#reset-close').focus();
});
function renderGate() {
  const s = SV.s, wait = reloading();
  $('#gate-wait').hidden = !wait; $('#login-fields').hidden = wait;
  if (wait) { $('#gate-step').textContent = s.step + ' (' + s.n + ' of ' + STEPS + ')'; $('#gate-bar').value = Math.max(0, s.n - 1); }
  const e = $('#login-error');
  if (wait) e.hidden = true;
  else if (s?.phase === 'failed' && e.hidden) { e.hidden = false; e.textContent = 'The last data reset failed: the data may be incomplete.'; e.dataset.w = 1; }
  else if (s?.phase !== 'failed' && e.dataset.w) { e.hidden = true; delete e.dataset.w; }
}
// the demo account, when the fields are empty (on the page, after Sign out, and when a data reset ends); never over what someone typed
function fillDemo() {
  if (!SV.s?.demo) return;
  for (const [i, v] of [['#login-user', 'sam'], ['#login-pass', 'sam']]) if (!$(i).value) $(i).value = v;
}
const SRV = { starting: ['Reset requested', 'The data reload starts in a moment (up to a minute).'], data: ['Data reset in progress', 'The last data stays on screen and refreshing is paused. Actions are off until it is done.'],
  options: ['Preparing the options', 'You can look around: cards get their options one by one.'], ready: ['Demo data is fresh', ''], failed: ['The data reset failed', 'The data may be incomplete. You can reset again now.'] };
function renderServer() {
  const s = SV.s, box = $('#server'), show = !!s && !$('#app').hidden && (s.phase !== 'ready' ? !!SRV[s.phase] : Date.now() < SV.fresh);
  box.hidden = !show; if (!show) return;
  const [title, hint] = SRV[s.phase], total = s.phase === 'options' && s.of;
  box.className = 'card srv-' + s.phase;
  $('#srv-title').textContent = title;
  $('#srv-text').textContent = s.phase === 'data' ? s.step + ' (' + s.n + ' of ' + STEPS + ')' : total ? 'Options ready: ' + s.n + ' of ' + s.of : s.phase === 'failed' && s.stuck ? 'The server stopped answering.' : '';
  $('#srv-text').hidden = !$('#srv-text').textContent;
  const bar = $('#srv-bar'); bar.hidden = !['starting', 'data', 'options'].includes(s.phase) || (s.phase === 'options' && !total);
  bar.max = total ? s.of : STEPS; bar.value = total ? s.n : s.phase === 'data' ? Math.max(0, s.n - 1) : 0;
  $('#srv-hint').textContent = hint; $('#srv-hint').hidden = !hint;
}
function applyState(next) {
  const prev = SV.s?.phase, now = next?.phase, wasBlocked = reloading();
  SV.s = next;
  if (now && now !== prev) {
    $('#srv-say').textContent = now === 'ready' && !prev ? '' : (SRV[now] || [''])[0];
    if (now === 'ready' && prev) { SV.fresh = Date.now() + 8000; setTimeout(renderServer, 8100); }
  }
  if (prev === 'data' && now !== 'data') { D.defs = {}; st.pick = {}; $('#act-dlg').close(); if (!$('#app').hidden) refresh(); if (!$('#gate').hidden) $('#login-btn').focus(); }
  else if (prev && prev !== 'ready' && now === 'ready' && !$('#app').hidden) refresh();
  renderGate(); renderServer(); renderReset();
  if (!$('#gate').hidden && (!prev || prev === 'data')) { fillDemo(); if (next?.demo && !reloading()) $('#login-btn').focus(); }
  if (wasBlocked !== reloading() && D.brief) render();  // the action buttons follow
}
let stateTimer = 0;
async function pollState() {
  clearTimeout(stateTimer);
  let next = null;
  try {
    const res = await fetch('state.json?nocache=' + Math.random().toString(36).slice(2), { cache: 'no-store', credentials: 'omit' });
    if (res.ok) {
      next = await res.json();
      const age = Date.parse(res.headers.get('Date')) - Date.parse(next.updatedAt);  // the server's clock on both sides
      if (['starting', 'data'].includes(next.phase) && age > 180000) Object.assign(next, { phase: 'failed', stuck: true });
    }
  } catch (e) { next = null; }  // no file, no JSON, no network: the page behaves as without the feature
  // the production takes up to 5 s to pick the request up: until then the file still has the state before it
  if (next && Date.now() - SV.asked < 12000 && !['starting', 'data'].includes(next.phase)) Object.assign(next, { phase: 'starting', step: 'Reset requested', n: 0 });
  applyState(next);
  stateTimer = setTimeout(pollState, Date.now() < SV.soon ? 3000 : { starting: 5000, data: 3000, options: 5000 }[next?.phase] || 10000);
}
const pollNow = () => { SV.soon = Date.now() + 20000; setTimeout(pollState, 1500); };  // the service takes up to 5 s to pick the request up
pollState();

// ---- view helpers ----
const all = () => st.wh === 'ALL';
const curWh = () => D.whs.find((w) => w.warehouseId === st.wh);
const fcOf = (id) => (D.fc || []).find((f) => f.warehouseId === id && f.points && f.points.length);
const fcAlert = (id) => { const f = fcOf(id); return !!f && f.state === 'alert'; };
const whAlert = (w) => w.zonesInAlert > 0 || fcAlert(w.warehouseId);
const viewZones = () => D.status.filter((z) => all() || z.warehouseId === st.wh);
const level = (v, def, lowerWorse) => v == null || !def ? '' :
  (lowerWorse ? v < def.warningThreshold : v > def.warningThreshold) ? 'bad' :
  (lowerWorse ? v < def.watchingThreshold : v > def.watchingThreshold) ? 'warn' : '';
const lateCls = (v) => level(v, D.defs.late) || 'ok';
function section(el, fn, ...errs) {
  const box = el.querySelector('.error');
  try {
    const e = errs.find(Boolean); if (e) throw e;
    fn(); if (box) box.hidden = true;
  } catch (e) {
    if (!box) throw e;
    box.hidden = e.status === 401; // the login form already explains a 401
    box.textContent = 'Could not load this section: ' + e.message;
  }
}

// ---- render ----
function render() {
  if (!ready) { if (D.brief) section($('#today'), renderToday, D.err.brief); return; }
  const wh = curWh();
  for (const t of document.querySelectorAll('.view-title')) t.textContent = wh ? wh.name : 'All warehouses';
  renderSelector(wh);
  section($('#today'), renderToday, D.err.brief);
  section($('#overview'), renderTiles, D.err.whs, D.err.summary, D.err.issues, D.err.net, D.err.kpis);
  section($('#orders'), renderOrders, D.err.brief);
  section($('#revenue'), renderRevenue, D.err.kpis);
  section($('#g-ontime'), renderGauges, D.err.whs, D.err.net);
  section($('#exp-bars'), renderBars, D.err.lots);
  section($('#suppliers'), renderSuppliers, D.err.sup);
  section($('#humidity'), renderHumidity, D.err.status, D.err.readings);
  section($('#expiry'), renderLots, D.err.lots);
  section($('#issues'), renderIssues, D.err.issues, D.err.ship, D.err.status, D.err.lots);
  section($('#transit'), renderTransit, D.err.transit);
  section($('#warehouses'), renderWarehouses, D.err.whs);
  labelCells();
}
// on a phone each table row is a block and each cell shows its column's name
function labelCells() {
  for (const t of document.querySelectorAll('.scroll table')) {
    const L = [...t.querySelectorAll('thead th')].map((x) => x.textContent.replace(/ [\u2191\u2193]$/, ''));
    for (const r of t.tBodies[0].rows) [...r.cells].forEach((c, k) => { c.dataset.l = L[k] || ''; });
  }
}

function pickWh(id) { setState({ wh: id, view: null, zone: null, open: false, q: '', allLots: false }, true); }

function renderSelector(wh) {
  const box = $('#wh-select'), hadFocus = box.contains(document.activeElement) && document.activeElement.id === 'wh-search';
  if (D.whs.length <= 5) { // few sites: one button each
    box.replaceChildren(h('div', { class: 'segs', role: 'group', 'aria-label': 'Warehouse' },
      [{ warehouseId: 'ALL', name: 'All warehouses' }, ...D.whs].map((w) => h('button', { type: 'button', 'aria-pressed': String(w.warehouseId === st.wh), onclick: () => pickWh(w.warehouseId) },
        h('span', { class: 'sdot', style: 'background:' + (w.warehouseId === 'ALL' ? 'var(--accent)' : whAlert(w) ? 'var(--bad)' : 'var(--ok)') }), w.name))));
    return;
  }
  // many sites: searchable list grouped by country
  const q = st.q.trim().toLowerCase();
  const found = D.whs.filter((w) => match(w, q)).sort((a, b) => a.country.localeCompare(b.country) || a.name.localeCompare(b.name));
  const opt = (w, label, city, late) => h('button', { type: 'button', role: 'option', 'aria-selected': String(w === st.wh), onclick: () => pickWh(w), onkeydown: listKeys },
    h('span', { class: 'sdot', style: 'background:' + (w === 'ALL' ? 'var(--accent)' : whAlert(D.whs.find((x) => x.warehouseId === w)) ? 'var(--bad)' : 'var(--ok)') }),
    h('span', { class: 'nm' }, h('b', null, label), ' ', h('span', null, city)), late);
  const list = [];
  if (!q) list.push(opt('ALL', 'All warehouses', D.whs.length + ' sites', null));
  found.forEach((w, k) => {
    if (k === 0 || found[k - 1].country !== w.country) list.push(h('div', { class: 'grp', role: 'presentation' }, w.country));
    list.push(opt(w.warehouseId, w.name, w.city, h('b', { class: 'c-' + lateCls(w.lateRate) }, w.lateRate + '%')));
  });
  if (q && !found.length) list.push(h('p', { class: 'empty' }, 'No warehouse matches \u201c' + st.q + '\u201d.'));
  box.replaceChildren(h('div', { class: 'combo' },
    h('button', { type: 'button', id: 'wh-btn', 'aria-haspopup': 'listbox', 'aria-expanded': String(st.open), onclick: () => setState({ open: !st.open }) },
      h('span', { style: 'display:flex;align-items:center;gap:10px' }, h('span', { class: 'sdot', style: 'background:' + (wh ? (whAlert(wh) ? 'var(--bad)' : 'var(--ok)') : 'var(--accent)') }),
        wh ? wh.name : 'All warehouses', h('small', null, wh ? wh.city + ', ' + wh.country : D.whs.length + ' sites')), h('span', { 'aria-hidden': 'true' }, '\u25be')),
    st.open && h('div', { class: 'panel' },
      h('input', { type: 'search', id: 'wh-search', value: st.q, placeholder: 'Search warehouse, city or country', 'aria-label': 'Search warehouses', oninput: (e) => setState({ q: e.target.value }), onkeydown: listKeys }),
      h('div', { role: 'listbox', 'aria-label': 'Warehouses' }, list),
      h('p', { class: 'foot' }, 'Red dot = humidity alert (zones or forecast) \u00b7 % = late deliveries'))));
  if (st.open) { const i = $('#wh-search'); if (hadFocus || document.activeElement === document.body) { i.focus(); i.setSelectionRange(i.value.length, i.value.length); } }
}
function listKeys(e) {
  const opts = [...document.querySelectorAll('.combo [role="option"]')], i = opts.indexOf(document.activeElement);
  if (e.key === 'Escape') { setState({ open: false }); $('#wh-btn').focus(); }
  else if (e.key === 'ArrowDown') { e.preventDefault(); (opts[i + 1] || opts[0])?.focus(); }
  else if (e.key === 'ArrowUp') { e.preventDefault(); i <= 0 ? $('#wh-search').focus() : opts[i - 1].focus(); }
}
document.addEventListener('click', (e) => { if (st.open && !e.target.closest('.combo')) setState({ open: false }); });
const match = (w, q) => !q || (w.name + ' ' + w.city + ' ' + w.country).toLowerCase().includes(q);

const PRIO = { 'act-now': ['Act now', 'bad'], watch: ['Watch', 'warn'], ok: ['OK', 'ok'] };
// SCO's action scenarios for the issue behind the card: name, cost, time; the recommended one stands out
function optionList(a) {
  const xs = a.actions.filter((y) => y.label !== 'Unload' && D.opts[y.issueId]?.options.length);
  return (a.area === 'stock' ? xs : xs.slice(0, 1)).map((x) => optionsOf(a, x));  // low stock: each product is its own decision
}
function optionsOf(a, x) {
  const an = D.opts[x.issueId];
  const cur = D.brief.lateOrders.currency, unit = a.area === 'humidity' ? ' h to the damp spell' : ' days';
  // only a reorder is money to spend; the other amounts are stock lost, stock at risk, or store orders left waiting
  const what = (o) => a.area === 'expiry' ? 'value lost ' : a.area === 'humidity' ? 'value at risk ' : o.number === 1 && a.area !== 'stock' ? 'orders waiting ' : 'cost ';
  return h('div', { class: 'opts' }, h('small', null, 'Options from SCO' + (a.actions.length > 1 && x.target ? ' for ' + x.target : '')), h('ul', null, an.options.map((o) => h('li', { class: o.recommended ? 'rec' : '' },
    an.analysisStatus === 'workflow' ? h('label', null, h('input', { type: 'radio', name: 'opt-' + x.issueId, checked: chosen(x.issueId) === o, disabled: o.description.startsWith('Not feasible'), 'aria-describedby': o.order ? 'po-' + x.issueId : null, onchange: () => { st.pick[x.issueId] = o.number; } }), h('b', null, o.number + '. ' + o.name)) : h('b', null, o.number + '. ' + o.name), o.recommended ? h('span', { class: 'badge b-ok' }, 'Recommended') : null,
    a.area === 'humidity' && an.urgency >= 4 && o.recommended ? h('span', { class: 'badge b-bad' }, 'Urgent') : null,
    h('small', null, o.description.startsWith('Not feasible') ? 'not feasible' : (o.costImpact ? what(o) + n0(Math.round(o.costImpact)) + (cur ? ' ' + cur : '') : o.description.includes('value not in the data') ? 'value not in the data' : 'no cost') + ' \u00b7 ' + n0(Math.round(o.timeImpact * 10) / 10) + unit + ' \u00b7 feasibility ' + o.feasibility + '/5'),
    o.order ? h('small', { class: 'onote', id: 'po-' + x.issueId }, 'Confirming creates this purchase order in SCO. Nothing is sent to the supplier.') : null))));
}
function renderToday() {
  const b = D.brief, n = $('#notice');
  $('#headline').textContent = b.headline;
  $('#today-sub').textContent = (curWh() ? curWh().name : 'All warehouses') + ' \u00b7 as of ' + b.asOf + ' UTC \u00b7 ranked, with the numbers behind each step';
  const now = Object.values(st.pending), last = now[now.length - 1];
  n.hidden = !st.notice && !last; n.className = 'notice' + (st.notice && st.failed ? ' bad' : '');
  n.textContent = st.notice || (last ? '\u2713 ' + last.note + ' \u00b7 saving in SCO\u2026' : '');
  const saving = Object.values(st.pending), ids = new Set(saving.map((x) => x.issueId));
  // what was just acted on leaves the cards; a card with nothing else to do goes with it
  const cards = b.actions.map((a) => ({ ...a, actions: a.actions.filter((x) => !ids.has(x.issueId)) })).filter((a, k) => a.actions.length || !b.actions[k].actions.length);
  const done = (b.done || []).filter((x) => !ids.has(x.issueId)), undone = b.undone || [], box = $('#done');
  box.hidden = !saving.length && !done.length && !undone.length;
  box.replaceChildren(h('h3', null, 'Done'), h('ul', null,
    ...saving.map((x) => h('li', null, h('span', { class: 'tick' }, '\u2713'), h('span', null, x.note, h('small', null, 'saving in SCO\u2026')))),
    ...done.map((x) => h('li', null, h('span', { class: 'tick' }, '\u2713'), h('span', null, x.note, h('small', null, x.user + ' \u00b7 ' + dMon(x.at) + ' ' + x.at.slice(11) + ' UTC'), x.order ? h('small', { class: 'po' }, 'Purchase order ' + x.order) : null),
      h('button', { type: 'button', class: 'btn act undo', 'data-issue': x.issueId, 'aria-label': 'Undo: ' + x.note, disabled: reloading() || !!st.undoing, onclick: (e) => askUndo(x, e) }, st.undoing === x.issueId ? 'Undoing\u2026' : 'Undo'))),
    ...undone.map((x) => h('li', { class: 'undone' }, h('span', { 'aria-hidden': 'true' }, '\u21b6'), h('span', null, h('s', null, x.note), h('small', null, 'undone by ' + x.undoneBy + ' \u00b7 ' + dMon(x.undoneAt) + ' ' + x.undoneAt.slice(11) + ' UTC'),
      x.order ? h('small', { class: 'po' }, 'Purchase order ' + x.order + ' deleted') : null)))));
  $('#actions').replaceChildren(...cards.map((a, k) => { const [t, c] = PRIO[a.priority];
    return h('li', { class: 'action p-' + c },
      h('span', { class: 'rank', 'aria-hidden': 'true' }, k + 1),
      h('div', { class: 'abody' }, h('div', { class: 'ahead' }, h('span', { class: 'badge b-' + c }, t), h('b', null, a.title)),
        h('p', null, a.detail), optionList(a), a.area === 'orders' && D.brief.lateOrders.packNow ? h('div', { class: 'abtns' }, h('a', { class: 'btn act', href: '#orders' }, 'See the orders to pack')) : null, a.actions.length ? h('div', { class: 'abtns' }, a.actions.map((x) => h('span', { class: 'abtn' }, a.actions.length > 1 && x.target ? h('small', null, x.target) : null, actionBtn(x)))) : null)); }));
}

function renderOrders() {
  const L = D.brief.lateOrders, box = $('#ord-body'), money = (v) => n0(Math.round(v));
  $('#ord-sub').textContent = L.total ? 'Oldest committed first, against stock with 21+ days of life' : 'Every open store order is within its committed ship date';
  if (!L.total) { box.replaceChildren(h('p', { class: 'empty' }, 'No late store orders.')); return; }
  const bar = h('div', { class: 'split', role: 'img', 'aria-label': L.packNow + ' of ' + L.total + ' late orders can be packed now, ' + L.waiting + ' wait' },
    h('i', { style: 'flex:' + L.packNow + ';background:var(--ok)' }), h('i', { style: 'flex:' + Math.max(L.waiting, 0) + ';background:var(--bad)' }));
  box.replaceChildren(
    h('p', { class: 'big' }, h('b', null, L.packNow), ' of ', L.total, ' can be packed today', L.waiting ? h('span', { class: 'c-bad' }, ' \u00b7 ' + L.waiting + ' wait (' + money(L.valueWaiting) + (L.currency ? ' ' + L.currency : '') + ' in orders)') : null),
    bar,
    L.blocking.length ? h('table', null, h('caption', { class: 'sr' }, 'Components blocking late store orders'),
      h('thead', null, h('tr', null, h('th', { scope: 'col' }, 'Waiting for'), h('th', { scope: 'col', class: 'num' }, 'Orders'), h('th', { scope: 'col' }, 'Inbound'))),
      h('tbody', null, L.blocking.map((b) => h('tr', null, h('th', { scope: 'row' }, b.name, h('small', null, 'short ' + n0(b.shortQty))), h('td', { class: 'num' }, b.orders),
        h('td', null, b.inbound ? h('span', { title: b.inbound.shipment }, b.inbound.supplier + ', due ' + (b.inbound.dueLabel || b.inbound.due),
          h('small', null, (b.inbound.daysLate > 0 ? b.inbound.daysLate + ' d late' : 'due ' + b.inbound.due) + (b.inbound.covers ? ' \u00b7 covers the gap' : ' \u00b7 not enough'))) : h('span', { class: 'c-bad' }, 'none on the way')))))) : null,
    h('h3', null, 'Pack now (oldest first)'),
    h('ul', { class: 'plain' }, L.pack.slice(0, 5).map((o) => h('li', null, h('span', { title: o.order }, o.customer), h('small', null, o.daysLate + ' d late \u00b7 ' + money(o.value) + (L.currency ? ' ' + L.currency : ''))))),
    L.packNow > 5 ? h('p', { class: 'hint' }, '+ ' + (L.packNow - 5) + ' more') : null);
}

function renderRevenue() {
  const k = D.kpis, top = Math.max(1, ...k.revenueByProduct.map((r) => r.revenue));
  $('#rev-sub').textContent = 'Total ' + n0(Math.round(k.revenueTotal)) + ' ' + k.currency + ' \u00b7 all store orders \u00b7 Business KPI RevenueByProduct';
  $('#rev-list').replaceChildren(...k.revenueByProduct.map((r) => h('li', null, h('span', { class: 'nm' }, r.product),
    h('div', { class: 'rb' }, h('i', { style: 'width:' + Math.max(2, Math.round(r.revenue / top * 100)) + '%' })), h('b', null, n0(Math.round(r.revenue))))));
}

function renderTiles() {
  const wh = curWh(), inView = D.whs.filter((w) => all() || w.warehouseId === st.wh), sum = (k) => inView.reduce((a, w) => a + w[k], 0);
  const late = wh ? wh.lateRate : D.net.late, S = D.summary, alerts = sum('zonesInAlert');
  const t = (label, value, note, cls, ic) => h('li', { class: 'card tile' },
    h('div', null, h('div', { class: 'lbl' }, label), h('div', { class: 'val' }, h('b', null, value), h('span', { class: cls }, note))), h('span', { class: 'ico' }, icon(ic, 20)));
  const lc = lateCls(late), K = D.kpis, B = D.brief;
  const ec = level(K.expiringInventoryPct, D.defs.exp) || 'ok', oc = level(K.lateSalesOrders, D.defs.lso) || 'ok';
  $('#tiles').replaceChildren(
    t('Late deliveries', r1(late) + '%', lc === 'bad' ? 'chase suppliers' : lc === 'warn' ? 'watch' : 'on track', 'c-' + lc, I.truck),
    t('Expiring inventory', K.expiringInventoryPct == null ? '-' : r1(K.expiringInventoryPct) + '%', ec === 'bad' ? 'mark down, pack first' : ec === 'warn' ? 'watch' : 'under control', 'c-' + ec, I.box),
    t('Late store orders', K.lateSalesOrders, B ? (B.lateOrders.waiting ? B.lateOrders.waiting + ' wait for stock' : 'all can ship') : '', 'c-' + oc, I.clock),
    t('Revenue', n0(Math.round(K.revenueTotal / 1000)) + 'k', K.currency + ' \u00b7 all orders', '', I.grid),
    t('Expired lots', S.expired, S.expired ? 'pull now' : 'none', S.expired ? 'c-bad' : 'c-ok', I.box),
    t('Expiring \u2264 7 days', S.critical, 'pack first', 'c-warn', I.clock),
    humTile(t, inView, alerts, sum('zones')),
    t('Open issues', issuesInView().length, 'in SCO', '', I.bell));
}

// zones in alert, or (no zones) the forecast; a forecast alert is flagged either way
function humTile(t, inView, alerts, zones) {
  const fs = inView.map((w) => fcOf(w.warehouseId)).filter(Boolean).sort((x, y) => y.peak - x.peak), f = fs.find((x) => x.state !== 'ok') || fs[0];
  const fnote = f && f.state !== 'ok' ? 'forecast ' + Math.round(f.peak) + '% ' + (f.state === 'alert' ? 'alert' : 'watching') + (f.openIssueId ? ', issue open' : '') : '';
  if (zones) return t('Zones in alert', alerts + ' of ' + zones, [alerts ? 'move stock' : 'all clear', fnote].filter(Boolean).join(' \u00b7 '), alerts || (f && f.state === 'alert') ? 'c-bad' : f && f.state === 'warning' ? 'c-warn' : 'c-ok', I.drop);
  if (!f) return t('Humidity', '-', 'no zones, no forecast', '', I.drop);
  return t('Humidity forecast', Math.round(f.peak) + '%', f.state === 'ok' ? 'peak next 72 h, fine' : 'peak next 72 h, ' + (f.state === 'alert' ? 'alert' : 'watching') + (f.openIssueId ? ', issue open' : ''), f.state === 'alert' ? 'c-bad' : f.state === 'warning' ? 'c-warn' : 'c-ok', I.drop);
}

// transit (optional): in-transit goods as % of ordered, drawn as a dashed forecast arc from pct to pct + transit
function gauge(el, pct, caption, target, sub, transit) {
  const C = 2 * Math.PI * 72, ok = pct >= target, color = el.id === 'g-fill' ? 'var(--accent)' : 'var(--chart)';
  const L = transit > 0 ? C * Math.min(transit, 100 - Math.min(pct, 100)) / 100 : 0, k = Math.floor(L / 11);
  const lg = el.querySelector('.legend');
  if (lg) lg.replaceChildren(...(transit == null ? [] : [h('span', null, h('i', { class: 'sw' }), 'Delivered'), h('span', null, h('i', { class: 'sw fc' }), 'In transit (forecast, striped)')]));
  if (sub) el.querySelector('.sub').textContent = sub;
  el.querySelector('.ring').replaceChildren(
    s('svg', { width: 180, height: 180, viewBox: '0 0 180 180', role: 'img', 'aria-label': el.querySelector('h2').textContent + ' ' + r1(pct) + ' percent, target ' + target + ' percent' + (transit > 0 ? ', forecast with in-transit goods ' + r1(pct + transit) + ' percent' : '') },
      s('circle', { cx: 90, cy: 90, r: 72, fill: 'none', stroke: css('--track'), 'stroke-width': 12 }),
      L > 0 ? s('circle', { cx: 90, cy: 90, r: 72, fill: 'none', style: 'stroke:var(--fc)', 'stroke-width': 12, 'stroke-dasharray': '7 4 '.repeat(k) + Math.min(L - 11 * k, 7).toFixed(1) + ' ' + C.toFixed(1), transform: 'rotate(' + (-90 + 3.6 * Math.min(pct, 100)) + ' 90 90)' }) : null,
      s('circle', { cx: 90, cy: 90, r: 72, fill: 'none', stroke: css(color.slice(4, -1)), 'stroke-width': 12, 'stroke-linecap': 'round', 'stroke-dasharray': (C * Math.max(0, Math.min(pct, 100)) / 100).toFixed(1) + ' ' + C.toFixed(1), transform: 'rotate(-90 90 90)' })),
    h('div', { 'aria-hidden': 'true' }, h('b', null, r1(pct) + '%'), h('span', null, caption), transit > 0 ? h('span', { class: 'proj' }, r1(pct + transit) + '% incl. in transit') : null));
  const stEl = el.querySelector('.state');
  stEl.textContent = (ok ? 'At or above ' : 'Below ') + target + '% target'; stEl.className = 'state c-' + (ok ? 'ok' : 'warn');
}
function renderGauges() {
  const wh = curWh(), late = wh ? wh.lateRate : D.net.late, fill = wh ? wh.fillRate : D.net.fill, transit = wh ? wh.inTransitRate : D.net.transit;
  // targets come from the SCO KPI thresholds: on time >= 100 - late warning, fill >= fill watching
  gauge($('#g-ontime'), 100 - late, 'on time', 100 - (D.defs.late?.warningThreshold ?? 20), (wh ? wh.name : 'All warehouses') + ' \u00b7 delivered shipments');
  section($('#g-fill'), () => gauge($('#g-fill'), fill, 'delivered', D.defs.fill?.watchingThreshold ?? 95, null, transit), D.err.whs, D.err.net);
}

const lotsInView = () => D.lots.filter((l) => all() || l.warehouseId === st.wh);
function renderBars() {
  const lots = lotsInView(), wh = curWh();
  const bk = [['Expired', -1e9, -1, 'bad'], ['0\u20137 d', 0, 7, 'warn'], ['8\u201314 d', 8, 14, 'chart'], ['15\u201330 d', 15, 30, 'chart'], ['31\u201360 d', 31, 60, 'chart'], ['61\u201390 d', 61, 90, 'chart']]
    .map(([label, a, b, c]) => ({ label, c, n: lots.filter((l) => l.daysToExpiry >= a && l.daysToExpiry <= b).length }));
  const top = Math.max(1, ...bk.map((b) => b.n)), el = $('#exp-bars');
  el.querySelector('.sub').textContent = lots.length + ' lots expiring within 90 days \u00b7 ' + (wh ? wh.name : 'all warehouses');
  const bars = el.querySelector('.bars');
  bars.setAttribute('aria-label', 'Lots by days to expiry: ' + bk.map((b) => b.label + ' ' + b.n).join(', '));
  bars.replaceChildren(...bk.map((b) => h('div', null, h('b', { class: b.c === 'chart' ? '' : 'c-' + b.c }, b.n),
    h('i', { style: 'height:' + Math.round(b.n / top * 100) + '%;background:linear-gradient(180deg,var(--' + b.c + '),color-mix(in srgb,var(--' + b.c + ') 35%,transparent))' }))));
  el.querySelector('.bar-labels').replaceChildren(...bk.map((b) => h('span', null, b.label)));
}

const n0 = (x) => Number(x).toLocaleString('en');
const fillTip = (r) => 'Delivered ' + n0(r.deliveredQty) + ' of ' + n0(r.orderedQty) + ' ordered; in transit ' + n0(r.inTransitQty) + ' (forecast ' + r1(r.projectedFillRate) + '%)';
const fillCell = (r) => [r1(r.fillRate) + '%', h('small', { class: 'fc-txt' }, r1(r.projectedFillRate) + '% incl. in transit')];

function renderSuppliers() {
  const wh = curWh(), el = $('#suppliers');
  el.querySelector('.sub').textContent = (wh ? 'Deliveries to ' + wh.name : 'All warehouses') + ' \u00b7 late vs committed arrival \u00b7 SCO KPI framework';
  const rows = D.sup.slice().sort((a, b) => (b.lateRate ?? -1) - (a.lateRate ?? -1));
  el.querySelector('tbody').replaceChildren(...rows.map((r) => {
    const lc = level(r.lateRate, D.defs.late), dc = level(r.avgDelayDays, D.defs.delay), fc = level(r.fillRate, D.defs.fill, true);
    return h('tr', null, h('th', { scope: 'row' }, r.supplier),
      h('td', { style: 'width:45%' }, r.lateRate == null ? h('span', { class: 'muted' }, 'no deliveries yet') :
        h('div', { class: 'bar' }, h('div', null, h('i', { style: 'width:' + Math.max(r.lateRate, 1) + '%;background:var(--' + (lc || 'chart') + ')' })),
          h('b', { class: lc ? 'c-' + lc : '' }, r1(r.lateRate) + '%' + (lc === 'bad' ? ' \u25b2' : '')))),
      h('td', { class: 'num ' + (dc ? 'c-' + dc : '') }, r.avgDelayDays == null ? '\u2013' : (r.avgDelayDays > 0 ? '+' : '') + r1(r.avgDelayDays) + ' d'),
      h('td', { class: 'num ' + (fc ? 'c-' + fc : ''), title: r.fillRate == null ? null : fillTip(r) }, r.fillRate == null ? '\u2013' : fillCell(r)));
  }));
  el.querySelector('.empty').hidden = rows.length > 0;
}

function renderHumidity() {
  const el = $('#humidity'), wh = curWh(), zs = viewZones().filter((z) => D.readings[z.locationId]);
  // no indoor zones (official dataset): show the warehouse weather forecast instead
  const fc = zs.length ? null : (D.fc || []).filter((f) => f.points.length && (all() || f.warehouseId === st.wh)).sort((a, b) => b.peak - a.peak)[0];
  const hasData = zs.length > 0 || !!fc;
  el.querySelector('h2').textContent = fc ? 'Humidity \u00b7 forecast next 72 h' : 'Humidity \u00b7 last 24 h';
  for (const x of ['#hum-chart', '#hum-legend']) el.querySelector(x).hidden = !hasData;
  for (const x of ['#zones', '#hum-hint']) el.querySelector(x).hidden = zs.length === 0;
  el.querySelector('.empty').hidden = hasData;
  if (!hasData) { $('#hum-sub').textContent = ''; $('#hum-badge').textContent = ''; return; }
  if (fc) return renderForecast(fc);
  const alerts = zs.filter((z) => z.state === 'alert');
  // single zones listed in the network view only when they need attention
  const listed = all() ? zs.filter((z) => z.state !== 'ok') : zs;
  const pick = listed.find((z) => z.locationId === st.zone);
  $('#hum-hint').textContent = all() ? 'Aggregate of all ' + zs.length + ' zones \u00b7 single zones listed only if in alert or warning' : 'Aggregate of ' + zs.length + ' zones, or pick one';
  const pill = (id, name, state, sel) => h('button', { type: 'button', 'aria-pressed': String(sel), onclick: () => setState({ zone: id }) },
    h('span', { class: 'sdot', style: 'background:var(--' + (state === 'alert' ? 'bad' : state === 'warning' ? 'warn' : 'ok') + ')' }), name);
  const aggState = alerts.length ? 'alert' : zs.some((z) => z.state === 'warning') ? 'warning' : 'ok';
  $('#zones').replaceChildren(pill(null, all() ? 'All zones \u00b7 aggregate' : 'All zones', aggState, !pick),
    ...listed.map((z) => pill(z.locationId, all() ? z.locationName + ' \u00b7 ' + z.warehouseName : z.locationName, z.state, z === pick)));

  const chart = $('#hum-chart'), CH = css('--chart'), WARN = css('--warn'), BAD = css('--bad');
  let lo, hi, lines, limit, sub, aria, legend;
  if (pick) { // one zone: %RH against its own limit
    const r = D.readings[pick.locationId];
    [lo, hi] = [10, 100]; lines = [[r, CH, 3]]; limit = pick.maxHumidity;
    sub = (all() ? pick.locationName + ' \u00b7 ' + pick.warehouseName : pick.locationName) + ' \u00b7 limit ' + pick.maxHumidity + '% RH \u00b7 now ' + r[r.length - 1] + '%';
    aria = pick.locationName + ' relative humidity, last 24 hours, peak ' + Math.max(...r) + ' percent, limit ' + pick.maxHumidity + ' percent';
    legend = [];
  } else { // aggregate: % of each zone's own limit (limits differ per zone), average and highest zone
    const n = Math.min(...zs.map((z) => D.readings[z.locationId].length));
    const rel = zs.map((z) => D.readings[z.locationId].slice(-n).map((v) => v / z.maxHumidity * 100));
    const avg = Array.from({ length: n }, (_, k) => rel.reduce((a, r) => a + r[k], 0) / rel.length);
    const max = Array.from({ length: n }, (_, k) => Math.max(...rel.map((r) => r[k])));
    [lo, hi] = [40, 130]; lines = [[avg, CH, 3], [max, WARN, 2]]; limit = 100;
    sub = (all() ? 'All zones' : 'All zones of ' + wh.name) + ' \u00b7 % of each zone limit \u00b7 now avg ' + Math.round(avg[n - 1]) + '%, highest ' + Math.round(max[n - 1]) + '%';
    aria = 'Humidity as percent of zone limit, ' + zs.length + ' zones, last 24 hours: average peak ' + Math.round(Math.max(...avg)) + ' percent, highest zone peak ' + Math.round(Math.max(...max)) + ' percent';
    legend = [['Average of ' + zs.length + ' zones', 'var(--chart)'], ['Highest zone each hour', 'var(--warn)'], ['Zone limit (100%)', null]];
  }
  const y = (v) => 200 - (Math.min(Math.max(v, lo), hi) - lo) * 180 / (hi - lo);
  const path = (a) => 'M' + a.map((v, k) => (40 + k * 550 / Math.max(1, a.length - 1)).toFixed(1) + ' ' + y(v).toFixed(1)).join(' L');
  const st_ = pick ? pick.state : aggState;
  $('#hum-sub').textContent = sub;
  const b = $('#hum-badge');
  b.textContent = st_ === 'alert' ? (pick ? 'Alert \u00b7 issue open' : alerts.length + ' in alert') : st_ === 'warning' ? 'Warning' : 'OK';
  b.className = 'badge b-' + (st_ === 'alert' ? 'bad' : st_ === 'warning' ? 'warn' : 'ok');
  chart.setAttribute('aria-label', aria);
  const ax = [hi, lo + (hi - lo) * 2 / 3, lo + (hi - lo) / 3, lo];
  const gid = 'hg' + Math.random().toString(36).slice(2, 6);
  chart.replaceChildren(
    s('defs', null, s('linearGradient', { id: gid, x1: 0, y1: 0, x2: 0, y2: 1 }, s('stop', { offset: 0, 'stop-color': CH, 'stop-opacity': '.40' }), s('stop', { offset: 1, 'stop-color': CH, 'stop-opacity': 0 }))),
    ...[20, 80, 140, 200].map((yy, k) => [s('line', { class: 'grid', x1: 40, x2: 590, y1: yy, y2: yy }), s('text', { x: 0, y: yy + 4 }, Math.round(ax[k]) + '%')]).flat(),
    s('path', { d: path(lines[0][0]) + ' L590 200 L40 200 Z', fill: 'url(#' + gid + ')' }),
    ...lines.map(([a, c, w]) => s('path', { d: path(a), fill: 'none', stroke: c, 'stroke-width': w, 'stroke-linejoin': 'round' })),
    s('line', { x1: 40, x2: 590, y1: y(limit), y2: y(limit), stroke: BAD, 'stroke-width': 2, 'stroke-dasharray': '6 5' }),
    s('text', { x: 590, y: y(limit) - 6, 'text-anchor': 'end', style: 'fill:' + BAD }, 'limit ' + limit + '%'));
  $('#hum-legend').replaceChildren(...legend.map(([t, c]) => h('span', null, h('i', { style: c ? 'background:' + c : 'height:0;border-top:2px dashed var(--bad)' }), t)));
}

function renderForecast(fc) {
  const CH = css('--chart'), WARN = css('--warn'), BAD = css('--bad'), v = fc.points.map((p) => p.relativeHumidity), lo = 30, hi = 100, L = fc.thresholds;
  const y = (x) => 200 - (Math.min(Math.max(x, lo), hi) - lo) * 180 / (hi - lo), X = (k) => 40 + k * 550 / Math.max(1, v.length - 1);
  const line = 'M' + v.map((x, k) => X(k).toFixed(1) + ' ' + y(x).toFixed(1)).join(' L');
  const when = (t) => t.slice(5, 10) + ' ' + t.slice(11, 13) + 'h';
  $('#hum-sub').textContent = fc.warehouseName + ' \u00b7 Open-Meteo' + (fc.dataSource === 'recorded' ? ' (recorded)' : '') + ' \u00b7 peak ' + fc.peak + '%' + (fc.spell ? ' \u00b7 ' + fc.spell.hoursAbove + ' h at or above ' + L.warning + '%' : '');
  const b = $('#hum-badge'), c = fc.state === 'alert' ? 'bad' : fc.state === 'warning' ? 'warn' : 'ok';
  b.textContent = fc.state === 'alert' ? 'Alert' + (fc.openIssueId ? ' \u00b7 issue open' : '') : fc.state === 'warning' ? 'Watching' : 'OK';
  b.className = 'badge b-' + c;
  $('#hum-chart').setAttribute('aria-label', fc.warehouseName + ' relative humidity forecast, next ' + fc.hours + ' hours, peak ' + fc.peak + ' percent, warning at ' + L.warning + ' percent');
  $('#hum-chart').replaceChildren(
    ...[100, 65, 30].map((q) => [s('line', { class: 'grid', x1: 40, x2: 590, y1: y(q), y2: y(q) }), s('text', { x: 0, y: y(q) + 4 }, q + '%')]).flat(),
    s('text', { x: 40, y: 216 }, when(fc.points[0].ts)), s('text', { x: 590, y: 216, 'text-anchor': 'end' }, when(fc.points[v.length - 1].ts)),
    s('path', { d: line, fill: 'none', stroke: CH, 'stroke-width': 3, 'stroke-linejoin': 'round' }),
    s('line', { x1: 40, x2: 590, y1: y(L.watching), y2: y(L.watching), stroke: WARN, 'stroke-width': 2, 'stroke-dasharray': '6 5' }),
    s('line', { x1: 40, x2: 590, y1: y(L.warning), y2: y(L.warning), stroke: BAD, 'stroke-width': 2, 'stroke-dasharray': '6 5' }),
    s('text', { x: 590, y: y(L.warning) - 6, 'text-anchor': 'end', style: 'fill:' + BAD }, 'warning ' + L.warning + '%'),
    s('text', { x: 590, y: y(L.watching) + 14, 'text-anchor': 'end', style: 'fill:' + WARN }, 'watching ' + L.watching + '%'));
  $('#hum-legend').replaceChildren(h('span', null, h('i', { style: 'background:var(--chart)' }), 'Relative humidity, hourly'));
}

function renderLots() {
  const el = $('#expiry'), lots = lotsInView().filter((l) => l.daysToExpiry <= st.win), LIMIT = 10;
  $('#windows').replaceChildren(...[7, 30, 90].map((n) => h('button', { type: 'button', 'aria-pressed': String(n === st.win), onclick: () => setState({ win: n, allLots: false }) }, n + ' d')));
  const shown = st.allLots ? lots : lots.slice(0, LIMIT);
  $('#lots-sub').textContent = 'First expired, first out \u00b7 ' + lots.length + ' lots within ' + st.win + ' days' + (lots.length > shown.length ? ' \u00b7 first ' + shown.length + ' shown' : '');
  const badge = (l) => l.daysToExpiry < 0 ? ['Expired ' + -l.daysToExpiry + ' d ago', 'bad'] : l.daysToExpiry <= 7 ? ['Critical \u00b7 ' + l.daysToExpiry + ' d', 'warn'] : ['Warning \u00b7 ' + l.daysToExpiry + ' d', 'info'];
  el.querySelector('tbody').replaceChildren(...shown.map((l) => { const [t, c] = badge(l);
    return h('tr', null, h('th', { scope: 'row' }, l.productName), h('td', { class: 'muted', title: l.lotNumber || l.inventoryId }, lotCell(l)),
      h('td', { class: 'muted where' }, l.locationName, l.warehouseName && l.warehouseName !== l.locationName ? h('small', null, l.warehouseName) : null), h('td', { class: 'num' }, l.quantity),
      h('td', { class: 'num' }, h('span', { class: 'badge b-' + c, title: 'Expires ' + l.expirationDate.slice(0, 10) }, t))); }));
  el.querySelector('.empty').hidden = lots.length > 0;
  const more = $('#lots-more'); more.hidden = lots.length <= LIMIT;
  more.textContent = st.allLots ? 'Show first ' + LIMIT : 'Show all (' + lots.length + ')';
  more.onclick = () => setState({ allLots: !st.allLots });
}

// issue -> owning warehouse: zone issue -> zone; expiry issue -> lot; KPI issue -> shipment destination
function issueWh(i) {
  if (i.impactedObjectType === 'Location') { const z = D.status.find((x) => x.locationId === i.impactedObjectId); return z ? z.warehouseId : i.impactedObjectId; }
  if (i.impactedObjectType === 'ProductInventory') { const l = D.lots.find((x) => x.inventoryId === i.impactedObjectId); return l && l.warehouseId; }
  if (i.impactedObjectType === 'SupplyShipment') return D.ship[i.impactedObjectId]?.wh;
  return null;
}
const issuesInView = () => all() ? D.issues : D.issues.filter((i) => issueWh(i) === st.wh);
function renderIssues() {
  const wh = curWh(), list = issuesInView().filter((i) => !st.pending[i.uid]), items = [], sup = {}, exp = [];
  let nHum = 0, nLow = 0;
  for (const i of list) {
    if (i.uid.startsWith('CC-HUM')) { nHum++; items.push(['Humidity', 'bad', I.drop, (i.description || i.uid).replace(/ for \d+ readings$/, ''), (i.description.startsWith('Humidity forecast') ? 'Forecast at or above the warning level' : 'Consecutive readings above limit') + ' \u00b7 products at risk listed in the issue',
      { label: 'Checked', issueId: i.uid, note: 'Checked the lots at risk from humidity' }]); }
    else if (i.triggerType === 'KPI' && i.impactedObjectType === 'SupplyShipment') {
      const n = D.ship[i.impactedObjectId]?.supplier || 'Unknown supplier', x = sup[n] || (sup[n] = { late: 0, risk: 0 });
      if ((i.triggerObjectId || '').toUpperCase().includes('RISK')) x.risk++; else x.late++;
    } else if (i.uid.startsWith('CC-EXP')) exp.push(i);
    else if (i.uid.startsWith('CC-LOW')) { nLow++; items.push(['Stock', 'warn', I.box, i.description, 'Below the minimum stock \u00b7 options on the Today card']); }
    else items.push(['Other', '', I.bell, i.description || 'SCO issue', 'SCO issue']);
  }
  const lot = (i) => D.lots.find((x) => x.inventoryId === i.impactedObjectId);
  const gone = exp.filter((i) => i.severity >= 4), shown = gone.slice(0, 3);
  for (const i of shown) { const l = lot(i);
    items.push(['Expiry', 'bad', I.clock, l ? lotName(l) : i.description, l ? 'Expired ' + -l.daysToExpiry + ' d ago \u00b7 at ' + l.locationName : 'SCO issue',
      { label: 'Pulled', issueId: i.uid, target: l && lotName(l), note: l ? 'Pulled expired lot: ' + lotName(l) : 'Pulled expired lot' }]); }
  const rest = exp.length - shown.length;
  if (rest) items.push(['Expiry', 'info', I.clock, rest + ' more expiry issues', (gone.length - shown.length) + ' expired, ' + (exp.length - gone.length) + ' expiring within 7 days \u00b7 see Next to expire']);
  const sups = Object.entries(sup).sort((a, b) => (b[1].late + b[1].risk) - (a[1].late + a[1].risk));
  for (const [n, c] of sups.slice(0, 3)) items.push(['Supplier', 'warn', I.truck, n + ' \u00b7 ' + c.late + ' late, ' + c.risk + ' at risk', 'KPI issues, one per shipment (late = delivered after the committed date, at risk = still in transit past it)']);
  if (sups.length > 3) items.push(['Supplier', 'warn', I.truck, (sups.length - 3) + ' more suppliers with shipment issues', 'See the supplier table']);
  const nShip = Object.values(sup).reduce((a, x) => a + x.late + x.risk, 0);
  $('#iss-sub').textContent = list.length + ' open in Supply Chain Orchestrator' + (wh ? ' for ' + wh.name : '') + ': ' + nShip + ' shipment, ' + exp.length + ' expiry, ' + nHum + ' humidity, ' + nLow + ' low stock';
  $('#issues .issue-list').replaceChildren(...(items.length ? items.map(([tag, c, ic, title, detail, act]) => h('li', null,
    h('span', { class: 'ic', style: 'background:color-mix(in srgb,var(--' + (c || 'muted') + ') 30%,transparent)' }, icon(ic)),
    h('div', null, h('b', null, title), h('small', null, detail), act ? h('div', { class: 'abtns' }, actionBtn(act)) : null), h('span', { class: 'tag c-' + c }, tag))) : [h('li', null, 'No open issues.')]));
}

const COLS = [['name', 'Warehouse'], ['zones', 'Zones'], ['hum', 'Humidity'], ['expired', 'Expired', 1], ['critical', '\u2264 7 days', 1], ['late', 'Late deliveries', 1], ['delay', 'Avg delay', 1], ['fill', 'Fill rate', 1], ['issues', 'Open issues', 1]];
const KEY = { urgency: (w) => (w.zonesInAlert || fcAlert(w.warehouseId) ? 1000 : 0) + w.expired * 10 + w.lateRate, name: (w) => w.name, zones: (w) => w.zones, hum: (w) => w.zonesInAlert + (fcAlert(w.warehouseId) ? 0.5 : 0), expired: (w) => w.expired,
  critical: (w) => w.critical, late: (w) => w.lateRate, delay: (w) => w.avgDelayDays, fill: (w) => w.fillRate, issues: (w) => w.openIssues };
function humCell(w) {
  const f = fcOf(w.warehouseId), fl = f && f.state !== 'ok' ? 'Forecast ' + Math.round(f.peak) + '% ' + (f.state === 'alert' ? 'alert' : 'watching') : '';
  if (w.zonesInAlert) return [h('span', { class: 'badge b-bad' }, w.zonesInAlert + ' in alert'), fl ? h('small', null, fl) : null];
  if (fl) return h('span', { class: 'badge b-' + (f.state === 'alert' ? 'bad' : 'warn'), title: f.openIssueId ? 'Issue open' : null }, fl + (f.openIssueId ? ', issue open' : ''));
  return h('span', { class: 'badge b-ok' }, w.zones || f ? 'All OK' : 'No data');
}
// In transit: the points the data holds over OpenStreetMap tiles (Web Mercator, no library; offline the tiles are left out); km are straight-line from the last known position
function renderTransit() {
  const T = D.transit, el = $('#transit'), late = T.filter((x) => x.late).length;
  el.querySelector('.sub').textContent = (curWh() ? curWh().name : 'All warehouses') + ' \u00b7 ' + T.length + ' supplier shipment' + (T.length === 1 ? '' : 's') + ' on the way, ' + late + ' late';
  const sel = T.find((x) => x.uid === st.ship);
  $('#transit-note').hidden = !!D.tracking; renderSim();
  drawMap();
  const art_ = { xmas: ['house', 'sleigh'], nakatomi: ['tower', 'van'] }[fxTheme()]; // what the icons are, said in words
  $('#transit-legend').replaceChildren(...[['Warehouse' + (art_ ? ' (' + art_[0] + ')' : ''), 'var(--accent)'], ['On the way' + (art_ ? ' (' + art_[1] + ')' : ''), 'var(--chart)'], ['Late' + (art_ ? ' (red ring)' : ''), 'var(--bad)'], ...(T.some((x) => x.tracking?.atDock) ? [['At the dock' + (art_ ? ' (green ring)' : ''), 'var(--ok)']] : [])].map(([t, c]) => h('span', null, h('i', { style: 'background:' + c }), t)),
    h('span', null, 'Drag to move, pinch or Ctrl + scroll to zoom'),
    h('span', null, '\u00a9 ', h('a', { href: 'https://www.openstreetmap.org/copyright', target: '_blank', rel: 'noopener' }, 'OpenStreetMap contributors')));
  const rows = st.allTransit ? T : T.slice(0, 10);
  renderShip(sel);
  el.querySelector('tbody').replaceChildren(...rows.map((x) => h('tr', { class: x === sel ? 'pick on' : 'pick', onclick: () => pickShip(x.uid) },
    h('th', { scope: 'row' }, h('button', { type: 'button', class: 'link', 'data-ship': x.uid, 'aria-pressed': String(x === sel) }, x.supplier), h('small', null, 'to ' + x.warehouse)),
    h('td', null, x.transportMode || h('span', { class: 'muted' }, 'mode not in the data')),
    h('td', null, x.tracking?.atDock ? [h('b', { class: 'c-ok' }, 'at the dock'), h('small', null, 'since ' + dockSince(x))] : x.kmLeft == null ? h('span', { class: 'muted' }, 'position not in the data') : h('div', { class: 'bar' }, h('div', null, h('i', { style: 'width:' + (x.kmTotal ? Math.round(Math.min(1, Math.max(0, 1 - x.kmLeft / x.kmTotal)) * 100) : 0) + '%;background:var(--chart)' })),
      h('b', null, n0(Math.round(x.kmLeft)) + ' km')), x.nearlyThere && !x.tracking?.atDock ? h('small', { class: 'c-ok' }, 'nearly there') : null, trackNote(x) ? h('small', null, trackNote(x)) : null),
    h('td', null, x.promised ? dMon(x.promised) : '\u2013', x.late ? h('small', { class: 'c-bad' }, x.daysLate > 0 ? x.daysLate + ' d late' : 'late today') : null, x.tracking && !x.tracking.atDock && x.tracking.eta ? h('small', null, 'expected ' + whenAt(x.tracking.eta)) : null),
    h('td', null, x.components.map((c) => c.name + ' ' + n0(Math.round(c.quantity))).join(', ')))));
  el.querySelector('.empty').hidden = T.length > 0;
  const more = $('#transit-more'); more.hidden = T.length <= 10; more.textContent = st.allTransit ? 'Show fewer' : 'Show all ' + T.length;
}
// our own drawings for the Xmas and Nakatomi themes: 40 x 40 units around (0, 0), a plate with a ring (the CSS colours it) and the picture
const ICONS = {
xmas: {
ship: '<circle class="halo" r="19"/><g transform="translate(-1.5 1.5) scale(.92)"><g class="pull"><path d="M5 6v6M10 6v6" stroke="#6B4429" stroke-width="2"/><ellipse cx="8" cy="2" rx="6" ry="3.6" fill="#A06E48"/><path d="M11 0l3-5" stroke="#A06E48" stroke-width="3.4" stroke-linecap="round"/><circle cx="14.5" cy="-6" r="3" fill="#A06E48"/><circle cx="16.8" cy="-5" r="1.4" fill="#E0314A"/><path d="M13 -8l-1.5-6M14.3 -8.6l2.7-5.4M11.8 -11.5l-2.4-.6M15.6 -11.6l2.4-.8" stroke="#F2C14E" stroke-width="1.4" stroke-linecap="round"/></g><path d="M-16 -3h15v5q0 7-7 7h-4q-4 0-4-5z" fill="#D62839"/><path d="M-15 12h14q5 0 5-4M-12 9v3M-6 9v3" fill="none" stroke="#F2C14E" stroke-width="2" stroke-linecap="round"/><circle cx="-9" cy="-6" r="3" fill="#F6D2B0"/><path d="M-12.4 -4.5q3.4 7.5 6.8 0z" fill="#fff"/><path d="M-12.6 -7.2q.6-6.3 4.6-6.8l3.2 6.6z" fill="#D62839"/><path d="M-13 -7h8" stroke="#fff" stroke-width="2"/><circle cx="-7.6" cy="-14.4" r="1.7" fill="#fff"/><g class="cargo"><rect x="0" y="0" width="9" height="9" fill="#5BD69A"/><path d="M4.5 0v9M0 4.5h9" stroke="#D62839" stroke-width="1.6"/><rect x="9.5" y="3.5" width="6" height="5.5" fill="#F2C14E"/><path d="M12.5 3.5v5.5" stroke="#D62839" stroke-width="1.3"/></g></g>',
wh: '<path d="M-10 -1h20v11h-20z" fill="#9B2C2C"/><path d="M-12 -1l12-11 12 11z" fill="#fff"/><path d="M-9 -1l9-8 9 8" fill="none" stroke="#C9D8E6" stroke-width="1"/><path d="M5 -9v-4h3v6z" fill="#7A4B2A"/><rect x="-3" y="3" width="6" height="7" fill="#F2C14E"/><rect x="-8" y="2" width="3.5" height="3.5" fill="#F2C14E"/><rect x="4.5" y="2" width="3.5" height="3.5" fill="#F2C14E"/>'
},
nakatomi: {
ship: '<circle class="halo" r="19"/><g class="pull" stroke="#9FB3C8" stroke-width="1.6" stroke-linecap="round"><path d="M-17 -4h5M-16 1h4M-17 6h5"/></g><g transform="translate(-1 1.5) scale(1.05)"><path d="M-9 -8h13v15h-13z" fill="#F2F5FA"/><path d="M4 -4h5l6 6v5h-11z" fill="#F2F5FA"/><path d="M6.5 -2h2.5l3.5 4h-6z" fill="#7CC7EE"/><path d="M-9 .5h24v2.6h-24z" fill="#F26B1D"/><circle cx="-4" cy="8" r="3.2" fill="#141B26"/><circle cx="10" cy="8" r="3.2" fill="#141B26"/><circle cx="-4" cy="8" r="1.2" fill="#9FB3C8"/><circle cx="10" cy="8" r="1.2" fill="#9FB3C8"/></g><g class="cargo"><rect x="-17" y="2" width="8" height="8" fill="#C99A5B"/><path d="M-13 2v8" stroke="#8A6330" stroke-width="1.3"/><rect x="-14.5" y="-4" width="6" height="6" fill="#DDB070"/></g>',
wh: '<path d="M-7 -13h14v24h-14z" fill="#2B4263" stroke="#6F86A3"/><path d="M3 -13h4v24h-4z" fill="#1E3049"/><path d="M-4 -17h8v4h-8z" fill="#2B4263" stroke="#6F86A3"/><path d="M0 -17v-5" stroke="#9FB3C8"/><circle cy="-22" r="1.5" fill="#FF5A4D"/><path d="M-5.5 -10h9M-5.5 -5.5h9M-5.5 -1h9M-5.5 3.5h9M-5.5 8h9" stroke="#FFD27A" stroke-width="2.4" stroke-dasharray="2.2 1.8"/><path d="M-5.5 -5.5h2.2M-.5 3.5h2.2M-3 8h2.2M1.5 -10h2.2" stroke="#2B4263" stroke-width="2.6"/><path d="M-10 11h20" stroke="#9FB3C8" stroke-width="2"/>'
}
};
// light and dark themes: what carries the shipment, drawn on a disc (the CSS colours both); a shipment without a mode in the data is a small dot
const MODES = {
Truck: '<path d="M-6.2 -4.2h7.4v7h-7.4zM2 -2.2h2.4l2 2.6v2.4h-4.4z"/><circle cx="-3.4" cy="3.4" r="1.7"/><circle cx="3.6" cy="3.4" r="1.7"/>',
Rail: '<path fill-rule="evenodd" d="M-2.6 -6h5.2q1.8 0 1.8 1.8v5.6q0 1.8 -1.8 1.8h-5.2q-1.8 0 -1.8 -1.8v-5.6q0 -1.8 1.8 -1.8zM-2.9 -4.3v3.3h5.8v-3.3zM-2.9 .5v1.4h1.5v-1.4zM1.4 .5v1.4h1.5v-1.4z"/><path d="M-2.6 3.6h1.5l-1.4 2.6h-1.6zM2.6 3.6h-1.5l1.4 2.6h1.6z"/>',
Sea: '<path d="M-6.6 1h13.2l-2.2 4.4h-8.8zM-3.8 -2.4h6.6v2.6h-6.6zM-.6 -5.6h2.2v2.5h-2.2z"/>',
Air: '<path d="M6.6 0q0 -1.2 -1.6 -1.2h-2.8l-3 -4.8h-1.6l1.4 4.8h-2.8l-1.2 -1.7h-1.2l.7 2.9l-.7 2.9h1.2l1.2 -1.7h2.8l-1.4 4.8h1.6l3 -4.8h2.8q1.6 0 1.6 -1.2z"/>'
};
const art = (g, svg) => { g.insertAdjacentHTML('beforeend', svg); return g; };
let mapTiles = new Map(), shownMap = null, mapSeen = null, mapFit = null, mapFrame = 0, mapDragged = false;
// the map is drawn in layers; the shipment dots and routes keep their elements between draws (keyed by shipment), so a CSS transition can move them
const mapLayers = Object.fromEntries(['tiles', 'routes', 'dots', 'wh'].map((c) => [c, s('g', { class: c, 'aria-hidden': c === 'tiles' ? 'true' : null })]));
const dotEls = new Map(), routeEls = new Map();
function keepEls(layer, cache, items) { // items: [[key, make, update]]; elements of keys that are gone are removed
  const live = new Set();
  for (const [key, make, update] of items) {
    let e = cache.get(key); if (!e) { e = make(); cache.set(key, e); }
    update(e); live.add(key); if (!e.isConnected) layer.append(e);
  }
  for (const [key, e] of cache) if (!live.has(key)) { e.remove(); cache.delete(key); }
}
const ln = (a, b, X, Y) => 'M' + X(a) + ' ' + Y(a) + 'L' + X(b) + ' ' + Y(b);
// routes: the way already done, from the origin to the icon (and, for the picked shipment, the way left to the warehouse, dotted). Paths, so the CSS transition of "d" can move them with the dot
function drawShipRoutes(T, sel, X, Y, on) {
  const route = (key, d, cls) => [key, () => s('path'), (e) => { e.setAttribute('d', d); e.setAttribute('class', cls); }];
  keepEls(mapLayers.routes, routeEls, [
    ...(sel?.latestCoordinate && sel.destination && !sel.tracking?.atDock ? [route('left', ln(sel.latestCoordinate, sel.destination, X, Y), on(sel) + ' left')] : []),
    ...[...T].reverse().filter((x) => x.latestCoordinate && x.origin?.latitude != null && (x === sel || !x.tracking?.atDock)).map((x) => route(x.uid, ln(x.origin, x.latestCoordinate, X, Y), on(x)))]);
}
// ---- the shipment markers: one icon per shipment with a position (a green ring when it is at the dock). Everything that draws a shipment on the map is here.
function drawShipMarkers(T, sel, X, Y, on) {
  const kind = fxTheme(); // '' = light and dark. An icon is a group that a CSS transform moves, so it can glide
  keepEls(mapLayers.dots, dotEls, [...T].reverse().filter((x) => x.latestCoordinate).map((x) => [kind + x.uid, () => art(s('g', { 'data-ship': x.uid }, s('title')), '<path class="dir" d="M0 -5L7 0L0 5z"/><g class="ic">' + (kind ? ICONS[kind].ship : MODES[x.transportMode] ? '<circle class="spot" r="9"/><g class="mode">' + MODES[x.transportMode] + '</g>' : '<circle class="spot" r="5"/>') + '</g>'), (c) => {
    const px = X(x.latestCoordinate), py = Y(x.latestCoordinate);
    const park = x.tracking?.atDock ? 16 : 0, size = kind ? (x === sel ? 0.95 : 0.55) : x === sel ? 1.4 : 1; // at the dock it stands beside the warehouse, not on it
    c.style.transform = 'translate(' + (+px + park) + 'px,' + (+py + park * 0.6) + 'px)';
    c.querySelector('.ic').setAttribute('transform', 'scale(' + (x.destination && +X(x.destination) < +px ? -size : size) + ',' + size + ')'); // it looks towards the warehouse
    const dir = c.querySelector('.dir'), to = x.destination, r = (kind ? 19 : MODES[x.transportMode] ? 9 : 5) * size; // the arrow on the edge points to the warehouse
    if (to) dir.setAttribute('transform', 'rotate(' + (Math.atan2(Y(to) - py, X(to) - px) * 180 / Math.PI).toFixed(1) + ') translate(' + (r - 0.5) + ') scale(' + (x === sel ? 1.4 : 1) + ')');
    dir.style.display = !to || x.tracking?.atDock ? 'none' : '';
    c.setAttribute('class', on(x) + (x.tracking?.atDock ? ' dock' : '') + ' pick');
    c.firstChild.textContent = x.supplier + (x.transportMode ? ' \u00b7 ' + x.transportMode.toLowerCase() : '') + (x.tracking?.atDock ? ' \u00b7 at the dock' : x.kmLeft == null ? '' : ' \u00b7 ' + n0(Math.round(x.kmLeft)) + ' km left') + (x.late ? ' \u00b7 late' : '');
  }]));
}
function drawMap() {
  const T = D.transit, late = T.filter((x) => x.late).length, P = 30;
  const sel = T.find((x) => x.uid === st.ship), from = sel?.origin?.latitude != null ? sel.origin : null, map = $('#transit-map');
  const pts = (sel?.latestCoordinate && sel.destination ? [from, sel.latestCoordinate, sel.destination] : T.flatMap((x) => [x.latestCoordinate, x.destination])).filter(Boolean); // a picked shipment frames its own trip
  $('#transit-mapbox').hidden = $('#transit-legend').hidden = !pts.length;
  if (pts.length) {
    const W = map.clientWidth || 600, PX = W > 700 ? 110 : P, H = Math.min(380, Math.round(W * 0.62));
    map.setAttribute('viewBox', '0 0 ' + W + ' ' + H);
    // Web Mercator, the world is 1 x 1
    const mx = (p) => p.longitude / 360 + 0.5, my = (p) => 0.5 - Math.asinh(Math.tan(p.latitude * Math.PI / 180)) / (2 * Math.PI);
    const xs = pts.map(mx), ys = pts.map(my), x0 = Math.min(...xs), x1 = Math.max(...xs), y0 = Math.min(...ys), y1 = Math.max(...ys);
    const key = [st.wh, st.ship, W, H].join(), was = mapFit; // the shipments move: the frame stays still while they are inside it
    const still = was?.key === key && x0 >= was.x0 && x1 <= was.x1 && y0 >= was.y0 && y1 <= was.y1;
    if (!still) mapFit = { key, x0, x1, y0, y1, k: Math.min((W - 2 * PX) / (x1 - x0 || 1e-9), (H - 2 * P) / (y1 - y0 || 1e-9), 256 * 2 ** 11) };
    const fit = mapFit.k;
    // st.view = the centre and scale the reader moved to; null = everything in view
    const min = Math.min(fit, W), k = st.view ? Math.min(Math.max(st.view.k, min), 256 * 2 ** 16) : fit, cx0 = st.view ? Math.min(1, Math.max(0, st.view.x)) : (mapFit.x0 + mapFit.x1) / 2, cy0 = st.view ? Math.min(1, Math.max(0, st.view.y)) : (mapFit.y0 + mapFit.y1) / 2;
    const left0 = cx0 - W / 2 / k, top0 = cy0 - H / 2 / k;
    if (st.view) st.view = { x: cx0, y: cy0, k };
    shownMap = { x: cx0, y: cy0, k };
    const X = (p) => ((mx(p) - left0) * k).toFixed(1), Y = (p) => ((my(p) - top0) * k).toFixed(1);
    const z = Math.max(0, Math.round(Math.log2(k / 256))), n = 2 ** z, size = k / n, tiles = [];
    for (let i = Math.floor(left0 * n); i < (left0 + W / k) * n; i++) for (let j = Math.max(0, Math.floor(top0 * n)); j < Math.min(n, (top0 + H / k) * n); j++) {
      const id = z + '/' + i + '/' + j;
      let t = mapTiles.get(id); // a tile already on the map is moved, not loaded again
      if (!t) { t = s('image', { href: 'https://tile.openstreetmap.org/' + z + '/' + ((i % n) + n) % n + '/' + j + '.png' }); t.addEventListener('error', () => { t.style.display = 'none'; }); } // offline: the points alone
      for (const [a, v] of [['x', (i / n - left0) * k], ['y', (j / n - top0) * k], ['width', size + 0.5], ['height', size + 0.5]]) t.setAttribute(a, v);
      tiles.push([id, t]);
    }
    mapTiles = new Map(tiles);
    const kind = fxTheme(), dests = new Map(T.filter((x) => x.destination).map((x) => [x.warehouseId, x]));
    // a draw that only moves the shipments (same view, new data) lets their dots glide to the new place; a pan or zoom must not
    const glide = !!mapSeen && mapSeen.x === cx0 && mapSeen.y === cy0 && mapSeen.k === k && mapSeen.W === W && mapSeen.H === H;
    mapSeen = { x: cx0, y: cy0, k, W, H };
    map.setAttribute('class', (sel ? 'picked' : '') + (st.view ? ' moved' : '') + (glide ? ' glide' : ''));
    $('#map-fit').disabled = !st.view;
    map.classList.toggle('fast', D.tracking?.speed > 1);
    const on = (x) => (x.late ? 'late' : 'ok') + (x === sel ? ' on' : '');
    if (!mapLayers.tiles.isConnected) map.append(mapLayers.tiles, mapLayers.routes, mapLayers.dots, mapLayers.wh);
    mapLayers.tiles.replaceChildren(...mapTiles.values());
    drawShipRoutes(T, sel, X, Y, on);
    drawShipMarkers(T, sel, X, Y, on);
    mapLayers.wh.replaceChildren(
      from ? s('circle', { cx: X(from), cy: Y(from), r: 5, class: 'from on' }, s('title', null, 'From ' + (from.city || from.name))) : '',
      ...[...dests.values()].map((x) => kind ? art(s('g', { class: 'bld', transform: 'translate(' + X(x.destination) + ' ' + Y(x.destination) + ') scale(.75)' }, s('title', null, x.warehouse)), ICONS[kind].wh)
        : s('rect', { x: +X(x.destination) - 6, y: +Y(x.destination) - 6, width: 12, height: 12, rx: 3, class: 'wh' }, s('title', null, x.warehouse))),
      // names on the outer side, so warehouses close to each other do not write over one another
      // (and one name only where two would still overlap, on a phone; the squares keep their title)
      ...[...dests.values()].filter((x, k, A) => !A.slice(0, k).some((y) => W < 500 && Math.abs(X(x.destination) - X(y.destination)) < 100 && Math.abs(Y(x.destination) - Y(y.destination)) < 14)).map((x) => { const cx = +X(x.destination), r = kind ? 16 : 11, left = cx > W - 110 || (dests.size > 1 && cx > 100 && cx < [...dests.values()].reduce((m, y) => m + +X(y.destination), 0) / dests.size);
        return s('text', { x: +X(x.destination) + (left ? -r : r), y: +Y(x.destination) + 4, 'text-anchor': left ? 'end' : 'start' }, x.warehouse); }));
    map.setAttribute('aria-label', 'Map of ' + T.filter((x) => x.latestCoordinate).length + ' shipment positions and their warehouse, ' + late + ' late');
  }
}
// zoom by f keeping the point (px, py) of the map still, then move by (dx, dy) pixels
function moveMap(f, px, py, dx = 0, dy = 0) {
  const r = $('#transit-map').getBoundingClientRect(), v = st.view || shownMap;
  if (!v) return;
  const ox = px - r.width / 2, oy = py - r.height / 2, k = Math.min(Math.max(v.k * f, Math.min(r.width, v.k)), 256 * 2 ** 16);
  st.view = { x: v.x + ox / v.k - (ox + dx) / k, y: v.y + oy / v.k - (oy + dy) / k, k };
  cancelAnimationFrame(mapFrame); mapFrame = requestAnimationFrame(drawMap);
}
const zoomMap = (f) => { const r = $('#transit-map').getBoundingClientRect(); moveMap(f, r.width / 2, r.height / 2); };
$('#map-in').addEventListener('click', () => zoomMap(2));
$('#map-out').addEventListener('click', () => zoomMap(0.5));
$('#map-fit').addEventListener('click', () => { st.view = null; drawMap(); $('#transit-mapbox').focus({ preventScroll: true }); });
$('#transit-mapbox').addEventListener('keydown', (e) => {
  const d = { ArrowLeft: [60, 0], ArrowRight: [-60, 0], ArrowUp: [0, 60], ArrowDown: [0, -60] }[e.key];
  if (e.ctrlKey || e.metaKey || e.altKey) return;
  if (d) moveMap(1, 0, 0, ...d); else if (e.key === '+' || e.key === '=') zoomMap(2); else if (e.key === '-') zoomMap(0.5); else return;
  e.preventDefault();
});
{
  const map = $('#transit-map'), P = new Map(); // the fingers (or the mouse button) that are down
  map.addEventListener('wheel', (e) => { // a trackpad pinch arrives as Ctrl + wheel; the plain wheel scrolls the page
    if (!e.ctrlKey && !e.metaKey) return;
    e.preventDefault();
    const r = map.getBoundingClientRect(); moveMap(Math.exp(-Math.max(-50, Math.min(50, e.deltaY)) * 0.01), e.clientX - r.x, e.clientY - r.y);
  }, { passive: false });
  map.addEventListener('touchstart', (e) => { if (e.touches.length > 1) e.preventDefault(); }, { passive: false }); // two fingers are for the map, not for the page
  map.addEventListener('pointerdown', (e) => {
    if (e.button) return;
    if (!P.size) mapDragged = false;
    P.set(e.pointerId, [e.clientX, e.clientY, e.clientX, e.clientY]); map.setPointerCapture(e.pointerId);
  });
  map.addEventListener('pointermove', (e) => {
    const p = P.get(e.pointerId); if (!p) return;
    if (!mapDragged && P.size < 2 && Math.hypot(e.clientX - p[2], e.clientY - p[3]) < 5) return; // still a click
    if (e.pointerType === 'touch' && P.size < 2 && !st.view) return; // one finger scrolls the page until the map is zoomed
    mapDragged = true;
    const mid = () => { const A = [...P.values()].slice(0, 2); return [A.reduce((a, q) => a + q[0], 0) / A.length, A.reduce((a, q) => a + q[1], 0) / A.length, A[1] ? Math.hypot(A[0][0] - A[1][0], A[0][1] - A[1][1]) : 1]; };
    const a = mid(); p[0] = e.clientX; p[1] = e.clientY; const b = mid(), r = map.getBoundingClientRect();
    moveMap(a[2] > 0 ? b[2] / a[2] : 1, a[0] - r.x, a[1] - r.y, b[0] - a[0], b[1] - a[1]);
  });
  for (const t of ['pointerup', 'pointercancel']) map.addEventListener(t, (e) => P.delete(e.pointerId));
}
const trackNote = (x) => (x.tracking && !x.tracking.atDock && x.tracking.message !== 'On the way' && x.tracking.message) || ''; // why it stands still: the halfway stop or a delay
const hhmm = (iso) => iso.slice(11, 16);
const whenAt = (iso) => dMon(iso) + ' ' + hhmm(iso); // "15 Dec 15:40" (UTC like the rest of the page)
const dockSince = (x) => { const at = x.tracking.milestones.find((m) => m.code === 'X1')?.at || x.tracking.eta || ''; return at.slice(0, 10) === new Date().toISOString().slice(0, 10) ? hhmm(at) : whenAt(at); };
// the speed menu of the simulated provider (hidden on the official dataset) and, under it, how long ago the last round went to SCO
function renderSim() {
  const t = D.tracking, sel = $('#sim-speed'); $('#transit-sim').hidden = !t; if (!t) return;
  if (!sel.options.length) sel.append(...t.speeds.map((v) => h('option', { value: v }, v === 1 ? '1x (real time)' : v + 'x')));
  if (!st.simBusy) sel.value = t.speed;
  sel.disabled = reloading(); simAge();
}
const simAgeMs = () => Math.max(0, Date.parse(D.tracking.now) + Date.now() - D.trackAt - Date.parse(D.tracking.updated));
// while the clock runs fast the service sends every 10 s: ask again just after the next send, so the page shows it fresh and the age starts again from about 1 s
function followRounds() {
  if (!timer || !D.tracking?.updated || D.tracking.speed === 1) return;
  const a = simAgeMs();
  clearInterval(timer);
  timer = setTimeout(() => { timer = setInterval(refresh, 10000); refresh(); }, a < 10000 ? 11500 - a : a < 30000 ? 2000 : 10000); // past 10 s: that send is late, look again soon
}
function simAge() { // ages count from the server's clock: the visitor's may be wrong
  const t = D.tracking; if (!t || $('#app').hidden) return;
  const gone = Date.now() - D.trackAt, a = Math.round(simAgeMs() / 1000), ahead = Date.parse(t.simulated) - Date.parse(t.now) > 60000;
  $('#sim-age').classList.toggle('c-bad', !!st.simErr);
  $('#sim-age').textContent = st.simErr || (t.updated ? 'updated ' + (a < 60 ? a + 's' : Math.floor(a / 60) + ' min') + ' ago' : 'not updated yet') + (ahead ? ' \u00b7 simulated time ' + whenAt(new Date(Date.parse(t.simulated) + gone * t.speed).toISOString()) : '');
}
setInterval(simAge, 1000);
$('#sim-speed').addEventListener('change', async (e) => {
  st.simBusy = true; st.simErr = '';
  try {
    const res = await fetch(API + '/tracking/speed', { method: 'POST', credentials: 'omit', headers: { 'Content-Type': 'application/json', Accept: 'application/json', ...authHeaders() }, body: JSON.stringify({ speed: +e.target.value }) });
    if (res.status === 401) { signOut('Your session is no longer valid. Sign in again.'); return; }
    const j = await res.json().catch(() => ({}));
    if (res.ok) { D.tracking = j; D.trackAt = Date.now(); } else st.simErr = 'Speed not changed: ' + (j.error || 'HTTP ' + res.status);
  } catch (err) { st.simErr = 'Speed not changed: ' + err.message; }
  finally { st.simBusy = false; }
  renderSim();
});
// the simulated provider: a delay or an arrival is saved as an event; the production's tracking service sends it to SCO within about 10 seconds, and the next refreshes bring it back
async function simulate(uid, event) {
  st.sim = { uid, text: 'Sending\u2026' }; renderTransit();
  try {
    const res = await fetch(API + '/shipments/' + encodeURIComponent(uid) + '/simulate', { method: 'POST', credentials: 'omit', headers: { 'Content-Type': 'application/json', Accept: 'application/json', ...authHeaders() }, body: JSON.stringify({ event }) });
    if (res.status === 401) { signOut('Your session is no longer valid. Sign in again.'); return; }
    const j = await res.json().catch(() => ({}));
    st.sim = res.ok ? { uid, text: 'Sent to the tracking provider. The page updates within about 20 seconds.' } : { uid, bad: true, text: (j.error || 'HTTP ' + res.status) + '.' };
  } catch (e) { st.sim = { uid, bad: true, text: 'Could not send it: ' + e.message }; }
  renderTransit(); document.querySelector('#transit-detail [data-try="' + event + '"]')?.focus({ preventScroll: true });
  if (st.sim.bad) return;
  setTimeout(refresh, 8000); setTimeout(refresh, 18000);
}
// the picked shipment: its trip, what it carries and the late store orders short of that (the Today brief's own allocation)
function renderShip(x) {
  const box = $('#transit-detail'); box.hidden = !x;
  if (!x) { box.replaceChildren(); return; }
  const by = D.err.brief ? null : D.brief?.lateOrders?.byShipment, W = by?.[x.uid] || [], km = (v) => n0(Math.round(v)) + ' km';
  const miss = (c) => W.reduce((a, o) => a + (o.short.find((p) => p.productId === c.productId)?.missing || 0), 0);
  const fact = (t, ...v) => h('div', null, h('dt', null, t), h('dd', null, ...v));
  box.replaceChildren(
    h('div', { class: 'head' }, h('h3', null, x.supplier + ' to ' + x.warehouse), h('button', { type: 'button', class: 'btn', onclick: () => pickShip(x.uid) }, 'Show all shipments')),
    h('dl', null,
      fact('From', x.origin ? x.origin.city || x.origin.name : 'not in the data'),
      fact('Left', x.kmLeft == null ? 'position not in the data' : km(x.kmLeft) + (x.kmTotal ? ' of ' + km(x.kmTotal) : '') + (x.transportMode ? ', ' + x.transportMode.toLowerCase() : '')),
      trackNote(x) ? fact('Now', trackNote(x)) : null,
      fact('Promised', x.promised ? dMon(x.promised) : 'no date', x.late ? h('span', { class: 'c-bad' }, x.daysLate > 0 ? ', ' + x.daysLate + (x.daysLate === 1 ? ' day late' : ' days late') : ', late today') : ''),
      fact('Estimated arrival', x.tracking?.eta ? whenAt(x.tracking.eta) : x.eta ? dMon(x.eta) : 'not in the data')),
    x.tracking ? h('div', { class: 'trk' }, h('h4', null, x.tracking.simulated ? 'Tracking (simulated, ' + x.tracking.provider + ')' : 'Tracking (' + (x.tracking.provider || 'provider') + ')'),
      h('ul', { class: 'ms' }, x.tracking.milestones.map((m) => h('li', null, h('time', { datetime: m.at }, whenAt(m.at)), m.text))),
      x.tracking.simulated ? h('p', { class: 'try' }, h('b', null, 'Try it: '), h('button', { type: 'button', class: 'btn', 'data-try': 'delay', disabled: x.tracking.atDock || reloading(), onclick: () => simulate(x.uid, 'delay') }, 'Delay it 12 hours'),
        h('button', { type: 'button', class: 'btn', 'data-try': 'arrive', disabled: x.tracking.atDock || reloading(), onclick: () => simulate(x.uid, 'arrive') }, 'It arrives now'),
        x.tracking.atDock ? h('span', { class: 'muted', role: 'status' }, 'At the dock: the goods are not received here.') : st.sim?.uid === x.uid ? h('span', { class: st.sim.bad ? 'c-bad' : 'c-ok', role: 'status' }, st.sim.text) : null) : null) : null,
    h('p', null, h('b', null, 'Carries '), x.components.map((c) => c.name + ' ' + n0(Math.round(c.quantity)) + (miss(c) ? ' (the orders below miss ' + n0(Math.ceil(miss(c))) + ')' : '')).join(', ') || 'nothing in the data'),
    h('p', null, h('b', null, !by ? 'The store orders could not be loaded.' : W.length ? W.length + ' late store order' + (W.length === 1 ? ' waits' : 's wait') + ' for what it carries' : 'No late store order waits for what it carries.')),
    W.length ? h('ul', null, ...W.map((o) => h('li', null, o.label, h('small', null, (o.daysLate > 0 ? o.daysLate + ' d late \u00b7 ' : '') + 'misses ' + o.short.map((p) => n0(Math.ceil(p.missing)) + ' ' + p.name).join(', '))))) : '');
}
function pickShip(uid) {
  st.ship = st.ship === uid ? null : uid; st.view = null;
  renderTransit(); labelCells();
  document.querySelector('#transit button[data-ship="' + CSS.escape(uid) + '"]')?.focus({ preventScroll: true }); // the row was drawn again
  const r = $('#transit-detail').getBoundingClientRect();
  if (st.ship && (r.top < 0 || r.bottom > innerHeight)) $('#transit').scrollIntoView({ block: 'start' });
}
// the nearest point within a finger's reach: the dots are too small to hit on a phone
$('#transit-map').addEventListener('click', (e) => {
  if (mapDragged) return;
  const near = [...document.querySelectorAll('#transit-map [data-ship]')].map((c) => { const r = c.getBoundingClientRect(); return [Math.hypot(r.x + r.width / 2 - e.clientX, r.y + r.height / 2 - e.clientY), c.dataset.ship]; }).sort((a, b) => a[0] - b[0])[0];
  if (near && near[0] <= 22) pickShip(near[1]);
});
$('#transit-more').addEventListener('click', () => setState({ allTransit: !st.allTransit }));

function renderWarehouses() {
  const el = $('#warehouses'), LIMIT = 10, tq = st.tq.trim().toLowerCase(), key = KEY[st.sort];
  $('#countries').replaceChildren(...['ALL', ...new Set(D.whs.map((w) => w.country).sort())].map((c) =>
    h('button', { type: 'button', 'aria-pressed': String(c === st.country), onclick: () => setState({ country: c }) }, c === 'ALL' ? 'All' : c)));
  const listed = D.whs.filter((w) => match(w, tq) && (st.country === 'ALL' || w.country === st.country))
    .sort((a, b) => { const x = key(a), y = key(b); return (typeof x === 'string' ? x.localeCompare(y) : x - y) * st.dir || a.name.localeCompare(b.name); });
  const shown = st.allWh ? listed : listed.slice(0, LIMIT);
  $('#wh-sub').textContent = (st.sort === 'urgency' ? 'Most urgent first (humidity alerts, expired lots, late deliveries)' : 'Sorted by ' + COLS.find((c) => c[0] === st.sort)[1].toLowerCase())
    + ' \u00b7 ' + listed.length + ' of ' + D.whs.length + ' \u00b7 View filters the dashboard';
  $('#wh-cols').replaceChildren(...COLS.map(([k, label, num]) => h('th', { scope: 'col', class: num ? 'num' : '', 'aria-sort': k === st.sort ? (st.dir < 0 ? 'descending' : 'ascending') : 'none' },
    h('button', { type: 'button', onclick: () => setState({ sort: k, dir: k === st.sort ? -st.dir : (k === 'name' ? 1 : -1) }) }, label + (k === st.sort ? (st.dir < 0 ? ' \u2193' : ' \u2191') : '')))),
    h('th', { scope: 'col' }, h('span', { class: 'sr' }, 'Action')));
  el.querySelector('tbody').replaceChildren(...shown.map((w) => { const sel = w.warehouseId === st.wh, lc = lateCls(w.lateRate);
    return h('tr', { class: sel ? 'sel' : '' },
      h('th', { scope: 'row' }, h('b', null, w.name), h('small', null, w.city + ', ' + w.country)), h('td', null, w.zones),
      h('td', null, humCell(w)),
      h('td', { class: 'num ' + (w.expired ? 'c-bad' : '') }, h('b', null, w.expired)), h('td', { class: 'num' }, w.critical),
      h('td', { class: 'num c-' + lc }, h('b', null, r1(w.lateRate) + '%' + (lc === 'bad' ? ' \u25b2' : ''))),
      h('td', { class: 'num ' + (level(w.avgDelayDays, D.defs.delay) ? 'c-' + level(w.avgDelayDays, D.defs.delay) : '') }, (w.avgDelayDays > 0 ? '+' : '') + r1(w.avgDelayDays) + ' d'),
      h('td', { class: 'num', title: fillTip(w) }, fillCell(w)), h('td', { class: 'num' }, w.openIssues),
      h('td', { class: 'num' }, h('button', { type: 'button', class: 'btn' + (sel ? ' sel' : ''), 'aria-pressed': String(sel), 'aria-label': (sel ? 'Back to all warehouses from ' : 'Show ') + w.name,
        onclick: () => { pickWh(sel ? 'ALL' : w.warehouseId); if (!sel) $('#overview').scrollIntoView({ behavior: 'smooth' }); } }, sel ? 'Showing' : 'View')));
  }));
  el.querySelector('.empty').hidden = listed.length > 0;
  const more = $('#wh-more'); more.hidden = listed.length <= LIMIT;
  more.textContent = st.allWh ? 'Show first ' + LIMIT : 'Show all (' + listed.length + ')';
  more.onclick = () => setState({ allWh: !st.allWh });
}

// ---- static controls ----
$('#wh-q').addEventListener('input', (e) => setState({ tq: e.target.value }));
// ---- theme: System (follows the device), Light, Dark, Xmas, Nakatomi. Saved in 'fh-theme'; no value = System. index.html sets the same classes before the first paint ----
const THEMES = [['system', 'System'], ['light', 'Light'], ['dark', 'Dark'], ['xmas', 'Xmas'], ['nakatomi', 'Nakatomi']];
const lightOS = matchMedia('(prefers-color-scheme: light)'), still = matchMedia('(prefers-reduced-motion: reduce)');
const themeSaved = () => { const t = localStorage.getItem('fh-theme'); return THEMES.some((x) => x[0] === t) ? t : 'system'; };
const themeNow = () => { const t = themeSaved(); return t === 'system' ? (lightOS.matches ? 'light' : 'dark') : t; };
const fxTheme = () => { const t = themeNow(); return t === 'xmas' || t === 'nakatomi' ? t : ''; }; // the themes with icons on the map and falling snow or paper
// the falling snow (Xmas) or paper (Nakatomi): one canvas behind the page, half size and 30 frames a second (soft snow, and the page stays idle). The loop runs only when it has something to show: this theme, switched on, tab visible, no reduced motion
const fx = { cv: $('#fx'), id: 0, t: 0, f: [] }, snowOn = () => localStorage.getItem('fh-snow') !== 'off';
function fxSync() {
  const kind = fxTheme(), go = kind && snowOn() && !document.hidden && !still.matches;
  $('#snow').hidden = !kind || still.matches; $('#snow').textContent = (kind === 'nakatomi' ? 'Falling paper' : 'Snow') + ': ' + (snowOn() ? 'on' : 'off');
  if (!go) { cancelAnimationFrame(fx.id); fx.id = 0; fx.cv.hidden = true; return; }
  if (fx.id) return;
  fx.cv.hidden = false; fxSize(); fx.t = -99;
  fx.f = Array.from({ length: innerWidth < 640 ? 25 : 60 }, () => ({ x: Math.random() * fx.cv.width, y: Math.random() * fx.cv.height, r: 0.8 + Math.random() * 1.4, v: 0.015 + Math.random() * 0.02, p: Math.random() * 6.3 }));
  fx.id = requestAnimationFrame(fxTick);
}
const fxSize = () => { fx.cv.width = innerWidth >> 1; fx.cv.height = innerHeight >> 1; };
function fxTick(now) {
  if (now - fx.t < 30) { fx.id = requestAnimationFrame(fxTick); return; }
  const c = fx.cv, g = c.getContext('2d'), dt = Math.min(80, now - (fx.t || now)), paper = document.documentElement.classList.contains('t-nakatomi');
  fx.t = now; g.clearRect(0, 0, c.width, c.height); g.fillStyle = paper ? 'rgba(226,232,242,.8)' : 'rgba(255,255,255,.85)'; g.beginPath();
  for (const f of fx.f) {
    f.y += f.v * dt * (paper ? 1.3 : 1); f.x += Math.sin(now / 1200 + f.p) * 0.3; if (f.y > c.height + 10) { f.y = -10; f.x = Math.random() * c.width; }
    if (paper) { const a = now / 700 + f.p; g.setTransform(Math.cos(a), Math.sin(a), -Math.sin(a), Math.cos(a), f.x, f.y); g.rect(-2.5, -3, 5, 6 * Math.abs(Math.cos(a * 1.7)) + 1); g.fill(); g.beginPath(); }
    else { g.moveTo(f.x + f.r, f.y); g.arc(f.x, f.y, f.r, 0, 6.3); }
  }
  if (paper) g.setTransform(1, 0, 0, 1, 0, 0); else g.fill();
  fx.id = requestAnimationFrame(fxTick);
}
function applyTheme() {
  const t = themeNow(), c = document.documentElement.classList;
  c.remove('t-light', 't-dark', 't-xmas', 't-nakatomi'); c.add(t === 'light' ? 't-light' : 't-dark'); if (fxTheme()) c.add('t-' + t);
  $('#theme').value = themeSaved(); fxSync();
}
$('#theme').replaceChildren(...THEMES.map(([v, l]) => h('option', { value: v }, l)));
$('#theme').addEventListener('change', (e) => { if (e.target.value === 'system') localStorage.removeItem('fh-theme'); else localStorage.setItem('fh-theme', e.target.value); applyTheme(); render(); }); // render: the SVG strokes and the map icons read the theme
lightOS.addEventListener('change', () => { if (themeSaved() === 'system') { applyTheme(); render(); } });
still.addEventListener('change', fxSync); document.addEventListener('visibilitychange', fxSync);
addEventListener('resize', fxSize);
addEventListener('scroll', () => { // Nakatomi: how far down the page is (0 to 1); the CSS darkens Hans with it
  if (fxTheme() === 'nakatomi') $('#nak').style.setProperty('--p', Math.min(1, Math.max(0, scrollY / (document.documentElement.scrollHeight - innerHeight || 1))).toFixed(3));
}, { passive: true });
$('#snow').addEventListener('click', () => { localStorage.setItem('fh-snow', snowOn() ? 'off' : 'on'); fxSync(); });
applyTheme();

// sidebar: in-page links, the one for the section in view is marked current
const NAV = [['today', 'Today', I.bell], ['overview', 'Overview', I.grid], ['orders', 'Store orders', I.box], ['suppliers', 'Suppliers', I.truck], ['humidity', 'Humidity', I.drop], ['expiry', 'Expiry', I.clock], ['issues', 'Issues', I.bell], ['transit', 'In transit', I.truck], ['warehouses', 'Warehouses', I.home]];
$('#nav').replaceChildren(...NAV.map(([id, label, ic]) => h('li', null, h('a', { href: '#' + id, 'data-id': id }, h('span', { class: 'ic' }, icon(ic, 15)), label))));
function markNav(id) {
  for (const a of document.querySelectorAll('#nav a')) {
    const on = a.dataset.id === id, n = $('#nav');
    if (on && a.getAttribute('aria-current') !== 'true') n.scrollLeft += a.getBoundingClientRect().left - n.getBoundingClientRect().left - 40; // small screens: keep it in the bar's view
    a.setAttribute('aria-current', String(on));
  }
}
// current = the lowest section whose top has passed the top area (first card of a row wins a tie);
// at the very bottom the last section that is on screen. A clicked link wins until scrolling settles.
let clicked = null, settle_ = 0;
function trackNav() {
  if (clicked) return;
  let cur = NAV[0][0], best = -Infinity;
  for (const [id] of NAV) { const t = document.getElementById(id).getBoundingClientRect().top; if (t <= 140 && t > best + 4) { best = t; cur = id; } }
  if (innerHeight + scrollY >= document.documentElement.scrollHeight - 4) {
    const last = [...NAV].reverse().find(([id]) => document.getElementById(id).getBoundingClientRect().top < innerHeight * 0.6);
    if (last) cur = last[0];
  }
  markNav(cur);
}
addEventListener('scroll', () => {
  clearTimeout(settle_);
  settle_ = setTimeout(() => { clicked = null; }, 200); // scrolling stopped: back to position tracking
  requestAnimationFrame(trackNav);
}, { passive: true });
document.querySelector('#nav').addEventListener('click', (e) => { const a = e.target.closest('a'); if (a) { clicked = a.dataset.id; markNav(clicked); } });

if (sessionStorage.getItem('cc-auth')) enter(); else showGate();
