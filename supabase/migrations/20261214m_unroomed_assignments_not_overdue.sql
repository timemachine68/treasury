-- ครูกำหนด 14 ธ.ค. 2569: งานที่ไม่ระบุห้อง (class_rooms ว่าง) ไม่นับเป็น "ค้างส่ง"
-- (ยังนับในจำนวนงานทั้งหมด/ส่งแล้ว และแสดงเป็น "ยังไม่ส่ง" ในโปรไฟล์)
-- + เลิกใช้หน้า overdue-tracker.html (ข้อมูลรายห้องดูที่ classroom.html ที่เดียว): ลบการ์ดและเอาออกจาก appsOnly
do $do$
declare d text; n text;
begin
  d := pg_get_functiondef('public.student_summary(text,uuid)'::regprocedure);
  n := replace(d, $a$sub.id is null and (a.due_at is null or a.due_at < now())$a$,
                  $a$sub.id is null and cardinality(coalesce(a.class_rooms, '{}')) > 0 and (a.due_at is null or a.due_at < now())$a$);
  if (length(n) - length(d)) <> 2 * length($a$ and cardinality(coalesce(a.class_rooms, '{}')) > 0$a$) then
    raise exception 'student_summary: แก้ไม่ครบ 2 จุด';
  end if;
  execute n;

  d := pg_get_functiondef('public.student_profile_360(uuid)'::regprocedure);
  n := replace(d, $a$s.id is null and (a.due_at is null or a.due_at < now())$a$,
                  $a$s.id is null and cardinality(coalesce(a.class_rooms, '{}')) > 0 and (a.due_at is null or a.due_at < now())$a$);
  if (length(n) - length(d)) <> 2 * length($a$ and cardinality(coalesce(a.class_rooms, '{}')) > 0$a$) then
    raise exception 'student_profile_360: แก้ไม่ครบ 2 จุด';
  end if;
  execute n;
end $do$;

delete from public.external_systems where id = '7143d06a-f09a-48ca-bee5-ecf2cf7e32cd' and url like '%overdue-tracker.html';
update public.profiles
   set menu_permissions = jsonb_set(menu_permissions, '{appsOnly}', (menu_permissions->'appsOnly') - '7143d06a-f09a-48ca-bee5-ecf2cf7e32cd')
 where jsonb_typeof(menu_permissions->'appsOnly') = 'array' and (menu_permissions->'appsOnly') ? '7143d06a-f09a-48ca-bee5-ecf2cf7e32cd';

revoke all on function public.student_summary(text, uuid) from public, anon;
grant execute on function public.student_summary(text, uuid) to authenticated;
revoke all on function public.student_profile_360(uuid) from public, anon;
grant execute on function public.student_profile_360(uuid) to authenticated;
