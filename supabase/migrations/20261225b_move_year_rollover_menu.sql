-- ย้ายเมนู "เปลี่ยนปีการศึกษา" ไปแท็บจัดการบัญชีใน index.html จึงเอาการ์ดออกจาก "ระบบของเรา"
-- รันหลังอัปโหลด index.html แล้วเท่านั้น (ไม่อย่างนั้นเมนูจะหายไปชั่วคราว)
-- ไม่แตะ RPC และสิทธิ์: rollover_preview / rollover_commit ยังเช็ค iv_is_staff()
delete from public.external_systems
where id = 'c10a1395-4d95-4fd9-8d71-714cb73f2124' and title = 'เปลี่ยนปีการศึกษา';

-- ย้อนกลับ:
-- insert into public.external_systems (id, title, description, url, icon, visible_to, sort_order) values
-- ('c10a1395-4d95-4fd9-8d71-714cb73f2124', 'เปลี่ยนปีการศึกษา', 'เลื่อนชั้น ม.1 ม.2 ม.4 ม.5 (ห้องเดิม) ม.3 และ ม.6 จบการศึกษา เก็บบัญชีคนจบ 1 ปีแล้วปิดล็อกอิน — ทำปีละครั้ง',
--  'https://timemachine68.github.io/treasury/year-rollover.html', '🎓', '{admin}', 16);
