// メール通知のテスト：お店に届く文面を、運営（MAIL_USER）宛てにだけ送る。お店には送らない
import { stopMail, backMail } from './notify-owner.mjs';
const { MAIL_USER, MAIL_PASS, OWNER_EMAILS } = process.env;
if (!MAIL_USER || !MAIL_PASS) { console.log('MAIL_USER / MAIL_PASS がありません'); process.exit(1); }
let emails; try { emails = JSON.parse(OWNER_EMAILS || '{}'); } catch { console.log('OWNER_EMAILS が読めません'); process.exit(1); }
const st = await fetch('https://raw.githubusercontent.com/Veggie-LLC/mievegi-test/status/status.json').then(r => r.json());
const no = Object.entries(st.stores).filter(([id]) => !emails[id]).map(([, s]) => s.name.trim());
const { default: nodemailer } = await import('nodemailer');
const mail = nodemailer.createTransport({ service: 'gmail', auth: { user: MAIL_USER, pass: MAIL_PASS } });
const d = { name: '（テスト）見本の直売所', many: false, cams: [{ n: 1, last: Date.now() - 4 * 3600e3 }] };
for (const m of [stopMail(d), backMail(d)]) await mail.sendMail({ from: `見えベジ <${MAIL_USER}>`, to: MAIL_USER, subject: '（テスト）' + m.subject, text: m.text });
console.log('sent test mails, owners:', Object.keys(emails).length, '/ 未登録:', no.join('、'));
