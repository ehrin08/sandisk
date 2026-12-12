// San on your phone. Chats with Gemini straight from the phone and syncs memory, reminders, notes and
// the latest chat with the flash drive through an encrypted secret GitHub Gist (see SanChat\lib\phonesync.ps1).
// Everything secret stays in this browser's storage on this phone; the gist only holds ciphertext.
'use strict';

const SYNC_FILE = 'san-sync.json';
const KDF_ROUNDS = 200000;
const RECENT_TURNS = 10;
const DEFAULTS = {
  bot_name: 'San',
  system_prompt: 'You are San, a chill, witty AI that lives on a SanDisk flash drive. Keep replies short and conversational.',
  model: 'gemini-3.8-flash',
  fallback_models: ['gemini-3-flash-preview', 'gemini-2.5-flash'],
  fast_model: 'gemini-flash-lite-latest',
  weather_city: '',
  dataset: true
};

// ---------- state (localStorage) ----------
const store = {
  get(k, d) { try { const v = localStorage.getItem('san.' + k); return v === null ? d : JSON.parse(v); } catch { return d; } },
  set(k, v) { localStorage.setItem('san.' + k, JSON.stringify(v)); },
  del(k) { localStorage.removeItem('san.' + k); }
};
const S = {
  get secrets() { return store.get('secrets', null); },          // { k: gemini key, t: github token, g: gist id, p: passphrase }
  get settings() { return Object.assign({}, DEFAULTS, store.get('settings', {})); },
  get facts() { return store.get('facts', []); },
  get reminders() { return store.get('reminders', []); },
  get notes() { return store.get('notes', []); },
  get recent() { return store.get('recent', { at: '', turns: [] }); },
  get base() { return store.get('base', null); },
  get datasetQueue() { return store.get('datasetQueue', []); },
  get practice() { return store.get('practice', { last: '', days: [], asked: [] }); }
};

// ---------- small helpers ----------
const $ = (id) => document.getElementById(id);
const enc = new TextEncoder();
const dec = new TextDecoder();
function b64(bytes) { let s = ''; bytes.forEach((b) => { s += String.fromCharCode(b); }); return btoa(s); }
function unb64(str) { const s = atob(str); const out = new Uint8Array(s.length); for (let i = 0; i < s.length; i++) out[i] = s.charCodeAt(i); return out; }
function b64urlDecode(str) { str = str.replace(/-/g, '+').replace(/_/g, '/'); while (str.length % 4) str += '='; return dec.decode(unb64(str)); }
function esc(s) { return String(s).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c])); }
function nowIso() { return new Date().toISOString(); }
function pad(n) { return String(n).padStart(2, '0'); }
function stamp(d = new Date()) { return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())} ${pad(d.getHours())}:${pad(d.getMinutes())}`; }
function todayStr(d = new Date()) { return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}`; }
function localIso(d = new Date()) { return `${todayStr(d)}T${pad(d.getHours())}:${pad(d.getMinutes())}:${pad(d.getSeconds())}`; }
function newId() { return Array.from(crypto.getRandomValues(new Uint8Array(4)), (b) => b.toString(16).padStart(2, '0')).join(''); }
function newDatasetId() { const d = new Date(); return `${d.getFullYear()}${pad(d.getMonth() + 1)}${pad(d.getDate())}${pad(d.getHours())}${pad(d.getMinutes())}${pad(d.getSeconds())}-${newId().slice(0, 6)}`; }
function fmtDue(iso) {
  const d = new Date(iso); if (isNaN(d)) return iso;
  const today = new Date(); today.setHours(0, 0, 0, 0);
  const day = new Date(d); day.setHours(0, 0, 0, 0);
  const diff = Math.round((day - today) / 86400000);
  const time = d.toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' }).toLowerCase();
  if (diff === 0) return 'today ' + time;
  if (diff === 1) return 'tomorrow ' + time;
  return d.toLocaleDateString([], { weekday: 'short', month: 'short', day: 'numeric' }) + ' ' + time;
}
let toastTimer;
function toast(text) {
  const t = $('toast'); t.textContent = text; t.hidden = false;
  clearTimeout(toastTimer); toastTimer = setTimeout(() => { t.hidden = true; }, 2600);
}
function setStatus(text, kind = '') { const s = $('status'); s.textContent = text; s.className = 'status ' + kind; }

// ---------- crypto: same box as secure.ps1 (PBKDF2-SHA256 200k -> AES-256-CBC + HMAC-SHA256 over iv+data) ----------
async function keyMaterial(pass, salt) {
  const base = await crypto.subtle.importKey('raw', enc.encode(pass), 'PBKDF2', false, ['deriveBits']);
  const bits = await crypto.subtle.deriveBits({ name: 'PBKDF2', hash: 'SHA-256', salt, iterations: KDF_ROUNDS }, base, 512);
  const km = new Uint8Array(bits);
  const aes = await crypto.subtle.importKey('raw', km.slice(0, 32), 'AES-CBC', false, ['encrypt', 'decrypt']);
  const mac = await crypto.subtle.importKey('raw', km.slice(32, 64), { name: 'HMAC', hash: 'SHA-256' }, false, ['sign', 'verify']);
  return { aes, mac };
}
function concat(a, b) { const o = new Uint8Array(a.length + b.length); o.set(a, 0); o.set(b, a.length); return o; }
async function protect(text, pass) {
  const salt = crypto.getRandomValues(new Uint8Array(16));
  const iv = crypto.getRandomValues(new Uint8Array(16));
  const k = await keyMaterial(pass, salt);
  const data = new Uint8Array(await crypto.subtle.encrypt({ name: 'AES-CBC', iv }, k.aes, enc.encode(text)));
  const mac = new Uint8Array(await crypto.subtle.sign('HMAC', k.mac, concat(iv, data)));
  return { v: 1, salt: b64(salt), iv: b64(iv), data: b64(data), mac: b64(mac) };
}
// The plain text, or null if the passphrase is wrong or the data was changed.
async function unprotect(box, pass) {
  try {
    const salt = unb64(box.salt), iv = unb64(box.iv), data = unb64(box.data), mac = unb64(box.mac);
    const k = await keyMaterial(pass, salt);
    if (!(await crypto.subtle.verify('HMAC', k.mac, mac, concat(iv, data)))) return null;
    return dec.decode(await crypto.subtle.decrypt({ name: 'AES-CBC', iv }, k.aes, data));
  } catch { return null; }
}

