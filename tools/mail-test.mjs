// メール通知のテスト：運営（MAIL_USER）宛てにだけ1通送る。お店には送らない
const { MAIL_USER, MAIL_PASS, OWNER_EMAILS } = process.env;
if (!MAIL_USER || !MAIL_PASS) { console.log('MAIL_USER / MAIL_PASS がありません'); process.exit(1); }
let n = 0; try { n = Object.keys(JSON.parse(OWNER_EMAILS || '{}')).length; } catch { console.log('OWNER_EMAILS が読めません'); process.exit(1); }
const { default: nodemailer } = await import('nodemailer');
const mail = nodemailer.createTransport({ service: 'gmail', auth: { user: MAIL_USER, pass: MAIL_PASS } });
await mail.sendMail({ from: `見えベジ <${MAIL_USER}>`, to: MAIL_USER, subject: '【見えベジ】カメラ停止のお知らせメール（テスト）',
  text: `これはテストです。お店には送っていません。\n\nカメラが止まったときのお知らせメールが、この設定で送れることを確かめました。\n通知先に登録されている直売所：${n}か所\n\n見えベジ（Veggie株式会社）` });
console.log('sent test mail, owners:', n);
