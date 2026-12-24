-- ถอนระบบคัดเลือก ม.4 ทั้งหมด (ข้อมูลที่นักเรียนกรอกจะหายไปด้วย)
delete from public.external_systems where url like '%/m4-apply.html' or url like '%/m4-teacher.html';
drop table if exists public.m4_applications, public.m4_plans, public.m4_rounds, public.m4_audit;
do $$ declare f record; begin
  for f in select p.oid::regprocedure s from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname like 'm4\_%' loop
    execute format('drop function %s', f.s); end loop;
end $$;
