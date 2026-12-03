// 見えベジ：止まったカメラをGitHubの「Issue」で知らせる（Issueができるとリポジトリを見ている人にメールが届く）
// ・48時間以上画像が更新されていないカメラ → 「カメラ停止」のIssueを1つ作る（同じカメラで重ねて作らない）
// ・画像がまた届き始めたら → そのIssueに一言書いて自動で閉じる
import fs from 'node:fs';

const LIMIT_H = 48;
const TITLE = '【カメラ停止】';
const repo = process.env.GITHUB_REPOSITORY, token = process.env.GITHUB_TOKEN;
const api = (path, opt = {}) => fetch(`https://api.github.com/repos/${repo}${path}`, {
  ...opt, headers: { Authorization: `Bearer ${token}`, Accept: 'application/vnd.github+json', 'Content-Type': 'application/json' }
}).then(async r => { if (!r.ok) throw new Error(`${r.status} ${await r.text()}`); return r.status === 204 ? null : r.json(); });

const status = JSON.parse(fs.readFileSync('out/status.json', 'utf8'));
const now = Date.now();
const jst = t => new Date(t).toLocaleString('ja-JP', { timeZone: 'Asia/Tokyo', month: 'numeric', day: 'numeric', hour: '2-digit', minute: '2-digit' });

// 止まっているカメラの一覧（店名とカメラ番号で1件）
const dead = new Map();
for (const [id, s] of Object.entries(status.stores)) {
  s.shots.forEach((sh, i) => {
    const t = sh.updated ? Date.parse(sh.updated) : null;
    if (t && now - t > LIMIT_H * 3600e3) {
      const key = `${TITLE}${s.name} カメラ${i + 1}`;
      dead.set(key, { id, name: s.name, n: i + 1, last: t, days: Math.floor((now - t) / 864e5) });
    }
  });
}

const open = (await api(`/issues?state=open&per_page=100`)).filter(x => !x.pull_request && x.title.startsWith(TITLE));
const openTitles = new Set(open.map(x => x.title));

for (const [title, d] of dead) {
  if (openTitles.has(title)) continue;
  await api('/issues', { method: 'POST', body: JSON.stringify({ title, body:
    `**${d.name}** のカメラ${d.n} から、画像が届いていません。\n\n` +
    `- 最後に画像が届いた時刻：${jst(d.last)}（${d.days}日前）\n` +
    `- 運営の管理画面：https://veggie-llc.github.io/mievegi-test/admin.html\n\n` +
    `直売所に、カメラの電源とネット回線を確認してもらってください。\n` +
    `画像がまた届き始めたら、このお知らせは自動で閉じます。` }) });
  console.log('opened', title);
}
for (const x of open) {
  if (dead.has(x.title)) continue;
  await api(`/issues/${x.number}/comments`, { method: 'POST', body: JSON.stringify({ body: 'カメラの画像がまた届くようになりました。このお知らせを閉じます。' }) });
  await api(`/issues/${x.number}`, { method: 'PATCH', body: JSON.stringify({ state: 'closed' }) });
  console.log('closed', x.title);
}
console.log(`dead cameras: ${dead.size}`);