// ---------- GitHub Gist ----------
async function gist(method, path, body, token) {
  let r;
  try {
    r = await fetch('https://api.github.com' + path, {
      method,
      headers: { Authorization: 'Bearer ' + token, Accept: 'application/vnd.github+json', 'X-GitHub-Api-Version': '2022-11-28',
                 ...(body ? { 'Content-Type': 'application/json' } : {}) },
      body: body ? JSON.stringify(body) : undefined,
      cache: 'no-store'
    });
  } catch { throw new Error("Couldn't reach GitHub (no internet?)"); }
  const json = await r.json().catch(() => null);
  if (r.ok) return json;
  if (r.status === 401) throw new Error('GitHub says the token is wrong or expired.');
  if (r.status === 403) throw new Error('GitHub refused it: the token needs the "gist" permission.');
  if (r.status === 404) throw new Error("GitHub can't find the sync gist.");
  throw new Error(`GitHub error ${r.status}: ${(json && json.message) || r.statusText}`);
}
async function readRemote(sec) {
  const g = await gist('GET', '/gists/' + sec.g, null, sec.t);
  const f = g.files && g.files[SYNC_FILE];
  if (!f) return null;
  let content = f.content;
  if (f.truncated) content = await (await fetch(f.raw_url, { cache: 'no-store' })).text();
  let box = null; try { box = JSON.parse(content); } catch { /* empty */ }
  if (!box || !box.data) return null;
  const plain = await unprotect(box, sec.p);
  if (plain === null) throw new Error("The sync passphrase doesn't open the data in the gist.");
  return JSON.parse(plain);
}
async function writeRemote(sec, data) {
  const box = await protect(JSON.stringify(data), sec.p);
  box.app = 'san-sync';
  await gist('PATCH', '/gists/' + sec.g, { files: { [SYNC_FILE]: { content: JSON.stringify(box) } } }, sec.t);
}

// ---------- three-way merge (same rules as Merge-SanSyncData) ----------
function mergeList(base, local, remote, key) {
  const inBase = new Set((base || []).filter((x) => x != null).map(key));
  const inLocal = new Set((local || []).filter((x) => x != null).map(key));
  const inRemote = new Set((remote || []).filter((x) => x != null).map(key));
  const seen = new Set(); const out = [];
  for (const x of [...(remote || []), ...(local || [])]) {
    if (x == null) continue;
    const k = key(x);
    if (seen.has(k)) continue;
    seen.add(k);
    if (inBase.has(k) && (!inLocal.has(k) || !inRemote.has(k))) continue;   // deleted on one side
    out.push(x);
  }
  return out;
}
function mergeData(base, local, remote) {
  base = base || { facts: [], reminders: [], notes: [] };
  remote = remote || { facts: [], reminders: [], notes: [], recent: { at: '', turns: [] } };
  let facts = mergeList(base.facts, local.facts, remote.facts, (f) => String(f).toLowerCase());
  if (facts.length > 50) facts = facts.slice(facts.length - 50);
  const notes = mergeList(base.notes, local.notes, remote.notes, (n) => String(n));
  const doneIds = new Set([...(local.reminders || []), ...(remote.reminders || [])].filter((r) => r && r.done).map((r) => String(r.id)));
  const reminders = mergeList(base.reminders, local.reminders, remote.reminders, (r) => String(r.id))
    .map((r) => Object.assign({}, r, doneIds.has(String(r.id)) ? { done: true } : {}));
  const la = local.recent && local.recent.at, ra = remote.recent && remote.recent.at;
  const recent = ra && (!la || new Date(ra) > new Date(la)) ? remote.recent : local.recent;
  return { facts, notes, reminders, recent };
}

// ---------- sync ----------
let syncing = null;
let syncAgain = false;
async function syncNow({ quiet = false } = {}) {
  const sec = S.secrets;
  if (!sec || !sec.g) { if (!quiet) toast('Sync is not set up yet.'); return false; }
  if (syncing) { syncAgain = true; return syncing; }
  $('syncBtn').classList.add('spin');
  syncing = (async () => {
    try {
      const remote = await readRemote(sec);
      const local = { facts: S.facts, reminders: S.reminders, notes: S.notes, recent: S.recent };
      const merged = mergeData(S.base, local, remote);
      if (remote && remote.settings) store.set('settings', remote.settings);
      const gotRecent = (merged.recent.at || '') !== (local.recent.at || '');
      const newFacts = merged.facts.length - local.facts.length;
      store.set('facts', merged.facts); store.set('notes', merged.notes);
      store.set('reminders', merged.reminders); store.set('recent', merged.recent);
      const acked = new Set((remote && remote.dataset_acked) || []);
      const seenE = new Set();
      const inbox = [];
      for (const item of [...((remote && remote.dataset_inbox) || []), ...S.datasetQueue]) {
        if (!item || !item.eid || acked.has(item.eid) || seenE.has(item.eid)) continue;
        seenE.add(item.eid); inbox.push(item);
      }
      store.set('datasetQueue', S.datasetQueue.filter((item) => item && item.eid && !acked.has(item.eid)));
      await writeRemote(sec, { v: 1, updated: nowIso(), by: 'phone', facts: merged.facts, notes: merged.notes,
                               reminders: merged.reminders, recent: merged.recent, settings: S.settings,
                               dataset_inbox: inbox, dataset_acked: [...acked].slice(-200) });
      store.set('base', { facts: merged.facts, notes: merged.notes, reminders: merged.reminders });
      store.set('lastSync', nowIso());
      applySettings();
      if (gotRecent && !busy) { loadHistoryFromRecent(); renderChat(); addNote('Picked up the chat from your drive.'); }
      if (!quiet) toast(newFacts > 0 ? `Synced: ${newFacts} new thing(s) San remembers.` : 'Synced with your drive.');
      setStatus(lastSyncText());
      return true;
    } catch (e) {
      if (!quiet) toast(e.message); setStatus('sync failed', 'err');
      return false;
    } finally {
      $('syncBtn').classList.remove('spin');
      syncing = null;
      if (syncAgain) { syncAgain = false; setTimeout(() => syncNow({ quiet: true }), 500); }
    }
  })();
  return syncing;
}
let syncTimer;
function syncSoon() { clearTimeout(syncTimer); syncTimer = setTimeout(() => syncNow({ quiet: true }), 4000); }
function lastSyncText() {
  const t = store.get('lastSync', null);
  if (!t) return 'not synced yet';
  const mins = Math.round((Date.now() - new Date(t)) / 60000);
  return mins < 1 ? 'synced just now' : mins < 60 ? `synced ${mins} min ago` : `synced ${fmtDue(t)}`;
}

