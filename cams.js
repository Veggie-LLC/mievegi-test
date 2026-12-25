/* 見えベジ：自社カメラ（ソリッドのSIMカメラ → KAGOYA VPS → 顔モザイク）とお店の結びつけ
   運営が管理画面（reports.html）で「お店ID → カメラ番号」を登録する。
   サーバーの site.json の cams { お店ID: 'カメラ番号' または '番号1,番号2' } */
(function () {
  const OWN_CAM = 'https://cam.mievegi.com/cam/';
  const SITE = OWN_CAM + 'site/site.json';
  let p = null;
  // 5秒で返事がなければあきらめる（サーバーが固まっても、画面が止まらないように）
  const tm = () => AbortSignal.timeout ? AbortSignal.timeout(5000) : undefined;
  // ラプラス（AWS）のカメラ写真は、サーバーで顔にモザイクをかけた写しを使う（写しがあるものだけ）
  const AWS = 'https://agricam-dev.s3.ap-northeast-1.amazonaws.com/';
  let mirrored = null, mp = null;
  // 写しを取りに行くのは 6時〜21時30分だけ。夜は休んでいるので、休んだ分だけ「古い」の基準を延ばす
  const limit = () => { const m = Math.floor((Date.now() / 6e4 + 540) % 1440); return 2700 + 60 * (m >= 1290 ? m - 1290 : m < 365 ? m + 150 : 0); };
  let mt = 0;   // 開いたままの画面でも、4分ごとに写しの状態を見直す
  function loadMirror() { if (mp && Date.now() - mt > 24e4) mp = null; if (!mp) mt = Date.now(); if (!mp) mp = fetch(OWN_CAM + 'aws/index.json?t=' + Math.floor(Date.now() / 60000), { cache: 'no-store', signal: tm() })
      .then(r => r.ok ? r.json() : null).then(j => { mirrored = new Set(j && Date.now() / 1000 - (+j.updated || 0) < limit() ? j.folders || [] : []); }).catch(() => { mirrored = new Set(); }); return mp; }
  // モザイク済みの写しが無い・45分以上古いときは null を返す。元の写真（モザイク前）は絶対に出さない
  function mirror(u) { if (!u || !u.startsWith(AWS)) return u; const rest = u.slice(AWS.length), q = rest.indexOf('?'), path = q < 0 ? rest : rest.slice(0, q);
    const folder = path.slice(0, path.lastIndexOf('/')); if (!mirrored || !mirrored.has(folder)) return null; return OWN_CAM + 'aws/' + path + (q < 0 ? '' : rest.slice(q)); }
  // 一覧用の小さい写真（サーバーで作った latest_s.jpg）。作ってあるカメラだけ使う
  let thumbs = null, tp = null;
  function loadThumbs() { if (!tp) tp = fetch(OWN_CAM + 'thumbs.json?t=' + Math.floor(Date.now() / 60000), { cache: 'no-store', signal: tm() })
      .then(r => r.ok ? r.json() : null).then(j => { thumbs = new Set((j && j.dirs) || []); }).catch(() => { thumbs = new Set(); }); return tp; }
  function thumb(u) { if (!u || !thumbs || !u.startsWith(OWN_CAM)) return u; const q = u.indexOf('?'), path = q < 0 ? u : u.slice(0, q);
    if (!path.endsWith('/latest.jpg')) return u; let dir = path.slice(OWN_CAM.length, -'/latest.jpg'.length);
    try { dir = decodeURIComponent(dir); } catch (e) {}
    return thumbs.has(dir) ? path.slice(0, -'latest.jpg'.length) + 'latest_s.jpg' + (q < 0 ? '' : u.slice(q)) : u; }
  // 店主さん・運営が直した分のまとめ（ひとこと・札・お知らせ・営業時間など）。サーバーが作る1つのファイル
  let sp = null;
  function site(fresh) { if (!sp || fresh) sp = fetch(SITE, { cache: 'no-cache', signal: tm() }).then(r => r.ok ? r.json() : null).catch(() => null); return sp; }
  let pt = 0;
  function load() {
    if (p && Date.now() - pt > 24e4) { p = null; sp = null; }
    if (!p) pt = Date.now();
    loadMirror(); loadThumbs();
    if (!p) p = Promise.all([loadMirror(), site(), loadThumbs()]).then(a => { const out = {};
      for (const [k, v] of Object.entries((a[1] && a[1].cams) || {})) { const s = String(v || '').trim(); if (s && /^[A-Za-z0-9]{15,40}$/.test(k)) out[k] = s; } return out; }).catch(() => ({}));
    return p;
  }
  const ids = s => String(s || '').split(/[,\s、]+/).map(x => x.replace(/\D/g, '')).filter(Boolean).slice(0, 3);
  const url = id => OWN_CAM + id + '/latest.jpg';
  // お店のデータに自社カメラの画像URLを入れる（結びついていれば、今までのカメラより優先）
  function apply(ds, cams) {
    if (!ds || !cams) return ds;
    const list = ids(cams[ds.id]);
    if (!list.length) return ds;
    ds.realtimeview = { imagePath: url(list[0]), imagePath1: list[1] ? url(list[1]) : '', imagePath2: list[2] ? url(list[2]) : '' };
    ds.ownCams = list;
    return ds;
  }
  window.MIEVEGI_CAMS = { OWN_CAM, load, site, apply, ids, url, mirror, thumb, loadMirror, statusUrl: id => OWN_CAM + id + '/status.json' };
})();
