-- classroom_room_extras: รายการงานของห้องใช้กติกาเดียวกับ student_summary (class_rooms ว่าง = ทุกห้อง)
do $do$
declare d text := pg_get_functiondef('public.classroom_room_extras(text)'::regprocedure); n text;
begin
  n := replace(d, $a$from assignments where p_room = any(class_rooms)$a$,
                  $a$from assignments where (p_room = any(class_rooms) or class_rooms is null or cardinality(class_rooms) = 0)$a$);
  if n = d then raise exception 'classroom_room_extras: ไม่พบจุดที่จะแก้'; end if;
  execute n;
end $do$;
revoke all on function public.classroom_room_extras(text) from public, anon;
grant execute on function public.classroom_room_extras(text) to authenticated;