// ---------- tools San can use on the phone ----------
const TOOLS = [{ functionDeclarations: [
  { name: 'remember', description: 'Remember a lasting fact about the user (name, likes, goals, projects). Synced to the flash drive.',
    parameters: { type: 'OBJECT', properties: { fact: { type: 'STRING', description: 'A short fact' } }, required: ['fact'] } },
  { name: 'set_reminder', description: 'Set a reminder. It shows in San on the phone and on the PC.',
    parameters: { type: 'OBJECT', properties: {
      when: { type: 'STRING', description: 'Local date and time, ISO 8601 without timezone, e.g. 2026-12-05T17:00' },
      text: { type: 'STRING', description: 'What to remind about' } }, required: ['when', 'text'] } },
  { name: 'cancel_reminder', description: 'Cancel a reminder by its id.',
    parameters: { type: 'OBJECT', properties: { id: { type: 'STRING' } }, required: ['id'] } },
  { name: 'save_note', description: "Save a note for the user (goes to notes.txt on the drive).",
    parameters: { type: 'OBJECT', properties: { text: { type: 'STRING', description: 'The note' } }, required: ['text'] } }
] }];

function runTool(name, a) {
  a = a || {};
  if (name === 'remember') {
    const fact = String(a.fact || '').replace(/\s+/g, ' ').trim().slice(0, 200);
    if (!fact) return { result: 'nothing to remember' };
    const facts = S.facts;
    if (facts.some((f) => f.toLowerCase() === fact.toLowerCase())) return { result: 'already remembered' };
    facts.push(fact); while (facts.length > 50) facts.shift();
    store.set('facts', facts); syncSoon();
    return { result: 'saved' };
  }
  if (name === 'set_reminder') {
    const text = String(a.text || '').replace(/\s+/g, ' ').trim().slice(0, 200);
    const due = new Date(a.when);
    if (!text) return { error: 'what should I remind you about?' };
    if (isNaN(due)) return { error: `couldn't read the time '${a.when}'` };
    if (due < Date.now() - 30000) return { error: 'that time has already passed' };
    const list = S.reminders.filter((r) => !r.done);
    list.push({ id: newId(), due: due.toISOString(), text, made: nowIso(), done: false });
    store.set('reminders', list); syncSoon(); askNotify();
    return { result: `reminder set for ${fmtDue(due.toISOString())}: ${text}` };
  }
  if (name === 'cancel_reminder') {
    const list = S.reminders; const before = list.length;
    const left = list.filter((r) => String(r.id) !== String(a.id));
    if (left.length === before) return { error: 'no reminder with that id' };
    store.set('reminders', left); syncSoon();
    return { result: 'cancelled' };
  }
  if (name === 'save_note') {
    const text = String(a.text || '').trim();
    if (!text) return { error: 'empty note' };
    const notes = S.notes; notes.push(`[${stamp()}] ${text}`); store.set('notes', notes); syncSoon();
    return { result: 'saved to notes' };
  }
  return { error: 'unknown tool ' + name };
}

function systemText() {
  const st = S.settings;
  let s = st.system_prompt.replace(/This is a plain terminal chat[^.]*\./i, '').trim();
  s += '\n\nRight now you are San\'s phone app (a web app on the user\'s phone, no access to a PC). Light markdown is fine: short lists, bold, code blocks. Keep replies short; it is a phone screen.';
  s += '\nIt is now ' + new Date().toLocaleString([], { weekday: 'long', year: 'numeric', month: 'long', day: 'numeric', hour: 'numeric', minute: '2-digit' }) + '.';
  if (st.weather_city) s += ` The user lives in or near ${st.weather_city}.`;
  s += '\nYou can remember facts, set and cancel reminders and save notes; they sync to the flash drive. When the user shares something lasting about themselves, call remember with a short fact. Don\'t announce every memory.';
  const rem = S.reminders.filter((r) => !r.done).sort((a, b) => new Date(a.due) - new Date(b.due)).slice(0, 8);
  if (rem.length) s += '\nReminders set: ' + rem.map((r) => `${r.text} at ${fmtDue(r.due)} (id ${r.id})`).join('; ') + '.';
  const facts = S.facts;
  if (facts.length) s += '\n\nWhat you remember about the user:\n' + facts.map((f) => '- ' + f).join('\n');
  return s;
}

// ---------- Gemini ----------
let convo = [];        // Gemini contents for this chat (text, tool calls, tool results)
let busy = false;
const resting = {};      // model -> time it may be tried again

function modelOrder() {
  const st = S.settings;
  const list = [st.model, ...(st.fallback_models || [])].filter((m, i, a) => m && a.indexOf(m) === i);
  const now = Date.now();
  return [...list.filter((m) => !(resting[m] > now)), ...list.filter((m) => resting[m] > now)];
}

async function streamOnce(onText) {
  const sec = S.secrets;
  const body = JSON.stringify({ systemInstruction: { parts: [{ text: systemText() }] }, contents: convo, tools: TOOLS });
  const models = modelOrder();
  let resp = null, used = null, lastErr = '';
  for (let i = 0; i < models.length; i++) {
    const m = models[i];
    try {
      resp = await fetch(`https://generativelanguage.googleapis.com/v1beta/models/${encodeURIComponent(m)}:streamGenerateContent?alt=sse`, {
        method: 'POST', headers: { 'Content-Type': 'application/json', 'x-goog-api-key': sec.k }, body
      });
    } catch { return { ok: false, offline: true, error: 'No internet right now. Your message is still in the box, send it again when you are back online.' }; }
    if (resp.ok) { used = m; break; }
    const j = await resp.json().catch(() => null);
    lastErr = (j && j.error && j.error.message) || resp.statusText;
    const code = resp.status;
    if (code === 429) resting[m] = Date.now() + (/per day|daily/i.test(lastErr) ? 6 * 3600e3 : 60e3);
    else if (code === 404) resting[m] = Date.now() + 86400e3;
    else if (code >= 500) resting[m] = Date.now() + 120e3;
    if (![404, 429, 500, 503, 504].includes(code) || i === models.length - 1) {
      let hint = '';
      if (code === 400 && /API key/i.test(lastErr)) hint = ' Your Gemini key looks wrong: Menu > Settings.';
      if (code === 429) hint = ' Free-tier limit reached; try again later.';
      return { ok: false, error: `Gemini error ${code}: ${lastErr}${hint}` };
    }
  }
  const reader = resp.body.getReader();
  let buf = '', text = '';
  const parts = [];
  for (;;) {
    const { value, done } = await reader.read();
    if (done) break;
    buf += dec.decode(value, { stream: true });
    let nl;
    while ((nl = buf.indexOf('\n')) >= 0) {
      const line = buf.slice(0, nl).trim(); buf = buf.slice(nl + 1);
      if (!line.startsWith('data:')) continue;
      let chunk; try { chunk = JSON.parse(line.slice(5)); } catch { continue; }
      const c = chunk.candidates && chunk.candidates[0];
      for (const p of (c && c.content && c.content.parts) || []) {
        if (p.thought) continue;
        if (p.functionCall) parts.push(p);
        else if (typeof p.text === 'string') { text += p.text; onText(text); }
      }
    }
  }
  if (text) parts.unshift({ text });
  return { ok: true, parts, text, model: used };
}

