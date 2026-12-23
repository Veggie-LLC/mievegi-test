/* 見えベジ：自社カメラ（ソリッドのSIMカメラ → KAGOYA VPS → 顔モザイク）とお店の結びつけ
   運営が管理画面（reports.html）で「お店ID → カメラ番号」を登録する。
   テスト用データベース mievegiCams/map { cams: { お店ID: 'カメラ番号' または '番号1,番号2' } } */
(function () {
  const OWN_CAM = 'https://cam.mievegi.com/cam/';
  const DOC = 'https://firestore.googleapis.com/v1/projects/veggielcc-development/databases/(default)/documents/mievegiCams/map';
  let p = null;
  // ラプラス（AWS）のカメラ写真は、サーバーで顔にモザイクをかけた写しを使う（写しがあるものだけ）
  const AWS = 'https://agricam-dev.s3.ap-northeast-1.amazonaws.com/';
  let mirrored = null, mp = null;
  function loadMirror() { if (!mp) mp = fetch(OWN_CAM + 'aws/index.json?t=' + Math.floor(Date.now() / 60000), { cache: 'no-store' })
      .then(r => r.ok ? r.json() : null).then(j => { mirrored = new Set((j && j.folders) || []); }).catch(() => { mirrored = new Set(); }); return mp; }
  function mirror(u) { if (!u || !u.startsWith(AWS)) return u; const rest = u.slice(AWS.length), q = rest.indexOf('?'), path = q < 0 ? rest : rest.slice(0, q);
    const folder = path.slice(0, path.lastIndexOf('/')); if (!mirrored || !mirrored.has(folder)) return u; return OWN_CAM + 'aws/' + path + (q < 0 ? '' : rest.slice(q)); }
  // 一覧用の小さい写真（サーバーで作った latest_s.jpg）。作ってあるカメラだけ使う
  let thumbs = null, tp = null;
  function loadThumbs() { if (!tp) tp = fetch(OWN_CAM + 'thumbs.json?t=' + Math.floor(Date.now() / 60000), { cache: 'no-store' })
      .then(r => r.ok ? r.json() : null).then(j => { thumbs = new Set((j && j.dirs) || []); }).catch(() => { thumbs = new Set(); }); return tp; }
  function thumb(u) { if (!u || !thumbs || !u.startsWith(OWN_CAM)) return u; const q = u.indexOf('?'), path = q < 0 ? u : u.slice(0, q);
    if (!path.endsWith('/latest.jpg')) return u; let dir = path.slice(OWN_CAM.length, -'/latest.jpg'.length);
    try { dir = decodeURIComponent(dir); } catch (e) {}
    return thumbs.has(dir) ? path.slice(0, -'latest.jpg'.length) + 'latest_s.jpg' + (q < 0 ? '' : u.slice(q)) : u; }
  function load() {
    loadMirror(); loadThumbs();
    if (!p) p = Promise.all([loadMirror(), fetch(DOC), loadThumbs()]).then(a => a[1]).then(r => r.ok ? r.json() : null).then(j => {
      const m = (j && j.fields && j.fields.cams && j.fields.cams.mapValue && j.fields.cams.mapValue.fields) || {};
      const out = {}; for (const [k, v] of Object.entries(m)) { const s = (v.stringValue || '').trim(); if (s && /^[A-Za-z0-9]{15,40}$/.test(k)) out[k] = s; }
      return out;
    }).catch(() => ({}));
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
  window.MIEVEGI_CAMS = { OWN_CAM, load, apply, ids, url, mirror, thumb, loadMirror, statusUrl: id => OWN_CAM + id + '/status.json' };
})();
