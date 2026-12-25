/* 見えベジ：自分のサーバー（cam.mievegi.com）に保存する係。
   これまでの Firebase と同じ呼び方（db.doc().get() など）で使えるようにしてある。
   お店の方は専用リンクの鍵、運営はパスワードで確認する。 */
window.DEV = (() => {
  const API = window.MV_API || 'https://cam.mievegi.com/api/';
  let key = '', token = ''; try { token = localStorage.getItem('mvAdmin') || ''; } catch (e) {}
  const head = body => { const h = {}; if (body) h['Content-Type'] = 'application/json'; if (token) h.Authorization = 'Bearer ' + token; else if (key) h['X-Key'] = key; return h; };
  async function call(path, body) {
    let r; try { r = await fetch(API + path, { method: body ? 'POST' : 'GET', headers: head(body), body: body ? JSON.stringify(body) : undefined, cache: 'no-store' }); }
    catch (e) { throw { code: 'offline', message: 'offline' }; }
    const j = await r.json().catch(() => ({})); if (!r.ok) throw { code: j.error || String(r.status), message: j.error || String(r.status) }; return j;
  }
  const NOW = { $now: 1 };
  const back = x => Array.isArray(x) ? x.map(back) : x && typeof x === 'object' ? ('$t' in x && Object.keys(x).length === 1 ? { seconds: x.$t / 1000, toDate: () => new Date(x.$t), toMillis: () => x.$t, toJSON: () => x } : Object.fromEntries(Object.entries(x).map(([k, v]) => [k, back(v)]))) : x;
  const snap = (id, d) => ({ id, exists: d != null, data: () => d == null ? undefined : back(d) });
  // 変わったかどうかを15秒ごとに見る（画面を見ているときだけ）
  function poll(get, sig, cb, err) { let last, stop = false, t;
    const run = async () => { if (stop) return; if (!document.hidden || last === undefined) try { const s = await get(), k = sig(s); if (!stop && k !== last) { last = k; cb(s); } } catch (e) { if (last === undefined && err) err(e); } if (!stop) t = setTimeout(run, 15000); };
    const now = () => { clearTimeout(t); run(); }; pokes.add(now); run(); return () => { stop = true; clearTimeout(t); pokes.delete(now); }; }
  const pokes = new Set(), poke = () => pokes.forEach(f => f());
  function doc(p) {
    const parts = p.split('/'), id = parts[parts.length - 1], link = parts[0] === 'ownerLinks';
    const op = (o, data) => call('op', { op: o, p, data }).then(r => { poke(); return r; });
    return { id,
      get: async () => { if (p === 'users/admin') return snap('admin', { isCameraAdmin: true });
        if (link && !token) { key = id; return snap(id, (await call('link')).data); }   // 鍵はアドレスに書かず、見えない所で送る
        return snap(id, (await call('doc?p=' + encodeURIComponent(p))).data); },
      set: (d, o) => op(o && o.merge ? 'merge' : 'set', d), update: d => op('update', d), delete: () => op('delete'),
      onSnapshot(cb, err) { return poll(() => this.get(), s => JSON.stringify(s.data() ?? null), cb, err); } };
  }
  function collection(p, f = []) {
    const q = { doc: id => doc(p + '/' + id), add: d => call('op', { op: 'add', p, data: d }).then(r => { poke(); return r; }),
      where: (k, _, v) => collection(p, [...f, a => a.filter(x => x.data[k] === v)]),
      orderBy: (k, dir) => collection(p, [...f, a => a.slice().sort((x, y) => { const g = z => { const t = z.data[k]; return t && t.$t || t || 0; }, d = g(x) > g(y) ? 1 : g(x) < g(y) ? -1 : 0; return dir === 'desc' ? -d : d; })]),
      limit: n => collection(p, [...f, a => a.slice(0, n)]),
      get: async () => { const docs = f.reduce((a, g) => g(a), (await call('col?p=' + encodeURIComponent(p))).docs).map(d => snap(d.id, d.data)); return { docs, forEach: g => docs.forEach(g), empty: !docs.length, size: docs.length }; },
      onSnapshot: (cb, err) => poll(() => q.get(), s => JSON.stringify(s.docs.map(d => [d.id, d.data()])), cb, err) };
    return q;
  }
  const ADMIN = { uid: 'admin', email: '見えベジ 運営' }; let watchers = [];
  const setUser = u => { auth.currentUser = u; watchers.forEach(f => f(u)); };
  const auth = { currentUser: null, signInAnonymously: async () => (auth.currentUser = { uid: 'owner' }),
    onAuthStateChanged(f) { watchers.push(f); (async () => { let ok = false; if (token) try { ok = (await call('me')).admin; } catch (e) { ok = e.code === 'offline'; } if (token && !ok) { token = ''; try { localStorage.removeItem('mvAdmin'); } catch (e) {} } auth.currentUser = ok ? ADMIN : null; f(auth.currentUser); })(); } };
  return { API, auth, db: { doc, collection }, call, useKey(k) { key = k; },
    async login(pw) { token = ''; const r = await call('login', { pw }); token = r.token; try { localStorage.setItem('mvAdmin', token); } catch (e) {} setUser(ADMIN); },
    async logout() { try { await call('logout', {}); } catch (e) {} token = ''; try { localStorage.removeItem('mvAdmin'); } catch (e) {} setUser(null); },
    now: () => NOW,
    esc(s) { return String(s ?? '').replace(/[&<>"']/g, c => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c])); },
    fmt(ts) { if (!ts) return ''; const d = ts.toDate ? ts.toDate() : new Date(ts); return `${d.getMonth() + 1}/${d.getDate()} ${d.getHours()}:${String(d.getMinutes()).padStart(2, '0')}`; } };
})();