async function callGeminiOnce(contents, sysText, withTools = false) {
  const sec = S.secrets;
  const payload = { systemInstruction: { parts: [{ text: sysText }] }, contents };
  if (withTools) payload.tools = TOOLS;
  const body = JSON.stringify(payload);
  const models = modelOrder();
  let resp = null, used = null, lastErr = '';
  for (let i = 0; i < models.length; i++) {
    const m = models[i];
    try {
      resp = await fetch(`https://generativelanguage.googleapis.com/v1beta/models/${encodeURIComponent(m)}:generateContent`, {
        method: 'POST', headers: { 'Content-Type': 'application/json', 'x-goog-api-key': sec.k }, body
      });
    } catch { return { ok: false, offline: true, error: 'No internet right now.' }; }
    if (resp.ok) { used = m; break; }
    const j = await resp.json().catch(() => null);
    lastErr = (j && j.error && j.error.message) || resp.statusText;
    const code = resp.status;
    if (code === 429) resting[m] = Date.now() + (/per day|daily/i.test(lastErr) ? 6 * 3600e3 : 60e3);
    else if (code === 404) resting[m] = Date.now() + 86400e3;
    else if (code >= 500) resting[m] = Date.now() + 120e3;
    if (![404, 429, 500, 503, 504].includes(code) || i === models.length - 1) {
      return { ok: false, error: `Gemini error ${code}: ${lastErr}` };
    }
  }
  const j = await resp.json().catch(() => null);
  const parts = (j && j.candidates && j.candidates[0] && j.candidates[0].content && j.candidates[0].content.parts) || [];
  const text = parts.filter((p) => typeof p.text === 'string' && !p.thought).map((p) => p.text).join('').trim();
  if (!text) return { ok: false, error: 'Gemini sent an empty reply.' };
  return { ok: true, text, model: used };
}

// ---------- dataset (logged locally on phone, synced encrypted to drive) ----------
function logDatasetEntry(userText, replyText, ctxTurns, source = 'phone') {
  if (S.settings.dataset === false) return null;
  const u = String(userText || '').trim(), a = String(replyText || '').trim();
  if (!u || !a) return null;
  const id = newDatasetId();
  let ctx = (ctxTurns || []).slice(-6);
  while (ctx.length && ctx[0].role !== 'user') ctx = ctx.slice(1);
  const q = S.datasetQueue;
  q.push({ eid: id, type: 'chat', id, time: localIso(), source, context: ctx, messages: [{ role: 'user', content: u }, { role: 'assistant', content: a }] });
  while (q.length > 300) q.shift();
  store.set('datasetQueue', q);
  return id;
}

function rateDatasetEntry(id, rating, fixText) {
  if (!id) return;
  const q = S.datasetQueue;
  const ev = { eid: `${id}:${rating}:${newId()}`, type: 'rate', ref: id, time: localIso(), rating };
  if (rating === 'fixed' && fixText) ev.fix = fixText;
  q.push(ev);
  while (q.length > 300) q.shift();
  store.set('datasetQueue', q);
  syncSoon();
}

function practiceStreak() {
  const days = new Set((S.practice.days || []).map(String));
  const d = new Date();
  if (!days.has(todayStr(d))) d.setDate(d.getDate() - 1);
  let n = 0;
  while (days.has(todayStr(d))) { n++; d.setDate(d.getDate() - 1); }
  return n;
}

function savePracticeDone(questions) {
  const p = S.practice;
  const today = todayStr();
  const days = [...new Set([...(p.days || []), today])].slice(-90);
  const asked = [...(p.asked || []), ...questions].slice(-80);
  store.set('practice', { last: today, days, asked });
}

// Send one user message, run tool calls until San answers in words.
async function send(textIn) {
  const text = textIn.trim();
  if (!text || busy) return;
  busy = true; $('sendBtn').disabled = true;
  const mark = convo.length;
  convo.push({ role: 'user', parts: [{ text }] });
  addBubble('you', text);
  const bubble = addBubble('san', '');
  bubble.body.classList.add('cursor');
  setStatus('thinking...', 'busy');
  let final = null;
  try {
    for (let step = 0; step < 6; step++) {
      const r = await streamOnce((t) => { bubble.body.innerHTML = md(t); bubble.body.classList.add('cursor'); scrollDown(); });
      if (!r.ok) { final = r; break; }
      convo.push({ role: 'model', parts: r.parts.length ? r.parts : [{ text: '' }] });
      const calls = r.parts.filter((p) => p.functionCall);
      if (!calls.length) { final = r; break; }
      const responses = calls.map((p) => ({ functionResponse: { name: p.functionCall.name, response: runTool(p.functionCall.name, p.functionCall.args) } }));
      convo.push({ role: 'user', parts: responses });
      final = { ok: false, error: 'San kept using tools without answering.' };
    }
  } catch (e) { final = { ok: false, error: 'Something went wrong: ' + e.message }; }
  bubble.body.classList.remove('cursor');
  if (final && final.ok) {
    bubble.body.innerHTML = md(final.text || '(no words, but it did what you asked)');
    const ctx = [];
    for (let i = 0; i < mark; i++) {
      const m = convo[i];
      const t = (m.parts || []).filter((p) => typeof p.text === 'string' && !p.thought).map((p) => p.text).join('').trim();
      if (!t) continue;
      const role = m.role === 'user' ? 'user' : 'assistant';
      if (ctx.length && ctx[ctx.length - 1].role === role) ctx[ctx.length - 1].content += '\n' + t;
      else ctx.push({ role, content: t });
    }
    const dsId = logDatasetEntry(text, final.text, ctx, 'phone');
    addMeta(bubble, final.text, final.model, dsId);
    saveRecent(); syncSoon();
    setStatus(lastSyncText());
    $('input').value = ''; autosize();
  } else {
    convo.splice(mark);                 // drop the unanswered turn so it can be sent again
    bubble.el.remove();
    $('chat').lastElementChild && $('chat').lastElementChild.classList.contains('you') && $('chat').lastElementChild.remove();
    addBubble('err', (final && final.error) || 'No answer.');
    $('input').value = text; autosize();
    setStatus('ready');
  }
  busy = false; $('sendBtn').disabled = false;
  scrollDown();
}

