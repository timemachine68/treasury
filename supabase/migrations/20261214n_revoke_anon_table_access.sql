-- ถอนสิทธิ์ตาราง/view ทั้งหมดใน public จาก anon (คนที่ยังไม่ login)
-- ตรวจก่อนถอน 14 ธ.ค. 2569: เป็น anon ทุกตารางเห็น 0 แถวหรือถูกปฏิเสธอยู่แล้ว (RLS) → ถอนเป็นชั้นป้องกันเพิ่ม
-- หน้าสาธารณะใช้ RPC SECURITY DEFINER (public_news, public_calendar, peer_shared_resources) จึงไม่กระทบ
-- โมดูลใหม่ที่ต้องให้คนไม่ login อ่าน: ทำเป็น RPC อย่า grant ตารางให้ anon
do $do$
declare r record;
begin
  for r in select c.relname from pg_class c join pg_namespace n on n.oid = c.relnamespace
           where n.nspname = 'public' and c.relkind in ('r','p','v','m','f') loop
    execute format('revoke all on table public.%I from anon', r.relname);
  end loop;
end $do$;
-- ตารางที่สร้างใหม่ (โดย role postgres) จะไม่ได้สิทธิ์ anon อัตโนมัติ
alter default privileges for role postgres in schema public revoke all on tables from anon;
