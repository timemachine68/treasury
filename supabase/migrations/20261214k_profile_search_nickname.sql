-- ค้นหานักเรียน (หน้าภาพรวมนักเรียนใน index.html + student-profile.html) ค้นด้วยชื่อเล่นได้ด้วย
-- (แทนการค้นในตารางเดิมของแท็บภาพรวม 360° ที่เลิกใช้แล้ว)
do $do$
declare d text := pg_get_functiondef('public.student_profile_search(text)'::regprocedure); n text;
begin
  n := replace(d, $a$(p.display_name ilike '%' || v_like || '%'$a$,
                  $a$(p.display_name ilike '%' || v_like || '%'
             or p.nickname ilike '%' || v_like || '%'$a$);
  if n = d then raise exception 'student_profile_search: ไม่พบจุดที่จะแก้'; end if;
  execute n;
end $do$;
revoke all on function public.student_profile_search(text) from public, anon;
grant execute on function public.student_profile_search(text) to authenticated;
