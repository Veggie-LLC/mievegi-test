// 見えベジ：カメラが止まったら、運営（info@veggiejapan.com）に日本語のメールで知らせる
// ・お店が開いて3時間たっても新しい写真が来ないカメラを「止まった」とみなす（休みの日・開店前は数えない）
// ・新しく止まったとき、直ったときに1通ずつ。止まったままのカメラは、月曜の朝にまとめて1通
// ・同じ停止で何通も送らないための印は、GitHub の Issue に持つ（店名とカメラ番号だけ）
import fs from 'node:fs';
import { pathToFileURL } from 'node:url';
export const TITLE = '【カメラ停止】', WAIT_H = 3, LONG_D = 30;
const H = 3600e3;
const jst = t => new Date(t).toLocaleString('ja-JP', { timeZone: 'Asia/Tokyo', month: 'numeric', day: 'numeric', hour: '2-digit', minute: '2-digit' });
const parts = now => { const d = new Date(now + 9 * H); return { min: d.getUTCHours() * 60 + d.getUTCMinutes(), dow: d.getUTCDay(), date: d.toISOString().slice(0, 10) }; };
const toMin = s => { const m = /^(\d{1,2}):(\d\d)$/.exec(s || ''); return m ? +m[1] * 60 + +m[2] : null; };
export function judge(status, now) {
  const p = parts(now), dead = [], alive = new Set();
  for (const [id, s] of Object.entries(status.stores)) {
    const from = toMin(s.hours && s.hours.from) ?? 9 * 60, to = toMin(s.hours && s.hours.to) ?? 17 * 60, open = !(s.hours && s.hours.closed) && p.min >= from + WAIT_H * 60 && p.min <= to;
    s.shots.forEach((sh, i) => { const t = sh.updated ? Date.parse(sh.updated) : null; if (!t) return;
      const age = now - t, title = `${TITLE}${s.name} カメラ${i + 1}`, x = { id, title, name: s.name, n: i + 1, many: s.shots.length, kind: s.kind, last: t, days: Math.floor(age / 864e5), others: s.shots.filter((o, j) => j !== i && o.updated && now - Date.parse(o.updated) < WAIT_H * H).length };
      if (age < WAIT_H * H) alive.add(title); else if ((open && age > WAIT_H * H) || age > 72 * H) dead.push(x); }); }
  return { dead, alive, p };
}
export function lineText(d) {
  const cam = d.many > 1 ? `カメラ${d.n}` : 'カメラ';
  return `いつもお世話になっております。見えベジの阿部です。\n売場の${cam}から、${jst(d.last)}を最後に写真が届いていません。\nお手すきのときに、カメラの電源プラグを抜いて、10秒ほど待って挿し直していただけますでしょうか。\n終わりましたら、「挿しました」とだけお返事ください。写真が届いたか、こちらで確認します。\nお手数をおかけしますが、よろしくお願いいたします。`;
}
const row = d => `■ ${d.name}　${d.many > 1 ? `カメラ${d.n}（${d.many}台のうち）` : 'カメラ'}\n　最後の写真：${jst(d.last)}${d.days ? `（${d.days}日前）` : ''}\n　お客さんには：${d.others ? 'ほかのカメラの売場が見えています' : '売場がまったく見えません'}`;
export function mails({ fresh, back, dead, weekly }) {
  const out = [], foot = '\n\n管理画面（カメラの稼働）\nhttps://veggie-llc.github.io/mievegi-test/admin.html\n\n※見えベジが自動で送っています。';
  if (fresh.length) out.push({ subject: `【見えベジ】カメラが止まりました：${fresh[0].name}${fresh.length > 1 ? ` ほか${fresh.length - 1}台` : ''}`,
    text: `カメラから写真が届いていません。\n\n${fresh.map(d => `${row(d)}\n\n　▼お店に送る文面（メールでもLINEでも、そのまま貼れます）\n${lineText(d).split('\n').map(x => '　' + x).join('\n')}`).join('\n\n')}${foot}` });
  if (back.length) out.push({ subject: `【見えベジ】カメラが直りました：${back[0]}${back.length > 1 ? ` ほか${back.length - 1}台` : ''}`, text: `また写真が届くようになりました。\n\n${back.map(x => '■ ' + x).join('\n')}${foot}` });
  if (weekly && dead.length) { const a = dead.filter(d => d.days < LONG_D), b = dead.filter(d => d.days >= LONG_D);
    out.push({ subject: `【見えベジ】今週のカメラ：止まったまま ${dead.length}台`, text: `${a.length ? '止まっているカメラ\n\n' + a.map(row).join('\n\n') : ''}${a.length && b.length ? '\n\n' : ''}${b.length ? `${LONG_D}日以上止まっているカメラ（外したのなら、Claudeに「外した」と伝えてください）\n\n` + b.map(row).join('\n\n') : ''}${foot}` }); }
  return out;
}
async function main() {
  const { MAIL_USER, MAIL_PASS, GITHUB_REPOSITORY: repo, GITHUB_TOKEN: token } = process.env;
  const api = (path, opt = {}) => fetch(`https://api.github.com/repos/${repo}${path}`, { ...opt, headers: { Authorization: `Bearer ${token}`, Accept: 'application/vnd.github+json', 'Content-Type': 'application/json' } })
    .then(async r => { if (!r.ok) throw new Error(`${r.status} ${await r.text()}`); return r.status === 204 ? null : r.json(); });
  // サーバーの見張り（tools/vps-watch.sh）が動いていれば、そちらに任せる（同じメールを2通送らない）
  const beat = await fetch('https://cam.mievegi.com/cam/site/watch.json', { cache: 'no-store' }).then(r => r.ok ? r.json() : null).catch(() => null);
  if (beat && Date.now() / 1000 - beat.at < 3600) { console.log('サーバーの見張りが動いています'); return; }
  const status = JSON.parse(fs.readFileSync('out/status.json', 'utf8')), now = Date.now(), { dead, alive, p } = judge(status, now);
  const all = (await api('/issues?state=open&per_page=100')).filter(x => !x.pull_request), open = all.filter(x => x.title.startsWith(TITLE)), norm = t => t.replace(/\s+/g, ' ').trim(), titles = new Set(open.map(x => norm(x.title)));
  const fresh = dead.filter(d => !titles.has(norm(d.title))), aliveN = new Set([...alive].map(norm)), back = open.filter(x => aliveN.has(norm(x.title)));
  // 月曜の朝8時すぎの最初の1回だけ、止まったままのカメラをまとめて知らせる
  const wk = `週のまとめ ${p.date}`; let weekly = p.dow === 1 && p.min >= 8 * 60;
  if (weekly) { const done = await api('/issues?state=closed&labels=weekly&per_page=5'); if (done.some(x => x.title === wk)) weekly = false; }
  const list = mails({ fresh, back: back.map(x => x.title.slice(TITLE.length)), dead, weekly });
  if (list.length && MAIL_USER && MAIL_PASS) { const { default: nm } = await import('nodemailer'), m = nm.createTransport({ service: 'gmail', auth: { user: MAIL_USER, pass: MAIL_PASS } });
    for (const x of list) { await m.sendMail({ from: `見えベジ <${MAIL_USER}>`, to: MAIL_USER, ...x }); console.log('mail', x.subject); } }
  for (const d of fresh) await api('/issues', { method: 'POST', body: JSON.stringify({ title: d.title, body: `最後の写真：${jst(d.last)}。運営にメールで知らせました。直ったら自動で閉じます。` }) });
  for (const x of back) await api(`/issues/${x.number}`, { method: 'PATCH', body: JSON.stringify({ state: 'closed' }) });
  if (weekly) { const i = await api('/issues', { method: 'POST', body: JSON.stringify({ title: wk, body: '送信済みの印', labels: ['weekly'] }) }); await api(`/issues/${i.number}`, { method: 'PATCH', body: JSON.stringify({ state: 'closed' }) }); }
  console.log(`止まっている ${dead.length} / 新しく ${fresh.length} / 直った ${back.length}`);
}
if (import.meta.url === pathToFileURL(process.argv[1] || '').href) await main();