// The last RECENT_TURNS plain text turns, like Save-RecentTurns on the PC.
function saveRecent() {
  const turns = [];
  for (const m of convo) {
    const t = (m.parts || []).filter((p) => typeof p.text === 'string' && !p.thought).map((p) => p.text).join('');
    if (t) turns.push({ role: m.role, parts: [{ text: t }] });
  }
  let keep = turns.slice(-RECENT_TURNS);
  while (keep.length && keep[0].role !== 'user') keep = keep.slice(1);
  store.set('recent', { at: nowIso(), turns: keep });
}
function loadHistoryFromRecent() { convo = (S.recent.turns || []).map((t) => ({ role: t.role, parts: [{ text: t.parts.map((p) => p.text).join('') }] })); }

// ---------- tiny, safe markdown (escape first, then format) ----------
function md(src) {
  const blocks = [];
  let s = esc(src).replace(/```[\w-]*\n?([\s\S]*?)(```|$)/g, (_, code) => { blocks.push(code.replace(/\n$/, '')); return `\u0000${blocks.length - 1}\u0000`; });
  s = s.replace(/`([^`\n]+)`/g, '<code>$1</code>')
    .replace(/\*\*([^*\n]+)\*\*/g, '<strong>$1</strong>')
    .replace(/(^|[\s(])\*([^*\n]+)\*(?=[\s).,!?:;]|$)/g, '$1<em>$2</em>')
    .replace(/\[([^\]\n]+)\]\((https?:\/\/[^)\s]+)\)/g, '<a href="$2" target="_blank" rel="noopener noreferrer">$1</a>')
    .replace(/(^|[\s(])(https?:\/\/[^\s<)]+)/g, '$1<a href="$2" target="_blank" rel="noopener noreferrer">$2</a>');
  const out = []; let list = null;
  for (const line of s.split('\n')) {
    const ul = line.match(/^\s*[-*•]\s+(.*)/), ol = line.match(/^\s*\d+[.)]\s+(.*)/), h = line.match(/^#{1,6}\s+(.*)/);
    const kind = ul ? 'ul' : ol ? 'ol' : null;
    if (list && list !== kind) { out.push(`</${list}>`); list = null; }
    if (kind) { if (!list) { out.push(`<${kind}>`); list = kind; } out.push(`<li>${(ul || ol)[1]}</li>`); continue; }
    if (h) { out.push(`<h3>${h[1]}</h3>`); continue; }
    out.push(line.trim() ? `<p>${line}</p>` : '');
  }
  if (list) out.push(`</${list}>`);
  return out.join('').replace(/<p>\u0000(\d+)\u0000<\/p>|\u0000(\d+)\u0000/g, (_, a, b) => `<pre><code>${blocks[a ?? b]}</code></pre>`);
}

// ---------- chat UI ----------
function scrollDown() { const c = $('chat'); c.scrollTop = c.scrollHeight; }
function addBubble(kind, text) {
  const el = document.createElement('div');
  el.className = 'msg ' + kind;
  const body = document.createElement('div');
  if (kind === 'san') body.innerHTML = md(text); else body.textContent = text;
  el.appendChild(body);
  $('chat').appendChild(el);
  scrollDown();
  return { el, body };
}
function addNote(text) { addBubble('note', text); }
function addMeta(bubble, text, model, datasetId) {
  const meta = document.createElement('div'); meta.className = 'meta';
  const copy = document.createElement('button'); copy.textContent = 'Copy';
  copy.onclick = async () => { try { await navigator.clipboard.writeText(text); toast('Copied.'); } catch { toast("Couldn't copy."); } };
  meta.appendChild(copy);
  if (datasetId) {
    const bGood = document.createElement('button'); bGood.className = 'rate'; bGood.textContent = 'Good';
    const bBad  = document.createElement('button'); bBad.className = 'rate';  bBad.textContent = 'Bad';
    const bFix  = document.createElement('button'); bFix.className = 'rate';  bFix.textContent = 'Fix';
    const mark = (which) => {
      bGood.className = 'rate' + (which === 'good' ? ' on-good' : '');
      bBad.className = 'rate' + (which === 'bad' ? ' on-bad' : '');
      bFix.className = 'rate' + (which === 'fixed' ? ' on-fixed' : '');
      bFix.textContent = which === 'fixed' ? 'Fixed' : 'Fix';
    };
    bGood.onclick = () => { rateDatasetEntry(datasetId, 'good'); mark('good'); toast('Marked good.'); };
    bBad.onclick  = () => { rateDatasetEntry(datasetId, 'bad');  mark('bad');  toast('Marked bad.'); };
    bFix.onclick  = () => openFixSheet(text, (fixed) => {
      if (fixed === text.trim()) { rateDatasetEntry(datasetId, 'good'); mark('good'); toast('Marked good.'); }
      else { rateDatasetEntry(datasetId, 'fixed', fixed); mark('fixed'); toast('Saved your version.'); }
    });
    meta.append(bGood, bBad, bFix);
  }
  if (model) { const m = document.createElement('span'); m.textContent = model; meta.appendChild(m); }
  bubble.el.appendChild(meta);
}

function openFixSheet(reply, onSave) {
  openSheet("Fix San's reply", `<div class="form">
    <p class="help">Edit San's reply into the one you wanted. Your version replaces it in your training data.</p>
    <textarea id="fixBox" rows="7">${esc(reply)}</textarea>
    <div class="row">
      <button class="btn ghost" id="fixCancel">Cancel</button>
      <button class="btn" id="fixSave">Save my version</button>
    </div>
  </div>`, (b) => {
    const box = b.querySelector('#fixBox');
    b.querySelector('#fixCancel').onclick = closeSheet;
    b.querySelector('#fixSave').onclick = () => {
      const v = box.value.trim();
      if (!v) { toast('Write a reply first.'); return; }
      closeSheet(); onSave(v);
    };
    setTimeout(() => box.focus(), 50);
  });
}

let pracToken = 0;
async function startPractice(count = 5) {
  if (!S.secrets) { toast('Set San up first.'); return; }
  if (S.settings.dataset === false) { toast('Dataset collection is paused on your drive.'); return; }
  const tok = ++pracToken;
  const alive = () => tok === pracToken && !$('sheet').hidden;
  openSheet('Daily practice', `<p class="help">Making up ${count} questions in your topics...</p>`);

  const facts = S.facts;
  const mine = (S.recent.turns || []).filter((t) => t.role === 'user')
    .map((t) => (t.parts || []).map((p) => p.text || '').join('').replace(/\s+/g, ' ').trim().slice(0, 160))
    .filter(Boolean).slice(-20);
  const asked = (S.practice.asked || []).slice(-40);
  let p = `Write ${count} messages that this person would realistically send to San, their personal AI assistant. `;
  p += 'Mix them: everyday help, their interests and projects, advice or opinions, a quick fact, a bit of casual chat. ';
  p += 'Write them the way the person types. Every one must make sense on its own, with no earlier chat. ';
  p += 'Never ask for passwords, keys or private numbers. Never repeat or closely rephrase the already-used ones. ';
  p += 'Reply with ONLY a JSON array of strings, nothing else.';
  if (facts.length) p += '\n\nWhat San knows about them:\n' + facts.map((f) => '- ' + f).join('\n');
  if (mine.length) p += '\n\nThings they have asked before:\n' + mine.map((m) => '- ' + m).join('\n');
  else p += '\n\nThey have not chatted much yet: go for common, useful everyday questions.';
  if (asked.length) p += '\n\nAlready used (do not reuse):\n' + asked.map((a) => '- ' + a).join('\n');

  const qRes = await callGeminiOnce([{ role: 'user', parts: [{ text: p }] }], 'You write realistic practice prompts for building a personal fine-tuning dataset. Output JSON only.', false);
  if (!alive()) return;
  if (!qRes.ok) {
    openSheet('Daily practice', `<p class="formerr">${esc(qRes.error)}</p><button class="btn ghost" id="pClose">Close</button>`, (b) => { b.querySelector('#pClose').onclick = closeSheet; });
    return;
  }
  const raw = qRes.text.replace(/^\s*```[a-zA-Z]*\s*/, '').replace(/\s*```\s*$/, '');
  const a = raw.indexOf('['), z = raw.lastIndexOf(']');
  let qs = [];
  if (a >= 0 && z > a) { try { qs = JSON.parse(raw.slice(a, z + 1)); } catch {} }
  qs = (Array.isArray(qs) ? qs : []).map((x) => String(x || '').trim()).filter(Boolean).slice(0, count);
  if (!qs.length) {
    openSheet('Daily practice', `<p class="formerr">Couldn't make up questions this time. Try again.</p><button class="btn ghost" id="pClose">Close</button>`, (b) => { b.querySelector('#pClose').onclick = closeSheet; });
    return;
  }

  const stats = { good: 0, fixed: 0, bad: 0, skipped: 0 };
  const done = [];
  const finish = () => {
    if (done.length) {
      savePracticeDone(done);
      syncSoon();
      document.querySelectorAll('.nudge').forEach((el) => el.remove());
    }
    const st = practiceStreak();
    openSheet('Practice done', `<div class="form">
      <p class="help">${stats.good} good, ${stats.fixed} fixed by you, ${stats.bad} bad, ${stats.skipped} skipped.${done.length ? ` Streak: ${st} day(s).` : ''}</p>
      ${stats.fixed ? '<p class="help">Your fixes are the most valuable part: they teach your model your way of answering.</p>' : ''}
      <button class="btn" id="pDone">Done</button>
    </div>`, (b) => { b.querySelector('#pDone').onclick = closeSheet; });
  };

  const runStep = async (idx) => {
    if (!alive()) return;
    if (idx >= qs.length) { finish(); return; }
    const q = qs[idx];
    openSheet(`Practice ${idx + 1}/${qs.length}`, `<div class="form">
      <div class="prac-box">
        <div class="prac-q">${esc(q)}</div>
        <div class="prac-a"><span class="help">${esc(S.settings.bot_name)} is thinking...</span></div>
      </div>
    </div>`);
    const ans = await callGeminiOnce([{ role: 'user', parts: [{ text: q }] }], systemText(), false);
    if (!alive()) return;
    if (!ans.ok) {
      openSheet(`Practice ${idx + 1}/${qs.length}`, `<div class="form">
        <p class="formerr">${esc(ans.error)}</p>
        <div class="row">
          <button class="btn ghost" id="pStop">Stop</button>
          <button class="btn" id="pSkip">Skip</button>
        </div>
      </div>`, (b) => {
        b.querySelector('#pStop').onclick = finish;
        b.querySelector('#pSkip').onclick = () => { stats.skipped++; runStep(idx + 1); };
      });
      return;
    }
    done.push(q);
    const dsId = logDatasetEntry(q, ans.text, [], 'phone-practice');
    openSheet(`Practice ${idx + 1}/${qs.length}`, `<div class="form">
      <div class="prac-box">
        <div class="prac-q">${esc(q)}</div>
        <div class="prac-a">${md(ans.text)}</div>
      </div>
      <div class="row" id="pBtns">
        <button class="btn" id="pGood">Good</button>
        <button class="btn ghost" id="pFix">Fix it</button>
        <button class="btn danger" id="pBad">Bad</button>
      </div>
      <div class="form" id="pFixWrap" hidden>
        <textarea id="pFixBox" rows="6">${esc(ans.text)}</textarea>
        <div class="row">
          <button class="btn ghost" id="pFixCancel">Back</button>
          <button class="btn" id="pFixSave">Save &amp; next</button>
        </div>
      </div>
      <div class="row">
        <button class="btn ghost" id="pSkip">Skip</button>
        <button class="btn ghost" id="pStop">Stop</button>
      </div>
    </div>`, (b) => {
      b.querySelector('#pGood').onclick = () => { rateDatasetEntry(dsId, 'good'); stats.good++; runStep(idx + 1); };
      b.querySelector('#pBad').onclick  = () => { rateDatasetEntry(dsId, 'bad');  stats.bad++;  runStep(idx + 1); };
      b.querySelector('#pSkip').onclick = () => { stats.skipped++; runStep(idx + 1); };
      b.querySelector('#pStop').onclick = finish;
      b.querySelector('#pFix').onclick = () => {
        b.querySelector('#pBtns').hidden = true;
        b.querySelector('#pFixWrap').hidden = false;
        b.querySelector('#pFixBox').focus();
      };
      b.querySelector('#pFixCancel').onclick = () => {
        b.querySelector('#pFixWrap').hidden = true;
        b.querySelector('#pBtns').hidden = false;
      };
      b.querySelector('#pFixSave').onclick = () => {
        const v = b.querySelector('#pFixBox').value.trim();
        if (!v) { toast('Write a reply first.'); return; }
        if (v === ans.text.trim()) { rateDatasetEntry(dsId, 'good'); stats.good++; }
        else { rateDatasetEntry(dsId, 'fixed', v); stats.fixed++; }
        runStep(idx + 1);
      };
    });
  };
  runStep(0);
}

