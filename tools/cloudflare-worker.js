// 見えベジ：カメラ画像の更新時刻をその場で調べる（画像を読むだけ。どこにも書き込まない）
const OK = ['agricam-dev.s3.ap-northeast-1.amazonaws.com', 'mievegicam.s3.ap-southeast-2.amazonaws.com'];
const H = { 'Access-Control-Allow-Origin': '*', 'Access-Control-Allow-Methods': 'POST, OPTIONS', 'Access-Control-Allow-Headers': 'Content-Type', 'Cache-Control': 'no-store', 'Content-Type': 'application/json' };
export default {
  async fetch(req) {
    if (req.method === 'OPTIONS') return new Response(null, { headers: H });
    if (req.method !== 'POST') return new Response(JSON.stringify({ ok: true }), { headers: H });
    let urls = [];
    try { urls = (await req.json()).urls || []; } catch (e) {}
    urls = [...new Set(urls)].filter(u => { try { return OK.includes(new URL(u).hostname); } catch (e) { return false; } }).slice(0, 60);
    const times = {};
    await Promise.all(urls.map(async u => {
      try {
        const r = await fetch(u, { method: 'HEAD', cf: { cacheTtl: 0, cacheEverything: false } });
        const lm = r.headers.get('last-modified');
        times[u] = r.ok && lm ? new Date(lm).toISOString() : null;
      } catch (e) { times[u] = null; }
    }));
    return new Response(JSON.stringify({ checkedAt: new Date().toISOString(), times }), { headers: H });
  }
};
