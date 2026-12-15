-- หน้าห้องเรียน: แสดง/เตือนเฉพาะทุนที่ชั้นของห้องนั้นสมัครได้ (eligibility_rules.allowed_levels)
-- ทุนที่ไม่กำหนดชั้น = ทุกชั้นสมัครได้ · ส่งเงื่อนไขเพศ (gender) ไปแสดงด้วย
-- (patch classroom_room_extras ด้วย replace(pg_get_functiondef) ตามที่ apply ในฐานข้อมูลแล้ว)
--   where status = 'open'
--     and (jsonb_typeof(eligibility_rules->'allowed_levels') is distinct from 'array'
--          or jsonb_array_length(eligibility_rules->'allowed_levels') = 0
--          or eligibility_rules->'allowed_levels' ? split_part(p_room, '/', 1))
revoke all on function public.classroom_room_extras(text,int) from public, anon;
grant execute on function public.classroom_room_extras(text,int) to authenticated;