function renderChat() {
  $('chat').innerHTML = '';
  for (const m of convo) {
    const t = (m.parts || []).filter((p) => typeof p.text === 'string').map((p) => p.text).join('');
    if (t) addBubble(m.role === 'user' ? 'you' : 'san', t);
  }
  if (!convo.length) addNote(`Hey! I'm ${S.settings.bot_name}. What's up?`);
  if (S.settings.dataset !== false && S.practice.last !== todayStr()) {
    const btn = document.createElement('button');
    btn.className = 'nudge';
    const st = practiceStreak();
    btn.innerHTML = `<strong>Daily practice</strong> · 5 quick questions for your data${st ? ` (${st}d streak)` : ''}`;
    btn.onclick = () => startPractice(5);
    $('chat').appendChild(btn);
  }
  showDueReminders();
}
function applySettings() { $('botName').textContent = S.settings.bot_name; document.title = S.settings.bot_name; }

function autosize() { const i = $('input'); i.style.height = 'auto'; i.style.height = Math.min(i.scrollHeight + 2, 160) + 'px'; i.style.overflowY = i.scrollHeight > 158 ? 'auto' : 'hidden'; }

// ---------- reminders (shown while the app is open; the PC shows them too) ----------
function showDueReminders() {
  const now = Date.now(); let changed = false;
  const list = S.reminders;
  for (const r of list) {
    if (r.done || new Date(r.due) > now) continue;
    addBubble('remind', `Reminder (${fmtDue(r.due)}): ${r.text}`);
    if ('Notification' in window && Notification.permission === 'granted' && document.hidden) {
      try { new Notification('San reminder', { body: r.text, icon: 'icon-192.png', tag: 'san-' + r.id }); } catch { /* not allowed here */ }
    }
    r.done = true; changed = true;
  }
  if (changed) { store.set('reminders', list); syncSoon(); }
}
function askNotify() { if ('Notification' in window && Notification.permission === 'default') Notification.requestPermission().catch(() => {}); }

