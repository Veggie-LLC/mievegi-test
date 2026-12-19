// 見えベジ：カメラが止まったら、そのお店にメールで知らせる（直ったらもう一度知らせる）
// ・昼間（10〜17時）に、3時間以上画像が届いていないカメラ → お店にメール1通（運営にもBCC）
// ・前の日から止まっているカメラ（24時間以上）は、もう知らせたか運営が把握している扱いで送らない
// ・同じ停止で何通も送らないように、「送った」印を GitHub の Issue（店名だけ・メールアドレスは書かない）で持つ
// 使うには GitHub の Secrets に3つ入れる（入っていなければ何もしない）：
//   MAIL_USER     送信に使う Gmail（例 info@veggiejapan.com）
//   MAIL_PASS     その Gmail の「アプリ パスワード」
//   OWNER_EMAILS  お店のメール {"直売所のID":"mail@example.com", ...}
import fs from 'node:fs';

const STOP_H = 3, FORGET_H = 24, FROM_H = 10, TO_H = 17;
const TITLE = '【お店に通知済み】';
const { MAIL_USER, MAIL_PASS, OWNER_EMAILS, GITHUB_REPOSITORY: repo, GITHUB_TOKEN: token } = process.env;
if (!MAIL_USER || !MAIL_PASS || !OWNER_EMAILS) { console.log('メール設定がないので送りません'); process.exit(0); }
let emails; try { emails = JSON.parse(OWNER_EMAILS); } catch { console.log('OWNER_EMAILS が読めません'); process.exit(0); }

const api = (path, opt = {}) => fetch(`https://api.github.com/repos/${repo}${path}`, {
  ...opt, headers: { Authorization: `Bearer ${token}`, Accept: 'application/vnd.github+json', 'Content-Type': 'application/json' }
}).then(async r => { if (!r.ok) throw new Error(`${r.status} ${await r.text()}`); return r.status === 204 ? null : r.json(); });

const { default: nodemailer } = await import('nodemailer');
const mail = nodemailer.createTransport({ service: 'gmail', auth: { user: MAIL_USER, pass: MAIL_PASS } });
const send = (to, subject, text) => mail.sendMail({ from: `見えベジ <${MAIL_USER}>`, to, bcc: MAIL_USER, subject, text });

const status = JSON.parse(fs.readFileSync('out/status.json', 'utf8'));
const now = Date.now();
const hourJst = +new Date(now).toLocaleString('en-US', { timeZone: 'Asia/Tokyo', hour: 'numeric', hour12: false });
const jst = t => new Date(t).toLocaleString('ja-JP', { timeZone: 'Asia/Tokyo', month: 'numeric', day: 'numeric', hour: '2-digit', minute: '2-digit' });
const daytime = hourJst >= FROM_H && hourJst < TO_H;

const stopped = new Map(), running = new Set();
for (const [id, s] of Object.entries(status.stores)) {
  if (!emails[id]) continue;
  s.shots.forEach((sh, i) => {
    const t = sh.updated ? Date.parse(sh.updated) : null; if (!t) return;
    const key = `${TITLE}${s.name} カメラ${i + 1}`, age = now - t;
    if (age < 30 * 60e3) running.add(key);
    else if (age > STOP_H * 3600e3 && age < FORGET_H * 3600e3) stopped.set(key, { id, name: s.name, n: i + 1, many: s.shots.length > 1, last: t });
  });
}

const open = (await api(`/issues?state=open&per_page=100`)).filter(x => !x.pull_request && x.title.startsWith(TITLE));
const openTitles = new Set(open.map(x => x.title));

if (daytime) for (const [title, d] of stopped) {
  if (openTitles.has(title)) continue;
  const cam = d.many ? `カメラ${d.n}` : 'カメラ';
  await send(emails[d.id], `【見えベジ】${d.name}の${cam}から画像が届いていません`,
    `${d.name} ご担当者さま\n\nいつも見えベジをご利用いただき、ありがとうございます。\n\n` +
    `${cam}から、${jst(d.last)} 以降、売場の画像が届いていません。\n` +
    `お手数ですが、カメラの電源プラグが抜けていないか、ご確認をお願いします。\n` +
    `プラグを一度抜いて、10秒ほど待ってから挿し直すと直ることが多いです。\n\n` +
    `画像がまた届くようになったら、こちらから自動でお知らせします。\n` +
    `直らないときは、このメールに返信してください。\n\n見えベジ（Veggie株式会社）\n※このメールは自動で送っています。`);
  await api('/issues', { method: 'POST', body: JSON.stringify({ title, body: `${d.name} の${cam}が止まったので、お店にメールで知らせました（最後の画像：${jst(d.last)}）。直ったら自動で閉じます。` }) });
  console.log('notified', title);
}

for (const x of open) {
  if (!running.has(x.title)) continue;
  const d = Object.entries(status.stores).find(([, s]) => x.title.startsWith(`${TITLE}${s.name} `));
  if (d && emails[d[0]]) {
    await send(emails[d[0]], `【見えベジ】${d[1].name}のカメラが直りました`,
      `${d[1].name} ご担当者さま\n\nカメラから、また売場の画像が届くようになりました。ご確認ありがとうございました。\n\n見えベジ（Veggie株式会社）\n※このメールは自動で送っています。`);
  }
  await api(`/issues/${x.number}/comments`, { method: 'POST', body: JSON.stringify({ body: '画像がまた届くようになったので、お店に「直りました」と知らせて閉じます。' }) });
  await api(`/issues/${x.number}`, { method: 'PATCH', body: JSON.stringify({ state: 'closed' }) });
  console.log('recovered', x.title);
}
console.log(`daytime=${daytime} stopped=${stopped.size}`);
