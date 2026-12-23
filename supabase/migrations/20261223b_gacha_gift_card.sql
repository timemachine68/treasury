-- การ์ดเมนู "ซุ้มกาชาของขวัญปีใหม่" (เห็นเฉพาะครู) · ไม่มีตารางใหม่ รายชื่อและผลเก็บในเครื่องที่เปิดเท่านั้น
insert into public.external_systems (title, description, url, icon, visible_to, sort_order, category, student_grades)
select 'ซุ้มกาชาของขวัญปีใหม่', 'พิมพ์ชื่อผู้ร่วมจับ แล้วหมุนตู้ว่าใครได้ของขวัญของใคร ไม่มีใครได้ของตัวเอง', 'https://timemachine68.github.io/treasury/gacha-gift.html', '🎁', array['teacher'], 33, null, null
where not exists (select 1 from public.external_systems where url = 'https://timemachine68.github.io/treasury/gacha-gift.html');
