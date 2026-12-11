/* 見えベジ：自社カメラ（ソリッドのSIMカメラ → KAGOYA VPS → 顔モザイク）とお店の結びつけ
   運営が管理画面（reports.html）で「お店ID → カメラ番号」を登録する。
   テスト用データベース mievegiCams/map { cams: { お店ID: 'カメラ番号' または '番号1,番号2' } } */
(function () {
  const OWN_CAM = 'https://133-18-185-156.sslip.io/cam/';
  const DOC = 'https://firestore.googleapis.com/v1/projects/veggielcc-development/databases/(default)/documents/mievegiCams/map';
  let p = null;
  function load() {
    if (!p) p = fetch(DOC).then(r => r.ok ? r.json() : null).then(j => {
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
  window.MIEVEGI_CAMS = { OWN_CAM, load, apply, ids, url, statusUrl: id => OWN_CAM + id + '/status.json' };
})();
