-- เพิ่ม prev_schools (profile_id -> โรงเรียนเดิม) ใน classroom_room_extras
-- ทำผ่าน replace(pg_get_functiondef) ใน do-block; สิทธิ์เหมือนเดิม (ครูแนะแนว/admin เท่านั้น)
revoke all on function public.classroom_room_extras(text, int) from public, anon;
grant execute on function public.classroom_room_extras(text, int) to authenticated;
