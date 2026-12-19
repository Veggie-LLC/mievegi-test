/* 見えベジ：売場の札（カメラ画像の上に置く「新入荷」「おすすめ」など）
   位置は画像の幅・高さに対する割合（0〜100）で持つので、スマホでもPCでも同じ場所に立つ。 */
window.MIEVEGI_TAGS = (() => {
  const KINDS = {
    new:  { label: '新入荷',     bg: '#1f5a32', fg: '#ffffff' },
    pick: { label: 'おすすめ',   bg: '#e0462c', fg: '#ffffff' },
    few:  { label: '残りわずか', bg: '#ffd34d', fg: '#3a2a00' },
    sold: { label: '売り切れ',   bg: '#5d655f', fg: '#ffffff' }
  };
  const esc = s => String(s ?? '').replace(/[&<>"']/g, c => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
  const today = () => new Date().toLocaleDateString('sv-SE', { timeZone: 'Asia/Tokyo' });
  const clamp = n => Math.max(0, Math.min(100, +n || 0));
  // 今日の札だけを返す（前の日の札は自動で消えた扱い）
  const todays = doc => (doc && doc.date === today() && Array.isArray(doc.tags)) ? doc.tags : [];
  const css = `
  .mvtags{position:absolute;inset:0;pointer-events:none}
  .mvtag{position:absolute;transform:translate(-50%,calc(-100% + 7px));display:flex;flex-direction:column;align-items:center;pointer-events:auto}
  .mvtag .b{display:flex;flex-direction:column;align-items:flex-start;max-width:150px;padding:4px 9px 5px;border-radius:6px;box-shadow:0 2px 8px rgba(0,0,0,.35);font:700 13px/1.3 "Zen Kaku Gothic New",sans-serif;text-align:left}
  .mvtag .k{font-size:10px;letter-spacing:.04em;opacity:.95;white-space:nowrap}
  .mvtag .n{white-space:nowrap;overflow:hidden;text-overflow:ellipsis;max-width:132px}
  .mvtag .p{font-size:12px}
  .mvtag.sold .n{text-decoration:line-through}
  .mvtag .s{width:2px;height:10px}
  .mvtag .d{width:10px;height:10px;border-radius:50%;border:2px solid #fff;box-shadow:0 1px 4px rgba(0,0,0,.4)}
  @media (min-width:900px){.mvtag .b{font-size:14px;max-width:180px}.mvtag .n{max-width:162px}}
  .mvtag-tg{position:absolute;top:8px;right:8px;z-index:3;pointer-events:auto;min-height:36px;padding:0 12px;border:0;border-radius:18px;background:rgba(0,0,0,.6);color:#fff;font:700 13px/1 "Zen Kaku Gothic New",sans-serif;cursor:pointer}
  .mv-notags .mvtag{display:none}`;
  function injectCss() { if (document.getElementById('mvtags-css')) return; const s = document.createElement('style'); s.id = 'mvtags-css'; s.textContent = css; document.head.appendChild(s); }
  // 札のHTML（editable のときは各札に data-tag 番号を付ける）
  function html(tags, editable, ids) {
    injectCss();
    return `<div class="mvtags">${(tags || []).map((t, j) => { const k = KINDS[t.kind] || KINDS.new, i = ids ? ids[j] : j;
      return `<${editable ? 'button type="button"' : 'div'} class="mvtag ${t.kind === 'sold' ? 'sold' : ''}" ${editable ? `data-tag="${i}" aria-label="${esc(k.label)} ${esc(t.name)}の札を直す"` : ''}
        data-x="${clamp(t.x)}" data-y="${clamp(t.y)}" style="left:${clamp(t.x)}%;top:${clamp(t.y)}%;${editable ? 'border:0;background:none;padding:0;cursor:grab;touch-action:none;' : ''}">
        <span class="b" style="background:${k.bg};color:${k.fg}"><span class="k">${esc(k.label)}</span>${t.name ? `<span class="n">${esc(t.name)}</span>` : ''}${t.price ? `<span class="p">${esc(t.price)}</span>` : ''}</span>
        <span class="s" style="background:${k.bg}"></span><span class="d" style="background:${k.bg}"></span></${editable ? 'button' : 'div'}>`; }).join('')}${!editable && (tags || []).length ? toggleBtn() : ''}</div>`;
  }
  // お客さん側：札で野菜が隠れて見えないときに、札をまとめて隠す／出す（この画面だけ。お店の札は消えない）
  let hidden = false;
  const toggleBtn = () => `<button type="button" class="mvtag-tg" data-tagtoggle aria-pressed="${hidden}">${hidden ? '🏷 札を出す' : '🏷 札を隠す'}</button>`;
  if (typeof document !== 'undefined' && document.addEventListener) {
    document.addEventListener('click', e => { const b = e.target.closest && e.target.closest('[data-tagtoggle]'); if (!b) return;
      e.preventDefault(); e.stopPropagation(); hidden = !hidden;
      document.documentElement.classList.toggle('mv-notags', hidden);
      document.querySelectorAll('[data-tagtoggle]').forEach(x => { x.setAttribute('aria-pressed', hidden); x.textContent = hidden ? '🏷 札を出す' : '🏷 札を隠す'; }); }, true);
  }
  // 画像が枠に合わせて切り取られて（object-fit:cover）表示されていても、
  // 札が画像の同じ場所に立つように、実際に映っている範囲から位置を計算し直す。
  function fit(layer) {
    const box = layer.parentElement, img = box && box.querySelector('img');
    if (!img || !img.naturalWidth || !img.clientWidth) return;
    const iw = img.clientWidth, ih = img.clientHeight, nw = img.naturalWidth, nh = img.naturalHeight;
    const of = getComputedStyle(img).objectFit;
    const sc = of === 'cover' ? Math.max(iw / nw, ih / nh) : of === 'contain' ? Math.min(iw / nw, ih / nh) : null;
    const dw = sc ? nw * sc : iw, dh = sc ? nh * sc : ih;
    const ox = img.offsetLeft + (iw - dw) / 2, oy = img.offsetTop + (ih - dh) / 2;
    const bw = box.clientWidth, bh = box.clientHeight;
    layer.querySelectorAll('.mvtag').forEach(t => {
      if (t.dataset.dragging) return;
      const x = ox + clamp(t.dataset.x) / 100 * dw, y = oy + clamp(t.dataset.y) / 100 * dh;
      t.style.left = x + 'px'; t.style.top = y + 'px';
      t.style.visibility = (x < 0 || x > bw || y < 0 || y > bh) ? 'hidden' : ''; // 切り取られて見えない場所の札は出さない
    });
  }
  const fitAll = () => document.querySelectorAll('.mvtags').forEach(fit);
  let queued = false;
  const later = () => { if (queued) return; queued = true; requestAnimationFrame(() => { queued = false; fitAll(); }); };
  if (typeof document !== 'undefined' && document.addEventListener) {
    document.addEventListener('load', e => { if (e.target && e.target.tagName === 'IMG') later(); }, true);
    window.addEventListener('resize', later);
    const start = () => new MutationObserver(later).observe(document.body, { childList: true, subtree: true });
    document.body ? start() : document.addEventListener('DOMContentLoaded', start);
  }
  // カメラごとの札（cam が無い札は1台目）
  const ofCam = (tags, c) => (tags || []).filter(t => (+t.cam || 0) === c);
  // 新しい札の最初の場所：すでにある札からいちばん離れた場所（重ならないように）
  const freeSpot = (tags, c) => { const mine = ofCam(tags, c); if (!mine.length) return { x: 50, y: 50 };
    const cand = []; for (const y of [30, 50, 70]) for (const x of [20, 40, 60, 80]) cand.push({ x, y });
    return cand.reduce((b, p) => { const d = Math.min(...mine.map(t => (t.x - p.x) ** 2 + (t.y - p.y) ** 2)); return d > b.d ? { ...p, d } : b; }, { d: -1 }); };
  return { KINDS, html, todays, today, clamp, esc, ofCam, fitAll, freeSpot };
})();
