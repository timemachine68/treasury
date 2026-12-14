-- หน้าห้องเรียน: เลือกปีการศึกษาย้อนหลังได้ + ทุกตัวเลขในมุมมองรายห้องนับเฉพาะปีที่เลือก
-- ห้องของปีที่ผ่านมาอ่านจาก student_year_rooms (บันทึกตอนกดเปลี่ยนปี) · ปีปัจจุบันใช้ profiles.class_room
-- กติกากลางเดิมคงไว้ทั้งหมด (ดู 20261214j / 20261214m) และเพิ่ม:
--   รายห้อง/ทั้งโรงเรียน (p_profile ว่าง): งาน = สร้างในปีการศึกษานั้น · ทุน = academic_year ของทุน · โควตา/ช้างเผือก = ปีที่ส่งใบสมัคร
--     ผลงาน = academic_year ของกิจกรรม · ซ้อมสัมภาษณ์/TGAT/หนังสืออนุญาต = ปีที่ทำ · จุดแข็ง = ผลล่าสุดที่ทำไม่เกินปีนั้น
--     วันสัมภาษณ์ถัดไป = เฉพาะปีปัจจุบัน
--   รายคน (p_profile): ทุกปี แต่ "งานของห้อง" จับคู่ห้องของนักเรียนในปีที่สร้างงาน (กันงานปีก่อนของห้องชื่อเดียวกันไปนับให้รุ่นใหม่)

drop function if exists public.classroom_overview();
drop function if exists public.classroom_room_extras(text);
drop function if exists public.classroom_student_stats(text);
drop function if exists public.student_summary(text, uuid);

create function public.student_summary(p_room text default null, p_profile uuid default null, p_year int default null)
returns table (
  profile_id uuid, class_room text, student_id text, display_name text, nickname text,
  avatar_path text, school_photo_path text,
  assign_total int, assign_done int, assign_overdue int, overdue_titles text[],
  riasec text,
  iv_sets int, iv_avg numeric, next_iv date, next_iv_target text,
  sch_applied int, sch_approved int, sch_pending int, sch_names text,
  survey_status text, survey_chosen text, survey_admits int,
  quota_applied int, quota_ok int, cp_applied int,
  awards int, tgat_attempts int, work_permits int
)
language plpgsql stable security invoker set search_path = public
as $$
declare
  v_cur int := th_academic_year(now());
  v_year int := coalesce(p_year, v_cur);
  v_room_mode boolean := p_profile is null;
  v_past boolean := p_profile is null and coalesce(p_year, v_cur) <> v_cur;
