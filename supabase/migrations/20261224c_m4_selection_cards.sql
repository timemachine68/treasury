-- การ์ดเมนูคัดเลือก ม.4 (เห็นเฉพาะครูแนะแนวกับแอดมิน รันหลัง 20261224e) — รันหลังหน้าเว็บขึ้นจริงแล้ว
-- การ์ดนักเรียนและหน้า m4-apply.html ยังไม่เปิด จะเพิ่มเมื่อครูสั่ง
insert into public.external_systems (title, description, url, icon, visible_to, sort_order, category, student_grades)
select 'คัดเลือก ม.4 (หน้าครู)', 'ยืนยันเกรด จัดที่นั่ง 2 อันดับ สุ่มแผนที่เหลือ และประกาศผล',
  'https://timemachine68.github.io/treasury/m4-teacher.html', '🎯', array['guidance'], 3, null, null
where not exists (select 1 from public.external_systems e where e.url = 'https://timemachine68.github.io/treasury/m4-teacher.html');
