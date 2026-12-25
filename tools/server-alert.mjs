// 見えベジ：サーバー（cam.mievegi.com）が止まった・情報が古いままのとき、運営に日本語のメールで知らせる
const CAM = 'https://cam.mievegi.com/', T = '【サーバー停止】';
const { MAIL_USER, MAIL_PASS, GITHUB_REPOSITORY: repo, GITHUB_TOKEN: token } = process.env, wait = ms => new Promise(r => setTimeout(r, ms));
const get = async (p, j = true) => { for (let i = 0; ; i++) try { const r = await fetch(CAM + p, { cache: 'no-store', signal: AbortSignal.timeout(15000) }); if (!r.ok) throw new Error(String(r.status)); return j ? await r.json() : true; } catch (e) { if (i > 2) return null; await wait(10000); } };
// SIMカメラの写真は 6時〜21時30分だけ取りに行く。夜の休みは故障に数えない
const jm = Math.floor((Date.now() / 6e4 + 540) % 1440), rest = 60 * (jm >= 1290 ? jm - 1290 : jm < 365 ? jm + 150 : 0);
const bad = [], now = Date.now() / 1000, live = await get('cam/data/live.json');
if (!live) bad.push('サーバーにつながりません。サイトの写真が出ない状態です。');
else {
  if (now - live.updated > 3600) bad.push('お店の情報が1時間以上、新しくなっていません。');
  const m = await get('cam/aws/index.json'); if (!m || now - m.updated > 3600 + rest) bad.push('SIMカメラの写真の受け取りが、1時間以上止まっています。');
  const b = await get('cam/site/watch.json'); if (b && now - b.at > 3600) bad.push('サーバーの中の見張りが止まっています。');
  if (!await get('api/health')) bad.push('お店の方の編集と、申し込みの受け付けが止まっています。');
}
const api = (path, o = {}) => fetch(`https://api.github.com/repos/${repo}${path}`, { ...o, headers: { Authorization: `Bearer ${token}`, Accept: 'application/vnd.github+json' } }).then(r => { if (!r.ok) throw new Error(r.status); return r.json(); });
const open = (await api('/issues?state=open&per_page=100')).filter(x => x.title.startsWith(T));
const send = async (subject, text) => { console.log('mail', subject); if (!MAIL_PASS) return; const { default: nm } = await import('nodemailer'); await nm.createTransport({ service: 'gmail', auth: { user: MAIL_USER, pass: MAIL_PASS } }).sendMail({ from: `見えベジ <${MAIL_USER}>`, to: MAIL_USER, subject, text }); };
if (bad.length && !open.length) { await send('【見えベジ・至急】サーバーに問題があります', `次の問題が起きています。\n\n${bad.map(x => '・' + x).join('\n')}\n\nClaudeに、このメールの内容を伝えてください。直ったら、またメールでお知らせします。\n\n※見えベジが自動で送っています。`); await api('/issues', { method: 'POST', body: JSON.stringify({ title: T + new Date().toISOString().slice(0, 16), body: bad.join('\n') }) }); }
if (!bad.length && open.length) { await send('【見えベジ】サーバーが直りました', '問題は解消しました。サイトは普通に見られます。\n\n※見えベジが自動で送っています。'); for (const x of open) await api('/issues/' + x.number, { method: 'PATCH', body: JSON.stringify({ state: 'closed' }) }); }
console.log(bad.length ? bad.join(' / ') : 'サーバーは正常');