// ---------- sheets ----------
function openSheet(title, html, onMount) {
  $('sheetTitle').textContent = title;
  $('sheetBody').innerHTML = html;
  $('sheet').hidden = false;
  if (onMount) onMount($('sheetBody'));
}
function closeSheet() { $('sheet').hidden = true; $('sheetBody').innerHTML = ''; }

function showMenu() {
  const nRem = S.reminders.filter((r) => !r.done).length;
  const doneToday = S.practice.last === todayStr();
  const st = practiceStreak();
  const pracSub = doneToday ? `done today${st ? ` · ${st}d streak` : ''}` : (st ? `${st}d streak` : '5 quick questions');
  openSheet('Menu', `<ul class="menu">
    <li><button data-a="practice">Daily practice <small>${esc(pracSub)}</small></button></li>
    <li><button data-a="sync">Sync with the drive <small>${esc(lastSyncText())}</small></button></li>
    <li><button data-a="new">New chat <small>memory is kept</small></button></li>
    <li><button data-a="memory">What San remembers <small>${S.facts.length}</small></button></li>
    <li><button data-a="reminders">Reminders <small>${nRem}</small></button></li>
    <li><button data-a="notes">Notes <small>${S.notes.length}</small></button></li>
    <li><button data-a="settings">Settings</button></li>
  </ul>`, (b) => b.querySelectorAll('button[data-a]').forEach((btn) => { btn.onclick = () => menuAction(btn.dataset.a); }));
}
function menuAction(a) {
  if (a === 'practice') { startPractice(5); return; }
  if (a === 'sync') { closeSheet(); syncNow(); }
  if (a === 'new') { closeSheet(); convo = []; saveRecent(); renderChat(); syncSoon(); }
  if (a === 'memory') showList('What San remembers', S.facts.map((f, i) => ({ i, text: f })), (i) => {
    const f = S.facts; f.splice(i, 1); store.set('facts', f); syncSoon(); menuAction('memory');
  }, 'Forget', 'Nothing yet. Tell San about yourself.');
  if (a === 'reminders') {
    const list = S.reminders.map((r, i) => ({ i, r })).filter((x) => !x.r.done).sort((x, y) => new Date(x.r.due) - new Date(y.r.due));
    showList('Reminders', list.map((x) => ({ i: x.i, text: x.r.text, when: fmtDue(x.r.due) })), (i) => {
      const l = S.reminders; l.splice(i, 1); store.set('reminders', l); syncSoon(); menuAction('reminders');
    }, 'Cancel', 'None. Say "remind me at 5pm to ..."');
  }
  if (a === 'notes') showList('Notes', S.notes.map((n, i) => ({ i, text: n })).reverse(), (i) => {
    const n = S.notes; n.splice(i, 1); store.set('notes', n); syncSoon(); menuAction('notes');
  }, 'Delete', 'No notes. Say "note that ..."');
  if (a === 'settings') showSettings();
}
function showList(title, items, onRemove, label, empty) {
  const html = items.length
    ? `<ul class="list">${items.map((x) => `<li><span>${esc(x.text)}${x.when ? `<span class="when">${esc(x.when)}</span>` : ''}</span><button data-i="${x.i}">${label}</button></li>`).join('')}</ul>`
    : `<p class="empty">${esc(empty)}</p>`;
  openSheet(title, html, (b) => b.querySelectorAll('button[data-i]').forEach((btn) => { btn.onclick = () => onRemove(Number(btn.dataset.i)); }));
}

function showSettings() {
  const sec = S.secrets || {};
  openSheet('Settings', `
    <p class="help">Synced with gist <code>${esc(sec.g || '-')}</code>. ${esc(lastSyncText())}.</p>
    <div class="form">
      <label>Gemini API key<input id="fKey" type="password" value="${esc(sec.k || '')}" autocomplete="off"></label>
      <button class="btn ghost" id="fSave">Save key</button>
      <button class="btn ghost" id="fNotify">Allow reminder notifications</button>
      <button class="btn danger" id="fForget">Forget this phone</button>
      <p class="help">"Forget this phone" removes the key, token, passphrase, memory and chats from this browser. The drive and the gist keep everything.</p>
    </div>`, (b) => {
    b.querySelector('#fSave').onclick = () => { const s = S.secrets; s.k = b.querySelector('#fKey').value.trim(); store.set('secrets', s); toast('Saved.'); };
    b.querySelector('#fNotify').onclick = () => { if (!('Notification' in window)) toast('This browser has no notifications here.'); else Notification.requestPermission().then((p) => toast(p === 'granted' ? 'Notifications on.' : 'Not allowed.')); };
    b.querySelector('#fForget').onclick = () => {
      if (!confirm('Remove San and all its data from this phone? Your drive and the gist keep everything.')) return;
      Object.keys(localStorage).filter((k) => k.startsWith('san.')).forEach((k) => localStorage.removeItem(k));
      closeSheet(); convo = []; start();
    };
  });
}

