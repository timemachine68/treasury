-- รายงานผู้บริหาร: โรงเรียนเดิมของนักเรียนทั้งระดับชั้น
-- เฉพาะครูแนะแนว/ผู้ดูแลระบบ (iv_is_staff) · โรงเรียนที่มีนักเรียนน้อยกว่า 3 คนรวมเป็น "โรงเรียนอื่น" (ตามหลัก min_group ของรายงานเดิม)
create or replace function public.report_prev_school(p_year text default null)
returns jsonb language plpgsql stable security definer
set search_path = public, pg_temp
as $fn$
declare
  v_cur int := public.th_academic_year(now());
  v_year int;
  v jsonb;
begin
  if not public.iv_is_staff() then
    raise exception 'ไม่มีสิทธิ์ดูรายงานนี้' using errcode = '42501';
  end if;
  v_year := case when coalesce(trim(p_year), '') ~ '^[0-9]{4}$' then trim(p_year)::int else v_cur end;
  if v_year < 2560 or v_year > v_cur then
    raise exception 'ปีการศึกษาไม่ถูกต้อง' using errcode = '22023';
  end if;

  with roster as (
    select p.id, split_part(p.class_room, '/', 1) grade, nullif(btrim(p.previous_school), '') ps
      from profiles p
     where v_year = v_cur and p.role = 'student' and p.status = 'active'
       and p.class_room ~ '^ม\.[1-6]/'
    union all
    select y.profile_id, split_part(y.class_room, '/', 1), nullif(btrim(p.previous_school), '')
      from student_year_rooms y join profiles p on p.id = y.profile_id
     where v_year <> v_cur and y.academic_year = v_year and y.class_room ~ '^ม\.[1-6]/'
  ),
  keyed as (
    select r.*, lower(regexp_replace(regexp_replace(regexp_replace(r.ps, '\(.*?\)', '', 'g'),
             '^\s*(โรงเรียน|ร\.ร\.|รร\.)\s*', ''), '\s+', '', 'g')) k
      from roster r where r.ps is not null
  ),
  by_school as (
    select k, count(*)::int n,
           mode() within group (order by ps) name
      from keyed where k <> '' group by k
  ),
  shown as (select * from by_school where n >= 3),
  grades as (select unnest(array['ม.1','ม.2','ม.3','ม.4','ม.5','ม.6']) g)
  select jsonb_build_object(
    'year', v_year,
    'min_group', 3,
    'total', (select count(*) from roster),
    'filled', (select count(*) from keyed where k <> ''),
    'schools_total', (select count(*) from by_school),
    'by_grade', (select jsonb_agg(jsonb_build_object('grade', g.g,
                   'total', (select count(*) from roster r where r.grade = g.g),
                   'filled', (select count(*) from keyed r where r.grade = g.g and r.k <> '')) order by g.g) from grades g),
    'schools', (select coalesce(jsonb_agg(jsonb_build_object('name', s.name, 'n', s.n,
                   'grades', (select jsonb_object_agg(g.g, (select count(*) from keyed r where r.k = s.k and r.grade = g.g)) from grades g))
                   order by s.n desc, s.name), '[]'::jsonb) from shown s),
    'other_schools', (select count(*) from by_school where n < 3),
    'other_students', (select coalesce(sum(n), 0) from by_school where n < 3)
  ) into v;
  return v;
end $fn$;
revoke all on function public.report_prev_school(text) from public, anon;
grant execute on function public.report_prev_school(text) to authenticated;
