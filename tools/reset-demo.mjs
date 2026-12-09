// テスト店（デモ）を毎晩、決めておいた状態に戻す。
//   MODE=snapshot … 今のテスト店の状態を「元の状態」として保存（out/demo-base.json → demo-base ブランチ）
//   MODE=reset    … base/demo-base.json の状態に戻す（毎晩）
// 書き込みは、直売所の方と同じ「専用リンク」の確認（匿名ログイン＋linkClaims）で行う。本番には一切触れない。
import fs from 'node:fs';

const PROJECT = 'veggielcc-development';
const API_KEY = 'AIzaSyBUfHKOQRvA2ZxlCt-H2TAfZ4cdiKtg3CA'; // 公開用のキー（サイトにも載っているもの）
const STORE = '2a9rnQ2yOG6uypxIOwax';                       // テスト店「やさい畑 直売所」
const KEY = 'aBm7wTxDcNj2ui6I4x-p4aV0KfZqeaFz';             // テスト店のデモ用リンク（サイトのデモボタンと同じ）
const DB = `projects/${PROJECT}/databases/(default)/documents`;
const BASE = `https://firestore.googleapis.com/v1/${DB}`;
const MODE = process.env.MODE || 'reset';

async function get(path) {
  const r = await fetch(`${BASE}/${path}`);
  if (r.status === 404) return null;
  if (!r.ok) throw new Error(`読み込み失敗 ${path}: ${r.status} ${await r.text()}`);
  return r.json();
}
async function list(path) {
  const r = await fetch(`${BASE}/${path}?pageSize=50`);
  if (!r.ok) throw new Error(`一覧の読み込み失敗 ${path}: ${r.status}`);
  return (await r.json()).documents || [];
}

if (MODE === 'snapshot') {
  const ds = await get(`directSales/${STORE}`);
  const prof = await get(`mievegiProfile/${STORE}`);
  const status = await get(`mievegiStatus/${STORE}`);
  const photos = await list(`mievegiProfile/${STORE}/photos`);
  const base = {
    savedAt: new Date().toISOString(),
    businessHours: ds?.fields?.businessHours || null,
    profile: prof?.fields || {},
    photos: Object.fromEntries(photos.map(d => [d.name.split('/').pop(), d.fields.data])),
    status: status?.fields || null,
  };
  delete base.profile.say;                       // ひとことは毎日消えるもの。元の状態には入れない
  fs.mkdirSync('out', { recursive: true });
  fs.writeFileSync('out/demo-base.json', JSON.stringify(base));
  console.log('元の状態を保存しました：写真', Object.keys(base.photos).length, '枚');
  process.exit(0);
}

// ---- reset ----
const base = JSON.parse(fs.readFileSync('base/demo-base.json', 'utf8'));

// 1) 匿名ログインして、デモ用リンクでテスト店の操作をしてよい端末として結びつける
const su = await fetch(`https://identitytoolkit.googleapis.com/v1/accounts:signUp?key=${API_KEY}`, {
  method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ returnSecureToken: true }) });
if (!su.ok) throw new Error('匿名ログインに失敗: ' + await su.text());
const { idToken, localId } = await su.json();
const H = { 'Content-Type': 'application/json', Authorization: `Bearer ${idToken}` };
async function commit(writes, label) {
  const r = await fetch(`https://firestore.googleapis.com/v1/projects/${PROJECT}/databases/(default)/documents:commit`, {
    method: 'POST', headers: H, body: JSON.stringify({ writes }) });
  if (!r.ok) throw new Error(`${label} に失敗: ${r.status} ${await r.text()}`);
  console.log('OK', label);
}
const doc = p => `${DB}/${p}`;
const NOW = f => ({ fieldPath: f, setToServerValue: 'REQUEST_TIME' });

await commit([{ update: { name: doc(`linkClaims/${localId}`), fields: { key: { stringValue: KEY }, directSaleId: { stringValue: STORE } } } }], '端末の結びつけ');

// 2) 札をはずす
await commit([{ delete: doc(`mievegiTags/${STORE}`) }], '札をはずす');

// 3) 臨時休業・調整中をもとに戻す
await commit([{ update: { name: doc(`mievegiStatus/${STORE}`), fields: { maintenance: { booleanValue: false }, note: { stringValue: '' } } }, updateTransforms: [NOW('since')] }], '臨時休業・調整中を戻す');

// 4) お店の紹介・農家さんの話・お名前・SNS を戻し、ひとことを消す（話の日付は今日にして「新しい話」として見せる）
const prof = { ...base.profile };
delete prof.updatedAt; delete prof.storyAt;
prof.say = { mapValue: { fields: { text: { stringValue: '' }, kind: { stringValue: 'msg' }, date: { stringValue: '' } } } };
await commit([{ update: { name: doc(`mievegiProfile/${STORE}`), fields: prof }, updateTransforms: [NOW('updatedAt'), NOW('storyAt')] }], 'お店のページを戻す');

// 5) 写真を戻す（増えた写真は消し、元の写真を入れ直す）
const now = (await list(`mievegiProfile/${STORE}/photos`)).map(d => d.name.split('/').pop());
const pw = [];
for (const id of now) if (!(id in base.photos)) pw.push({ delete: doc(`mievegiProfile/${STORE}/photos/${id}`) });
for (const [id, data] of Object.entries(base.photos)) pw.push({ update: { name: doc(`mievegiProfile/${STORE}/photos/${id}`), fields: { data } }, updateTransforms: [NOW('createdAt')] });
for (let i = 0; i < pw.length; i += 4) await commit(pw.slice(i, i + 4), `写真を戻す ${i + 1}〜${Math.min(i + 4, pw.length)}`);

// 6) 営業時間を戻す
if (base.businessHours) await commit([{ update: { name: doc(`directSales/${STORE}`), fields: { businessHours: base.businessHours } }, updateMask: { fieldPaths: ['businessHours'] } }], '営業時間を戻す');

// 7) 結びつけを消して終わり
await commit([{ delete: doc(`linkClaims/${localId}`) }], '後片付け');
console.log('テスト店を元の状態に戻しました');
