/* ตรวจพอร์ต: ส่วนที่หน้านักเรียนและหน้าครูใช้ร่วมกัน */
const sb = supabase.createClient("https://ikkhjslmtjwrxzxvtokb.supabase.co", "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6Imlra2hqc2xtdGp3cnh6eHZ0b2tiIiwicm9sZSI6ImFub24iLCJpYXQiOjE3ODM3NDMzNjksImV4cCI6MjA5OTMxOTM2OX0.3OR_9mEv82Ns1LLjx5nnRwJYzrtKFtWCWd1bPuQfNKU");
const $ = id => document.getElementById(id);
const esc = s => String(s ?? "").replace(/[&<>"']/g, c => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));
let toastT;
function toast(t) { $("toast").textContent = t; $("toast").classList.add("show"); clearTimeout(toastT); toastT = setTimeout(() => $("toast").classList.remove("show"), 3500); }
/* กล่องข้อความ: ข้อผิดพลาดให้โปรแกรมอ่านหน้าจออ่านทันที */
function say(id, t, c = "") { $(id).innerHTML = t ? `<div class="msg ${c}" role="${c === "err" ? "alert" : "status"}">${esc(t)}</div>` : ""; }
const fmtDate = (d, time) => d ? new Date(d).toLocaleString("th-TH", { day: "numeric", month: "short", year: "numeric", timeZone: "Asia/Bangkok", ...(time ? { hour: "2-digit", minute: "2-digit" } : {}) }) : "";
const ST = { pass: "ผ่าน", improve: "ควรปรับ", missing: "ไม่พบ", unsure: "ไม่แน่ใจ" };
const errText = e => /fetch|network/i.test(e?.message || "") ? "เชื่อมต่อไม่ได้ กรุณาเช็กอินเทอร์เน็ตแล้วลองใหม่" : (e?.message || "เกิดข้อผิดพลาด");
async function copyText(t, box) {
  try { await navigator.clipboard.writeText(t); }
  catch { box.closest("details")?.setAttribute("open", ""); box.focus(); box.select(); if (!document.execCommand("copy")) return toast("คัดลอกไม่ได้ ให้กดค้างที่ข้อความแล้วเลือกคัดลอก"); }
  toast("คัดลอกคำสั่งแล้ว");
}
/* ถามยืนยัน: กด Esc = ไม่ทำ */
function ask(title, body, yes, danger) {
  return new Promise(done => {
    const d = document.createElement("dialog"), back = document.activeElement; d.className = "small"; d.setAttribute("aria-labelledby", "askT");
    d.innerHTML = `<h2 id="askT">${esc(title)}</h2><p style="margin:8px 0 16px">${esc(body)}</p><div class="row"><button class="btn ghost" data-v="0" autofocus>ไม่ใช่ตอนนี้</button><button class="btn ${danger ? "danger" : ""}" data-v="1">${esc(yes)}</button></div>`;
    d.onclick = e => { if (e.target.dataset.v) d.close(e.target.dataset.v); };
    d.onclose = () => { d.remove(); back?.isConnected && back.focus(); done(d.returnValue === "1"); };
    document.body.append(d); d.showModal();
  });
}
/* แท็บ: ลูกศรซ้ายขวา Home End ตามแบบมาตรฐาน · onPick คืน false = ไม่ให้เปลี่ยน */
function tabs(list, onPick) {
  const bs = [...list.querySelectorAll("[role=tab]")];
  const set = async (b, focus) => { if (await onPick(b.id) === false) return; mark(b.id); if (focus) b.focus(); };
  const mark = id => bs.forEach(x => { const on = x.id === id; x.setAttribute("aria-selected", on); x.tabIndex = on ? 0 : -1; });
  bs.forEach((b, i) => { b.onclick = () => set(b); b.onkeydown = e => { const j = { ArrowRight: (i + 1) % bs.length, ArrowLeft: (i - 1 + bs.length) % bs.length, Home: 0, End: bs.length - 1 }[e.key]; if (j != null) { e.preventDefault(); set(bs[j], true); } }; });
  mark(bs.find(b => b.getAttribute("aria-selected") === "true").id); return mark;
}
const pg = s => esc(String(s).replace(/^หน้า(ที่)?\s*/, ""));
function reportHTML(c) {
  const ok = c.file_ok && c.must_ok === c.must_total, unsure = c.results.filter(r => r.status === "unsure").length;
  const line = (it, i) => { const r = c.results[i]; return `<li><div class="row"><span class="pill ${r.status}">${ST[r.status]}</span><b class="grow">${esc(it.label)}</b></div>${it.page || r.pages ? `<div class="muted">${[r.pages && "พอร์ตหน้า " + pg(r.pages), it.page && "ประกาศหน้า " + pg(it.page)].filter(Boolean).join(" · ")}</div>` : ""}${r.reason ? `<div>${esc(r.reason)}</div>` : ""}${r.fix && r.status !== "pass" ? `<div class="fix"><b>ควรแก้:</b> ${esc(r.fix)}</div>` : ""}</li>`; };
  const pick = k => c.items.map((it, i) => it.kind === k ? line(it, i) : "").join(""), must = pick("must"), score = pick("score");
  return `<div class="msg ${ok ? "ok" : "err"}">${ok ? "เงื่อนไขบังคับครบแล้ว ก่อนส่งจริงให้เทียบกับประกาศอีกครั้ง" : "ยังมีเงื่อนไขบังคับที่ไม่ครบ แก้ส่วนนี้ก่อน เพราะอาจไม่ผ่านการพิจารณาแม้หัวข้ออื่นจะดี"}</div>
  <div class="stats"><div class="stat ${c.must_ok === c.must_total ? "good" : "bad"}"><span class="muted">เงื่อนไขบังคับ</span><b>${c.must_ok}/${c.must_total}</b></div><div class="stat ${c.file_ok ? "good" : "bad"}"><span class="muted">หน้าและขนาดไฟล์</span><b>${c.file_ok ? "ผ่าน" : "ไม่ผ่าน"}</b><span class="muted">${c.page_count} หน้า · ${c.file_mb} MB</span></div>${c.score == null ? "" : `<div class="stat"><span class="muted">ตรงกับหัวข้อคะแนน</span><b>${Math.round(c.score)}%</b></div>`}</div>
  ${c.top_fixes?.length ? `<h3>เรื่องที่ควรแก้ก่อน</h3><ol style="margin:6px 0 14px">${c.top_fixes.map(f => `<li>${esc(f)}</li>`).join("")}</ol>` : ""}
  ${unsure ? `<p>มี ${unsure} ข้อที่ไม่แน่ใจ ให้เปิดพอร์ตเช็กเอง</p>` : ""}${c.blank_pages?.length ? `<p>หน้าที่ดูเหมือนว่างเปล่า: หน้า ${c.blank_pages.join(", ")}</p>` : ""}
  ${must ? `<h3 style="margin-top:12px">เงื่อนไขบังคับ</h3><ul class="items">${must}</ul>` : ""}${score ? `<h3 style="margin-top:12px">หัวข้อที่ใช้ให้คะแนน</h3><ul class="items">${score}</ul>` : ""}
  <p class="muted" style="margin-top:10px">ผลนี้มาจาก AI ที่นักเรียนใช้เอง อาจผิดพลาดได้ ไม่ใช่ผลการคัดเลือกของมหาวิทยาลัย</p>`;
}
