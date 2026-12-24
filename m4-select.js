// กติกาคัดเลือก ม.4 (ใช้ใน m4-teacher.html) — เกรดเป็นจำนวนเต็ม เช่น 3.25 = 325
// รอบ 1 อันดับ 1 เรียงเกรด → รอบ 2 ที่เหลือแข่งอันดับ 2 → รอบ 3 สุ่มแผนที่ใกล้เคียงให้คนที่ยังไม่ได้ที่
// S: {id,g,c1,c2,ok}  P: {id,cap,min,tags}  D: ผลที่กรรมการเลือกกรณีเกรดเท่ากัน  seed: เลขสุ่มของรอบ
function m4Allocate(S, P, D = {}, seed = 1) {
  const out = {}, ties = [], left = {}, pl = {};
  P.forEach(p => { left[p.id] = p.cap; pl[p.id] = p; });
  const why = (s, c) => !pl[c] ? 'none' : s.g < pl[c].min ? 'low' : 'full';
  const round = (r, list) => {
    let open = false;
    for (const p of P) {
      const a = list.filter(s => (r === 1 ? s.c1 : s.c2) === p.id && s.g >= p.min).sort((x, y) => y.g - x.g || (x.id < y.id ? -1 : 1));
      const cap = left[p.id], put = s => { out[s.id] = { st: 'in', p: p.id, r }; left[p.id]--; };
      if (a.length <= cap) { a.forEach(put); continue; }
      if (!cap) continue;
      const g = a[cap - 1].g;
      if (a[cap].g !== g) { a.slice(0, cap).forEach(put); continue; }
      const sure = a.filter(s => s.g > g), tied = a.filter(s => s.g === g), k = cap - sure.length;
      sure.forEach(put);
      const key = [r, p.id, g, k, ...tied.map(s => s.id)].join('|'), ids = tied.map(s => s.id);
      const d = [...new Set(D[key] || [])].filter(id => ids.includes(id));
      if (d.length === k) d.forEach(id => { out[id] = { st: 'in', p: p.id, r, by: 'com' }; left[p.id]--; });
      else { open = true; tied.forEach(s => out[s.id] = { st: 'wait', p: p.id, r }); ties.push({ key, r, p: p.id, g, k, ids }); }
    }
    return open;
  };
  const ok = S.filter(s => s.ok !== false && Number.isInteger(s.g));
  const okIds = new Set(ok.map(s => s.id));
  S.forEach(s => { if (!okIds.has(s.id)) out[s.id] = { st: 'bad' }; });
  const o1 = round(1, ok); let stage = o1 ? 1 : 2;
  if (!o1 && !round(2, ok.filter(s => !out[s.id]))) stage = 3;
  const rest = ok.filter(s => !out[s.id]);
  const w = s => ({ w1: why(s, s.c1), w2: why(s, s.c2) });
  if (stage < 3) rest.forEach(s => out[s.id] = { st: 'next', ...w(s) });
  else {
    let t = seed >>> 0;
    const rnd = () => { t = t + 0x6D2B79F5 | 0; let x = Math.imul(t ^ t >>> 15, 1 | t); x = x + Math.imul(x ^ x >>> 7, 61 | x) ^ x; return ((x ^ x >>> 14) >>> 0) / 4294967296; };
    // จำนวนคนมากที่สุดที่ยังจัดที่ให้ได้ (คนเกรดน้อยมีแผนให้เลือกน้อยกว่า จึงนับก่อน)
    const most = (list, L) => { let n = 0; for (const s of [...list].sort((a, b) => a.g - b.g)) { let seats = 0; for (const p of P) if (p.min <= s.g) seats += L[p.id]; if (seats > n) n++; } return n; };
    const near = (s, p) => { const c = x => pl[x] ? p.tags.filter(t => pl[x].tags.includes(t)).length : 0; return 2 * c(s.c1) + c(s.c2); };
    const q = [...rest].sort((a, b) => a.id < b.id ? -1 : 1).map(s => [s, rnd()]).sort((a, b) => b[0].g - a[0].g || a[1] - b[1]).map(x => x[0]);
    while (q.length) {
      const s = q.shift(), goal = most([s, ...q], left);
      const can = P.filter(p => left[p.id] > 0 && s.g >= p.min && 1 + most(q, { ...left, [p.id]: left[p.id] - 1 }) === goal);
      if (!can.length) { out[s.id] = { st: 'out', ...w(s) }; continue; }
      const best = Math.max(...can.map(p => near(s, p))), pool = can.filter(p => near(s, p) === best);
      const p = pool[Math.floor(rnd() * pool.length)];
      out[s.id] = { st: 'in', p: p.id, r: 3, ...w(s) }; left[p.id]--;
    }
  }
  return { out, ties, left, stage };
}
if (typeof module !== 'undefined') module.exports = { m4Allocate };
