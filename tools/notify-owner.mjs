// 見えベジ：カメラが止まったら、そのお店に自動でメールする（写真が戻ったら「直りました」と知らせる）
// ・お店が開いて3時間たっても写真が来ないカメラが対象（休みの日・開店前は数えない）。閉店後は、閉店の3時間前から来ていないものを数える
// ・送るのは朝8時〜夜8時だけ。同じ停止では1回だけ。4日より前から止まっているカメラには送らない
// ・同じ停止で何通も送らないように、「送った」印を GitHub の Issue（店名だけ・メールアドレスは書かない）で持つ
// ・運営には写しを送らない（3日たっても直らないカメラだけ、見張りが運営に知らせる）
// GitHub の Secrets：MAIL_USER（送信元）／MAIL_PASS（アプリ パスワード）／OWNER_EMAILS {"直売所のID":"mail@example.com", ...}
import fs from 'node:fs';
import { pathToFileURL } from 'node:url';
export const TITLE = '【お店に通知済み】';
const H = 3600e3, STOP_H = 3, FORGET_H = 96, FROM_H = 8, TO_H = 20;
const jst = t => new Date(t).toLocaleString('ja-JP', { timeZone: 'Asia/Tokyo', month: 'numeric', day: 'numeric', hour: '2-digit', minute: '2-digit' });
const toMin = s => { const m = /^(\d{1,2}):(\d\d)$/.exec(s || ''); return m ? +m[1] * 60 + +m[2] : null; };
const norm = t => t.replace(/\s+/g, ' ').trim();
const foot = '\n\n見えベジ（Veggie株式会社）\n※このメールは自動で送っています。';
const camName = (n, many) => many ? `カメラ${n}` : 'カメラ';
export const sendable = now => { const h = new Date(now + 9 * H).getUTCHours(); return h >= FROM_H && h < TO_H; };
export function findStopped(status, now) {
  const d = new Date(now + 9 * H), min = d.getUTCHours() * 60 + d.getUTCMinutes(), out = [];
  for (const [id, s] of Object.entries(status.stores)) {
    const h = s.hours || {}; if (h.closed) continue;
    const from = toMin(h.from) ?? 540, to = toMin(h.to) ?? 1020, at = Math.min(min, to); if (at < from + STOP_H * 60) continue;
    const limit = now - (min - at) * 60e3 - STOP_H * H;
    const cams = s.shots.map((x, i) => ({ n: i + 1, last: x.updated ? Date.parse(x.updated) : null, title: norm(`${TITLE}${s.name} カメラ${i + 1}`) })).filter(c => c.last && c.last < limit && now - c.last < FORGET_H * H);
    if (cams.length) out.push({ id, name: s.name.trim(), many: s.shots.length > 1, cams });
  }
  return out;
}
export function stopMail(d) {
  const names = d.cams.map(c => camName(c.n, d.many)).join('・');
  return { subject: `【見えベジ】${names}から写真が届いていません`,
    text: `${d.name} 様\n\nいつもお世話になっております。見えベジです。\n売場の${names}から、${jst(Math.max(...d.cams.map(c => c.last)))}を最後に写真が届いていません。\n\nお手すきのときに、カメラの電源プラグを抜いて、10秒ほど待って挿し直してください。\n写真が戻ったら、自動でお知らせします。お返事はいりません。\n\nお休みなどで電源を切っているときは、そのままで大丈夫です。\n挿し直しても直らないときだけ、このメールにお返事ください。${foot}` };
}
export function backMail(d) {
  const names = d.cams.map(c => camName(c.n, d.many)).join('・');
  return { subject: `【見えベジ】${names}が直りました`, text: `${d.name} 様\n\n見えベジです。\n${names}から、また写真が届くようになりました。\nご対応ありがとうございました。${foot}` };
}
async function main() {
  const { MAIL_USER, MAIL_PASS, OWNER_EMAILS, GITHUB_REPOSITORY: repo, GITHUB_TOKEN: token } = process.env, now = +process.env.NOW || Date.now();
  if (!MAIL_USER || !MAIL_PASS || !OWNER_EMAILS) return console.log('メール設定がないので送りません');
  let emails; try { emails = JSON.parse(OWNER_EMAILS); } catch { return console.log('OWNER_EMAILS が読めません'); }
  if (!sendable(now)) return console.log('夜なので送りません');
  const api = (path, opt = {}) => fetch(`https://api.github.com/repos/${repo}${path}`, { ...opt, headers: { Authorization: `Bearer ${token}`, Accept: 'application/vnd.github+json', 'Content-Type': 'application/json' } })
    .then(async r => { if (!r.ok) throw new Error(`${r.status} ${await r.text()}`); return r.status === 204 ? null : r.json(); });
  const { default: nodemailer } = await import('nodemailer');
  const mail = nodemailer.createTransport({ service: 'gmail', auth: { user: MAIL_USER, pass: MAIL_PASS } });
  const send = (id, m) => mail.sendMail({ from: `見えベジ <${MAIL_USER}>`, to: emails[id], ...m });
  const status = JSON.parse(fs.readFileSync('out/status.json', 'utf8'));
  const open = (await api('/issues?state=open&per_page=100')).filter(x => !x.pull_request && x.title.startsWith(TITLE)), marks = new Map(open.map(x => [norm(x.title), x]));
  // サーバーの見張りがお店へのメールを受け持っていれば、そちらに任せる（印だけ片づける）
  const beat = await fetch('https://cam.mievegi.com/cam/site/watch.json', { cache: 'no-store' }).then(r => r.ok ? r.json() : null).catch(() => null);
  if (beat && beat.shops && now / 1000 - beat.at < 3600) {
    for (const x of open) await api(`/issues/${x.number}`, { method: 'PATCH', body: JSON.stringify({ state: 'closed' }) });
    return console.log('サーバーがお店にメールしています');
  }
  let ng = 0;
  for (const d of findStopped(status, now)) {
    d.cams = d.cams.filter(c => !marks.has(c.title)); if (!d.cams.length) continue;
    if (!emails[d.id]) { console.log('メール未登録', d.name); continue; }
    try {
      await send(d.id, stopMail(d));
      for (const c of d.cams) await api('/issues', { method: 'POST', body: JSON.stringify({ title: c.title, body: `お店に自動でメールしました（最後の写真：${jst(c.last)}）。直ったら自動で閉じます。` }) });
      console.log('notified', d.name);
    } catch (e) { ng++; console.log('送れませんでした', d.name, e.code || e.message); }
  }
  for (const [id, s] of Object.entries(status.stores)) {
    const cams = s.shots.map((x, i) => ({ n: i + 1, last: x.updated ? Date.parse(x.updated) : 0, mark: marks.get(norm(`${TITLE}${s.name} カメラ${i + 1}`)) })).filter(c => c.mark && c.last > Date.parse(c.mark.created_at));
    if (!cams.length) continue;
    try {
      if (emails[id]) await send(id, backMail({ name: s.name.trim(), many: s.shots.length > 1, cams }));
      for (const c of cams) await api(`/issues/${c.mark.number}`, { method: 'PATCH', body: JSON.stringify({ state: 'closed' }) });
      console.log('recovered', s.name);
    } catch (e) { ng++; console.log('送れませんでした', s.name, e.code || e.message); }
  }
  if (ng) process.exitCode = 1;
}
if (import.meta.url === pathToFileURL(process.argv[1] || '').href) await main();
