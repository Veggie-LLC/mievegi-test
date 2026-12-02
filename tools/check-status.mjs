// 見えベジ：各カメラの「画像が最後に更新された時刻」を調べて status.json に書き出す。
// 画像を読みに行く（HEAD）だけで、AWS（ラプラス側）やFirebaseには何も書き込まない。
import fs from 'node:fs';
import vm from 'node:vm';

const PROJECT = 'veggielcc-production';
const BUCKET = 'veggielcc-production.appspot.com';
const FS = `https://firestore.googleapis.com/v1/projects/${PROJECT}/databases/(default)/documents`;

const ctx = { window: {} };
vm.runInNewContext(fs.readFileSync(new URL('../stores.js', import.meta.url), 'utf8'), ctx);
const ids = ctx.window.MIEVEGI_STORE_IDS || [];

const val = x => { if (!x) return null; if ('stringValue' in x) return x.stringValue; if ('timestampValue' in x) return x.timestampValue;
  if ('arrayValue' in x) return (x.arrayValue.values || []).map(val);
  if ('mapValue' in x) { const o = {}; for (const [k, y] of Object.entries(x.mapValue.fields || {})) o[k] = val(y); return o; } return null; };

async function lastModified(url) {
  try {
    const r = await fetch(url, { method: 'HEAD', signal: AbortSignal.timeout(15000) });
    if (!r.ok) return null;
    const h = r.headers.get('last-modified');
    return h ? new Date(h).toISOString() : null;
  } catch { return null; }
}
async function storageUpdated(path) {
  try {
    const r = await fetch(`https://firebasestorage.googleapis.com/v0/b/${BUCKET}/o/${encodeURIComponent(path)}`, { signal: AbortSignal.timeout(15000) });
    if (!r.ok) return null;
    return (await r.json()).updated || null;
  } catch { return null; }
}

const res = await fetch(`${FS}:batchGet`, { method: 'POST', headers: { 'Content-Type': 'application/json' },
  body: JSON.stringify({ documents: ids.map(id => `projects/${PROJECT}/databases/(default)/documents/directSales/${id}`) }) });
const rows = await res.json();
const out = { checkedAt: new Date().toISOString(), stores: {} };
for (const r of rows) {
  if (!r.found) continue;
  const id = r.found.name.split('/').pop();
  const f = r.found.fields || {};
  const cams = (val(f.cameras) || []).filter(c => c && c.mac);
  const shots = [];
  if (cams.length) {
    for (const c of cams) shots.push({ camera: c.mac, updated: c.lastSeen || await storageUpdated(`cameras/${c.mac}/latest.png`) });
  } else {
    const rv = val(f.realtimeview) || {};
    for (const u of [rv.imagePath, rv.imagePath1, rv.imagePath2].map(u => (u || '').trim()).filter(Boolean))
      shots.push({ url: u, updated: await lastModified(u) });
  }
  out.stores[id] = { name: val(f.name) || '', shots };
}
fs.mkdirSync('out', { recursive: true });
fs.writeFileSync('out/status.json', JSON.stringify(out, null, 1));
console.log(`checked ${Object.keys(out.stores).length} stores`);