begin
  if not iv_is_staff() then
    raise exception 'เฉพาะครูแนะแนวและผู้ดูแลระบบ' using errcode = '42501';
  end if;
  if p_room is not null and p_room !~ '^ม\.[1-6]/\d{1,2}$' then
    raise exception 'รูปแบบห้องไม่ถูกต้อง' using errcode = '22023';
  end if;
  if p_year is not null and (p_year < 2560 or p_year > v_cur) then
    raise exception 'ปีการศึกษาไม่ถูกต้อง' using errcode = '22023';
  end if;

  return query
  with st as (
    -- ปีปัจจุบัน / รายคน
    select p.id, p.class_room, p.student_id::text as student_id, p.display_name, p.nickname,
           p.avatar_path, p.school_photo_path
    from profiles p
    where not v_past and p.role = 'student'
      and (case when p_profile is not null then p.id = p_profile
                else p.status = 'active' and p.class_room ~ '^ม\.[1-6]/\d{1,2}$'
                     and (p_room is null or p.class_room = p_room) end)
    union all
    -- ปีที่ผ่านมา: ห้องตามที่บันทึกไว้ตอนเปลี่ยนปี (รวมคนที่จบไปแล้ว)
    select p.id, y.class_room, p.student_id::text, p.display_name, p.nickname,
           p.avatar_path, p.school_photo_path
    from student_year_rooms y join profiles p on p.id = y.profile_id
    where v_past and y.academic_year = v_year and p.role = 'student'
      and y.class_room ~ '^ม\.[1-6]/\d{1,2}$'
      and (p_room is null or y.class_room = p_room)
  ),
  asg0 as (
    select s.id as sid, a.id as aid, a.title, a.due_at, a.class_rooms,
           case when th_academic_year(a.created_at) = v_year then s.class_room
                else (select y.class_room from student_year_rooms y
                      where y.profile_id = s.id and y.academic_year = th_academic_year(a.created_at)) end as rm
    from st s
    join assignments a on (not v_room_mode or th_academic_year(a.created_at) = v_year)
  ),
  asg as (
    select g.sid as id,
           count(*)::int as total,
           count(sub.id)::int as done,
           count(*) filter (where sub.id is null and cardinality(coalesce(g.class_rooms, '{}')) > 0 and (g.due_at is null or g.due_at < now()))::int as overdue,
           (array_agg(g.title order by g.due_at) filter (where sub.id is null and cardinality(coalesce(g.class_rooms, '{}')) > 0 and (g.due_at is null or g.due_at < now())))[1:5] as titles
    from asg0 g
    left join submissions sub on sub.assignment_id = g.aid and sub.student_id = g.sid
    where g.rm is not null and (g.rm = any(g.class_rooms) or cardinality(coalesce(g.class_rooms, '{}')) = 0)
    group by g.sid
  ),
  ria as (
    select distinct on (sa.student_id) sa.student_id,
      (select string_agg(t.k, ' · ' order by t.v desc, t.k)
         from (select k, (sa.scores->>k)::numeric as v from jsonb_object_keys(sa.scores) k
               where (sa.scores->>k) ~ '^-?\d+(\.\d+)?$'
               order by 2 desc, 1 limit 3) t) as code
    from strength_assessments sa join st on st.id = sa.student_id
    where not v_room_mode or sa.done_at is null or th_academic_year(sa.done_at) <= v_year
    order by sa.student_id, sa.done_at desc nulls last
  ),
  ivs as (
    select se.student_id, count(distinct se.id)::int as sets,
           round(avg(sc.score) filter (where sc.scorer_role = 'teacher'), 1) as avg_score
    from iv_sessions se join st on st.id = se.student_id
    left join iv_scores sc on sc.session_id = se.id
    where se.status <> 'draft'
      and (not v_room_mode or th_academic_year(coalesce(se.submitted_at, se.created_at)) = v_year)
    group by se.student_id
  ),
  ivd as (
    select distinct on (d.student_id) d.student_id, d.interview_date,
           nullif(concat_ws(' ', coalesce(u.short_name, d.target_university), d.target_faculty), '') as target
    from iv_interview_dates d join st on st.id = d.student_id
    left join iv_universities u on u.id = d.university_id
    where not v_past and d.interview_date >= (now() at time zone 'Asia/Bangkok')::date
    order by d.student_id, d.interview_date
  ),
  sch as (
    select ap.profile_id, count(*)::int as applied,
           count(*) filter (where ap.status = 'approved')::int as approved,
           count(*) filter (where ap.status in ('submitted','under_review','shortlisted'))::int as pending,
           string_agg(sc.name, ', ' order by ap.submitted_at desc) as names
    from applications ap join st on st.id = ap.profile_id
    join scholarships sc on sc.id = ap.scholarship_id
    where ap.status <> 'withdrawn' and (not v_room_mode or sc.academic_year = v_year::text)
    group by ap.profile_id
  ),
  sur as (
    select distinct on (r.student_id) r.student_id, r.status,
           (select concat_ws(' ', coalesce(u.short_name, a.institution), a.faculty)
              from survey_admissions a left join iv_universities u on u.id = a.university_id
              where a.response_id = r.id and a.is_chosen limit 1) as chosen,
           (select count(*) from survey_admissions a where a.response_id = r.id)::int as admits
    from survey_responses r join st on st.id = r.student_id
    join survey_rounds rd on rd.id = r.round_id
    where (not v_room_mode or rd.academic_year = v_year::text)
    order by r.student_id, rd.academic_year desc, r.submitted_at desc nulls last
  ),
  quo as (
    select q.profile_id, count(*)::int as applied,
           count(*) filter (where q.status in ('approved','promoted'))::int as ok
    from quota_applications q join st on st.id = q.profile_id
    where q.status <> 'withdrawn' and (not v_room_mode or th_academic_year(q.submitted_at) = v_year)
    group by q.profile_id
  ),
  cp as (
    select c.profile_id, count(*)::int as n
    from chang_phueak_applications c join st on st.id = c.profile_id
    where not v_room_mode or th_academic_year(c.submitted_at) = v_year
    group by c.profile_id
  ),
  aw as (
    select ap.profile_id, count(*)::int as n
    from award_participants ap join st on st.id = ap.profile_id
    join award_events e on e.id = ap.event_id
    where e.status = 'verified' and (not v_room_mode or e.academic_year = v_year)
    group by ap.profile_id
  ),
  tg as (
    select t.student_id, count(*)::int as n
    from tgat_prep_attempts t join st on st.id = t.student_id
    where not v_room_mode or th_academic_year(t.completed_at) = v_year
    group by t.student_id
  ),
  wp as (
    select w.student_id, count(*)::int as n
    from work_permit_requests w join st on st.id = w.student_id
    where w.status <> 'cancelled' and (not v_room_mode or th_academic_year(w.created_at) = v_year)
    group by w.student_id
  )
  select s.id, s.class_room, s.student_id, s.display_name, s.nickname, s.avatar_path, s.school_photo_path,
         coalesce(asg.total, 0), coalesce(asg.done, 0), coalesce(asg.overdue, 0), coalesce(asg.titles, '{}'),
         ria.code,
         coalesce(ivs.sets, 0), ivs.avg_score, ivd.interview_date, ivd.target,
         coalesce(sch.applied, 0), coalesce(sch.approved, 0), coalesce(sch.pending, 0), sch.names,
         sur.status, nullif(sur.chosen, ''), coalesce(sur.admits, 0),
         coalesce(quo.applied, 0), coalesce(quo.ok, 0), coalesce(cp.n, 0),
         coalesce(aw.n, 0), coalesce(tg.n, 0), coalesce(wp.n, 0)
  from st s
  left join asg on asg.id = s.id
  left join ria on ria.student_id = s.id
  left join ivs on ivs.student_id = s.id
  left join ivd on ivd.student_id = s.id
  left join sch on sch.profile_id = s.id
  left join sur on sur.student_id = s.id
  left join quo on quo.profile_id = s.id
  left join cp on cp.profile_id = s.id
  left join aw on aw.profile_id = s.id
  left join tg on tg.student_id = s.id
  left join wp on wp.student_id = s.id
  order by s.class_room, s.student_id nulls last, s.id;
