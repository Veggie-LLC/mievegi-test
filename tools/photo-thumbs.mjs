// 見えベジ：お店の写真（数MBのものもある）の小さい写し（横800px）を ph/ に作る。
// 本番のデータは読むだけ。写真が外されたら、写しも消す。
import fs from 'node:fs';
import vm from 'node:vm';
import crypto from 'node:crypto';
import sharp from 'sharp';
const PROJECT = 'veggielcc-production', BUCKET = 'veggielcc-production.appspot.com';
const ctx = { window: {} }; vm.runInNewContext(fs.readFileSync('stores.js', 'utf8'), ctx);
let ids = ctx.window.MIEVEGI_STORE_IDS || [];
try { const j = await (await fetch('https://firestore.googleapis.com/v1/projects/veggielcc-development/databases/(default)/documents/mievegiCams/map')).json();
  ids = [...new Set([...ids, ...Object.keys(j.fields.cams.mapValue.fields || {}).filter(k => /^[A-Za-z0-9]{15,40}$/.test(k))])]; } catch {}
const r = await fetch(`https://firestore.googleapis.com/v1/projects/${PROJECT}/databases/(default)/documents:batchGet`, { method: 'POST', headers: { 'Content-Type': 'application/json' },
  body: JSON.stringify({ documents: ids.map(id => `projects/${PROJECT}/databases/(default)/documents/directSales/${id}`) }) });
if (!r.ok) throw new Error('firestore ' + r.status);
const rows = await r.json();
const paths = [...new Set([...rows.filter(x => x.found).flatMap(x => ((x.found.fields.imageStoragePaths || {}).arrayValue || {}).values || []).map(v => v.stringValue).filter(Boolean),
  'cameras/latest.jpg', 'images/users/Q2RyngLowKY2kHc3e2qPs5XcoH03/photoGallaryPosts/20210615104228_0.jpeg'])];
if (paths.length < 5) throw new Error('写真の一覧が読めませんでした');
fs.mkdirSync('ph', { recursive: true });
const old = fs.existsSync('ph/index.json') ? JSON.parse(fs.readFileSync('ph/index.json', 'utf8')) : {}, idx = {};
let before = 0, after = 0;
for (const p of paths) {
  const f = crypto.createHash('sha1').update(p).digest('hex').slice(0, 14) + '.jpg';
  if (old[p] && fs.existsSync('ph/' + old[p])) { idx[p] = old[p]; continue; }
  try {
    const q = await fetch(`https://firebasestorage.googleapis.com/v0/b/${BUCKET}/o/${encodeURIComponent(p)}?alt=media`, { signal: AbortSignal.timeout(60000) });
    if (!q.ok) throw new Error(q.status);
    const b = Buffer.from(await q.arrayBuffer());
    const o = await sharp(b, { limitInputPixels: false }).rotate().resize({ width: 800, withoutEnlargement: true }).flatten({ background: '#fff' }).jpeg({ quality: 74, progressive: true, mozjpeg: true }).toBuffer();
    fs.writeFileSync('ph/' + f, o); idx[p] = f; before += b.length; after += o.length;
  } catch (e) { console.log('skip', p, String(e)); }
}
const keep = new Set(Object.values(idx));
for (const f of fs.readdirSync('ph')) if (f.endsWith('.jpg') && !keep.has(f)) fs.unlinkSync('ph/' + f);
fs.writeFileSync('ph/index.json', JSON.stringify(Object.fromEntries(Object.entries(idx).sort())));
console.log(`${paths.length}枚 / 新しく作った分 ${Math.round(before / 1024)}KB → ${Math.round(after / 1024)}KB`);
