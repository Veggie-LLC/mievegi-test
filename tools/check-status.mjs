// 見えベジ：各カメラの「画像が最後に更新された時刻」を調べて status.json に書き出す。
// お店の情報は自分のサーバーの写しから読み、写真は更新時刻を見るだけ。AWS（ラプラス側）には何も書き込まない。
import fs from 'node:fs';
import vm from 'node:vm';
const CAM = 'https://cam.mievegi.com/cam/';
const val = x => { if (!x) return null; for (const k of ['stringValue', 'timestampValue', 'booleanValue', 'doubleValue']) if (k in x) return x[k]; if ('integerValue' in x) return +x.integerValue;
  if ('arrayValue' in x) return (x.arrayValue.values || []).map(val);
  if ('mapValue' in x) return Object.fromEntries(Object.entries(x.mapValue.fields || {}).map(([k, y]) => [k, val(y)])); return null; };
const json = async u => { for (let i = 0; ; i++) try { const r = await fetch(u, { signal: AbortSignal.timeout(20000) }); if (!r.ok) throw new Error(u + ' ' + r.status); return await r.json(); } catch (e) { if (i > 2) throw e; await new Promise(r => setTimeout(r, 3000)); } };
const lastModified = async url => { for (let i = 0; i < 2; i++) try { const r = await fetch(url, { method: 'HEAD', signal: AbortSignal.timeout(15000) }); const h = r.ok && r.headers.get('last-modified'); if (h) return new Date(h).toISOString(); } catch {} return null; };
const live = await json(CAM + 'data/live.json'), site = await json(CAM + 'site/site.json').catch(() => ({}));
// 今日の、カメラを見せる時間（店主さんが直した時間を優先）
const ctx = { window: {} }; ctx.globalThis = ctx; vm.runInNewContext(fs.readFileSync(new URL('../japanese-holidays.min.js', import.meta.url), 'utf8'), ctx);
const JH = ctx.JapaneseHolidays || ctx.window.JapaneseHolidays;
const jst = new Date(Date.now() + 9 * 3600e3), d0 = new Date(jst.getUTCFullYear(), jst.getUTCMonth(), jst.getUTCDate());
const day = JH && JH.isHoliday(d0) ? 'publicHoliday' : ['sunday', 'monday', 'tuesday', 'wednesday', 'thursday', 'friday', 'saturday'][jst.getUTCDay()];
function hours(bh) { const b = (bh || {})[day] || {};
  if (b.inputType === '3') return { closed: true };
  if (b.inputType === '0' && b.dayHour && b.dayHour.start && b.dayHour.end) return { from: (b.showCamera && b.showCamera.start) || b.dayHour.start, to: b.dayHour.end };
  return {}; }
const out = { checkedAt: new Date().toISOString(), stores: {} };
await Promise.all(live.rows.map(async r => {
  const id = r.found.name.split('/').pop(), f = r.found.fields || {}, own = String((site.cams || {})[id] || '').split(',').map(x => x.trim()).filter(Boolean);
  const cams = (val(f.cameras) || []).filter(c => c && c.mac), rv = val(f.realtimeview) || {}; let shots;
  if (own.length) shots = await Promise.all(own.map(async n => ({ url: `${CAM}${n}/latest.jpg`, updated: await json(`${CAM}${n}/status.json`).then(j => new Date(j.updated).toISOString()).catch(() => null) })));
  else if (cams.length) shots = cams.map(c => ({ camera: c.mac, updated: c.lastSeen || null }));
  else shots = await Promise.all([rv.imagePath, rv.imagePath1, rv.imagePath2].map(u => (u || '').trim()).filter(Boolean).map(async u => ({ url: u, updated: await lastModified(u) })));
  out.stores[id] = { name: (val(f.name) || '').trim(), kind: own.length ? 'own' : cams.length ? 'plus' : 'sim', hours: hours((site.hours || {})[id] || val(f.businessHours)), shots };
}));
fs.mkdirSync('out', { recursive: true });
fs.writeFileSync('out/status.json', JSON.stringify(out, null, 1));
// サーバーが止まったときのための控え（公開している情報だけ）
fs.writeFileSync('out/live.json', JSON.stringify(live));
try { const m = await json(CAM + 'data/map.json'); if (m.length > 1000) fs.writeFileSync('out/map.json', JSON.stringify(m)); } catch (e) { console.log('map', e.message); }
console.log(`checked ${Object.keys(out.stores).length} stores`);