end $$;

create function public.classroom_student_stats(p_room text default null, p_year int default null)
returns table (
  profile_id uuid, class_room text, student_id text, display_name text, nickname text,
  avatar_path text, school_photo_path text,
  assign_total int, assign_done int, assign_overdue int, overdue_titles text[],
  riasec text,
  iv_sets int, iv_avg numeric, next_iv date, next_iv_target text,
  sch_applied int, sch_approved int, sch_pending int, sch_names text,
  survey_status text, survey_chosen text, survey_admits int,
  quota_applied int, quota_ok int, cp_applied int,
  awards int, tgat_attempts int, work_permits int
)
language sql stable security invoker set search_path = public
as $$ select * from public.student_summary(p_room, null, p_year) $$;

create function public.classroom_overview(p_year int default null)
returns table (
  class_room text, grade int, room_no int, n int, n_photo int,
  n_assign_target int, n_assign_clear int, n_overdue int,
  n_strength int, n_iv int, n_sch int, n_survey int, n_award int, n_next_iv7 int
)
language sql stable security invoker set search_path = public
as $$
  select s.class_room,
         substring(s.class_room from 3 for 1)::int,
         split_part(s.class_room, '/', 2)::int,
         count(*)::int,
         count(*) filter (where s.avatar_path is not null or s.school_photo_path is not null)::int,
         count(*) filter (where s.assign_total > 0)::int,
         count(*) filter (where s.assign_total > 0 and s.assign_overdue = 0)::int,
         count(*) filter (where s.assign_overdue > 0)::int,
         count(*) filter (where s.riasec is not null)::int,
         count(*) filter (where s.iv_sets > 0)::int,
         count(*) filter (where s.sch_applied > 0)::int,
         count(*) filter (where s.survey_status is not null)::int,
         count(*) filter (where s.awards > 0)::int,
         count(*) filter (where s.next_iv <= (now() at time zone 'Asia/Bangkok')::date + 7)::int
  from public.student_summary(null, null, p_year) s
  group by s.class_room
  order by 2, 3;
$$;

-- ปีที่มีข้อมูลให้เลือก: ปีปัจจุบัน + ปีที่มีห้องบันทึกไว้ตอนเปลี่ยนปี
create function public.classroom_years()
returns int[]
language plpgsql stable security invoker set search_path = public
as $$
begin
  if not iv_is_staff() then
    raise exception 'เฉพาะครูแนะแนวและผู้ดูแลระบบ' using errcode = '42501';
  end if;
  return (select array_agg(y order by y desc) from (
    select th_academic_year(now()) as y
    union select distinct academic_year from student_year_rooms where academic_year >= 2560) t);
end $$;