// ---------- setup: pairing link from the PC (/sync phone) or by hand ----------
function showWelcome() {
  $('chat').innerHTML = `<div class="welcome">
    <img src="icon-192.png" alt="">
    <h1>San on your phone</h1>
    <p>Same San as your flash drive: what it remembers, your reminders, notes and the latest chat follow you between the two.</p>
    <div class="stack">
      <button class="btn" id="wPair">I have a link from my PC</button>
      <button class="btn ghost" id="wManual">Set up by hand</button>
    </div>
    <p class="help spaced">On the PC, in San: <code>/sync setup</code>, then <code>/sync phone</code>.</p>
  </div>`;
  $('wPair').onclick = () => showPair('');
  $('wManual').onclick = showManual;
}

function showPair(code) {
  openSheet('Connect to your drive', `<div class="form">
      ${code ? '' : '<label>Link from <code>/sync phone</code><textarea id="pLink" rows="3" placeholder="https://...#pair=..."></textarea></label>'}
      <label>Sync passphrase<input id="pPass" type="password" autocomplete="current-password"></label>
      <div class="formerr" id="pErr"></div>
      <button class="btn" id="pGo">Connect</button>
    </div>`, (b) => {
    b.querySelector('#pGo').onclick = async () => {
      const btn = b.querySelector('#pGo'), err = b.querySelector('#pErr');
      let c = code;
      if (!c) { const m = b.querySelector('#pLink').value.match(/#pair=([\w-]+)/); c = m && m[1]; }
      if (!c) { err.textContent = "That doesn't look like a San link."; return; }
      const pass = b.querySelector('#pPass').value;
      btn.disabled = true; btn.textContent = 'Unlocking...'; err.textContent = '';
      let pair = null;
      try { const plain = await unprotect(JSON.parse(b64urlDecode(c)), pass); pair = plain && JSON.parse(plain); } catch { /* bad link */ }
      if (!pair) { err.textContent = 'Wrong passphrase, or the link got cut off.'; btn.disabled = false; btn.textContent = 'Connect'; return; }
      store.set('secrets', { k: pair.k, t: pair.t, g: pair.g, p: pass });
      store.del('base');
      btn.textContent = 'Syncing...';
      const ok = await syncNow({ quiet: true });
      closeSheet(); start();
      toast(ok ? 'Connected. San is here.' : 'Connected, but the first sync failed. Tap sync to retry.');
    };
  });
}

function showManual() {
  openSheet('Set up by hand', `<div class="form">
      <label>Gemini API key <a class="help" href="https://aistudio.google.com/apikey" target="_blank" rel="noopener">get one free</a><input id="mKey" type="password" autocomplete="off"></label>
      <label>GitHub token with gist permission <a class="help" href="https://github.com/settings/tokens/new?scopes=gist&description=San%20sync" target="_blank" rel="noopener">make one</a><input id="mTok" type="password" autocomplete="off"></label>
      <label>Gist id (leave empty to start new sync)<input id="mGist" autocomplete="off"></label>
      <label>Sync passphrase (8+ characters; same one on the PC)<input id="mPass" type="password" autocomplete="new-password"></label>
      <div class="formerr" id="mErr"></div>
      <button class="btn" id="mGo">Save</button>
      <p class="help">Then on the PC: <code>/sync setup</code> with the same token and passphrase, and paste the gist id shown in Settings here.</p>
    </div>`, (b) => {
    b.querySelector('#mGo').onclick = async () => {
      const k = b.querySelector('#mKey').value.trim(), t = b.querySelector('#mTok').value.trim(), p = b.querySelector('#mPass').value;
      let g = b.querySelector('#mGist').value.trim(); const gm = g.match(/([0-9a-f]{20,})\/?$/); if (gm) g = gm[1];
      const err = b.querySelector('#mErr'), btn = b.querySelector('#mGo');
      if (!k || !t) { err.textContent = 'The Gemini key and the GitHub token are both needed.'; return; }
      if (p.length < 8) { err.textContent = 'The passphrase needs 8+ characters.'; return; }
      btn.disabled = true; err.textContent = '';
      try {
        if (g) { await readRemote({ t, g, p }); }
        else {
          const made = await gist('POST', '/gists', { description: 'San sync (encrypted)', public: false, files: { [SYNC_FILE]: { content: '{"app":"san-sync"}' } } }, t);
          g = made.id;
        }
        store.set('secrets', { k, t, g, p }); store.del('base');
        await syncNow({ quiet: true });
        closeSheet(); start(); toast('San is set up.');
      } catch (e) { err.textContent = e.message; btn.disabled = false; }
    };
  });
}

// ---------- start ----------
function start() {
  applySettings();
  const m = location.hash.match(/^#pair=([\w-]+)/);
  if (m) { window.history.replaceState(null, '', location.pathname); showWelcome(); showPair(m[1]); return; }
  if (!S.secrets) { showWelcome(); setStatus('not set up'); return; }
  loadHistoryFromRecent();
  renderChat();
  setStatus(lastSyncText());
  syncNow({ quiet: true });
}

$('composer').addEventListener('submit', (e) => { e.preventDefault(); if (S.secrets) send($('input').value); else toast('Set San up first.'); });
$('input').addEventListener('input', autosize);
$('input').addEventListener('keydown', (e) => {
  if (e.key === 'Enter' && !e.shiftKey && !('ontouchstart' in window)) { e.preventDefault(); $('composer').requestSubmit(); }
});
$('syncBtn').onclick = () => syncNow();
$('menuBtn').onclick = () => (S.secrets ? showMenu() : showWelcome());
$('sheetClose').onclick = closeSheet;
$('sheet').addEventListener('click', (e) => { if (e.target === $('sheet')) closeSheet(); });
document.addEventListener('visibilitychange', () => {
  if (!S.secrets) return;
  if (document.visibilityState === 'visible') { showDueReminders(); syncNow({ quiet: true }); } else { syncNow({ quiet: true }); }
});
window.addEventListener('hashchange', () => { if (location.hash.startsWith('#pair=')) start(); });
setInterval(() => { if (S.secrets) showDueReminders(); }, 30000);
if ('serviceWorker' in navigator) navigator.serviceWorker.register('sw.js').catch(() => {});
start();
