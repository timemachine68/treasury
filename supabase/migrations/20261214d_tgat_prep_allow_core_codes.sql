-- ฝึกข้อสอบ TGAT/TPAT v2 (ต่อ): อนุญาตรหัสวิชาหลัก TGAT1–3, TPAT3, TPAT5 ในตาราง
-- เดิม check constraint ห้ามรหัสเหล่านี้ เพราะวิชาหลักฝังอยู่ในหน้าเว็บ — v2 ย้ายขึ้นฐานข้อมูลแล้ว
-- ทำให้ tgat_prep_import() นำเข้าไม่ได้ (เจอตอนนำเข้าจริง 14 ธ.ค. 2569) · apply ผ่าน Supabase MCP แล้ว
alter table public.tgat_prep_subjects drop constraint if exists tgat_prep_subjects_code_check;
alter table public.tgat_prep_subjects add constraint tgat_prep_subjects_code_check check (code ~ '^[A-Z0-9_]{2,20}$');
-- quota ว่างได้ (= ใช้ทั้งหมด) · ข้อจำกัดเดิมซ้ำกับ tgat_prep_groups_quota_chk
alter table public.tgat_prep_groups drop constraint if exists tgat_prep_groups_quota_check;