create function public.classroom_room_extras(p_room text, p_year int default null)
returns jsonb
language plpgsql stable security invoker set search_path = public
as $$
declare r jsonb; v_cur int := th_academic_year(now()); v_year int := coalesce(p_year, th_academic_year(now()));
begin
  if not iv_is_staff() then
    raise exception 'เฉพาะครูแนะแนวและผู้ดูแลระบบ' using errcode = '42501';
  end if;
  if p_room is null or p_room !~ '^ม\.[1-6]/\d{1,2}$' then
    raise exception 'รูปแบบห้องไม่ถูกต้อง' using errcode = '22023';
  end if;
  if v_year < 2560 or v_year > v_cur then
    raise exception 'ปีการศึกษาไม่ถูกต้อง' using errcode = '22023';
  end if;
  with roster as (
    select p.id from profiles p
     where v_year = v_cur and p.role = 'student' and p.status = 'active' and p.class_room = p_room
    union all
    select y.profile_id from student_year_rooms y
     where v_year <> v_cur and y.academic_year = v_year and y.class_room = p_room
  )
  select jsonb_build_object(
    'assignments', coalesce((
      select jsonb_agg(jsonb_build_object('id', a.id, 'title', a.title, 'due_at', a.due_at,
               'type', a.submission_type, 'done', (
                 select count(*) from submissions sub join roster ro on ro.id = sub.student_id
                 where sub.assignment_id = a.id))
             order by a.due_at desc nulls last)
      from (select * from assignments
             where th_academic_year(created_at) = v_year
               and (p_room = any(class_rooms) or class_rooms is null or cardinality(class_rooms) = 0)
             order by due_at desc nulls last limit 30) a), '[]'),
    'cases_open', (
      select count(*) from counseling_logs c join roster ro on ro.id = c.student_id
      where c.deleted_at is null and c.closed_at is null and c.status <> 'ปิดเคส'
        and th_academic_year(c.session_date::timestamptz) = v_year),
    'cases_closed', (
      select count(*) from counseling_logs c join roster ro on ro.id = c.student_id
      where c.deleted_at is null and (c.closed_at is not null or c.status = 'ปิดเคส')
        and th_academic_year(c.session_date::timestamptz) = v_year),
    'open_scholarships', case when v_year = v_cur then coalesce((
      select jsonb_agg(jsonb_build_object('name', s.name, 'closes_at', s.closes_at) order by s.closes_at nulls last)
      from (select name, closes_at from scholarships where status = 'open' order by closes_at nulls last limit 10) s), '[]') else '[]'::jsonb end
  ) into r;
  return r;
end $$;

-- โปรไฟล์ 360°: summary เรียกแบบใหม่ + งานจับคู่ห้องของปีที่สร้างงาน
do $do$
declare d text := pg_get_functiondef('public.student_profile_360(uuid)'::regprocedure); n text;
begin
  n := replace(d, $a$from public.student_summary(null, p_profile_id) x$a$, $a$from public.student_summary(null, p_profile_id, null) x$a$);
  n := replace(n, $a$      where v_p.class_room is not null
        and (a.class_rooms is null or cardinality(a.class_rooms) = 0 or v_p.class_room = any(a.class_rooms))),$a$,
                  $a$      cross join lateral (select case when public.th_academic_year(a.created_at) = public.th_academic_year(now()) then v_p.class_room
                                      else (select y.class_room from public.student_year_rooms y
                                            where y.profile_id = p_profile_id and y.academic_year = public.th_academic_year(a.created_at)) end as rm) yr
      where yr.rm is not null
        and (a.class_rooms is null or cardinality(a.class_rooms) = 0 or yr.rm = any(a.class_rooms))),$a$);
  if position($a$student_summary(null, p_profile_id, null)$a$ in n) = 0 or position('yr.rm = any(a.class_rooms)' in n) = 0 then
    raise exception 'student_profile_360: แก้ไม่ครบ ยกเลิกทั้งหมด';
  end if;
  execute n;
end $do$;

revoke all on function public.student_summary(text, uuid, int) from public, anon;
revoke all on function public.classroom_student_stats(text, int) from public, anon;
revoke all on function public.classroom_overview(int) from public, anon;
revoke all on function public.classroom_years() from public, anon;
revoke all on function public.classroom_room_extras(text, int) from public, anon;
revoke all on function public.student_profile_360(uuid) from public, anon;
grant execute on function public.student_summary(text, uuid, int) to authenticated;
grant execute on function public.classroom_student_stats(text, int) to authenticated;
grant execute on function public.classroom_overview(int) to authenticated;
grant execute on function public.classroom_years() to authenticated;
grant execute on function public.classroom_room_extras(text, int) to authenticated;
grant execute on function public.student_profile_360(uuid) to authenticated;
