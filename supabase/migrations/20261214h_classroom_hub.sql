-- หน้าห้องเรียนครบวงจร (classroom.html)
-- สรุปข้อมูลรายคน/รายห้องจากทุกโมดูล ให้ครูแนะแนว + admin เท่านั้น (iv_is_staff)
-- SECURITY INVOKER: ยังผ่าน RLS ของแต่ละตารางตามสิทธิ์คนเรียก และเช็ก iv_is_staff() ซ้ำในฟังก์ชัน
-- ไม่มีตารางใหม่ ไม่เพิ่มพื้นที่เก็บข้อมูล
-- "ค้างส่ง" = ยังไม่ส่ง และ (ไม่มีกำหนดส่ง หรือเลยกำหนดแล้ว) — งานที่ยังไม่ถึงกำหนดไม่นับว่าค้าง

create or replace function public.classroom_student_stats(p_room text default null)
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
declare v_year int := th_academic_year(now());
begin
  if not iv_is_staff() then
    raise exception 'เฉพาะครูแนะแนวและผู้ดูแลระบบ' using errcode = '42501';
  end if;
  if p_room is not null and p_room !~ '^ม\.[1-6]/\d{1,2}$' then
    raise exception 'รูปแบบห้องไม่ถูกต้อง' using errcode = '22023';
  end if;

  return query
  with st as (
    select p.id, p.class_room, p.student_id::text as student_id, p.display_name, p.nickname,
           p.avatar_path, p.school_photo_path
    from profiles p
    where p.role = 'student' and p.status = 'active' and p.class_room ~ '^ม\.[1-6]/\d{1,2}$'
      and (p_room is null or p.class_room = p_room)
  ),
  asg as (
    select s.id,
           count(a.id)::int as total,
           count(sub.id)::int as done,
           count(a.id) filter (where sub.id is null and (a.due_at is null or a.due_at < now()))::int as overdue,
           (array_agg(a.title order by a.due_at) filter (where sub.id is null and (a.due_at is null or a.due_at < now())))[1:5] as titles
    from st s
    join assignments a on s.class_room = any(a.class_rooms)
    left join submissions sub on sub.assignment_id = a.id and sub.student_id = s.id
    group by s.id
  ),
  ria as (
    select distinct on (sa.student_id) sa.student_id,
      (select string_agg(t.k, ' · ' order by t.v desc, t.k)
         from (select k, (sa.scores->>k)::numeric as v from jsonb_object_keys(sa.scores) k
               where (sa.scores->>k) ~ '^-?\d+(\.\d+)?$'
               order by 2 desc, 1 limit 3) t) as code
    from strength_assessments sa join st on st.id = sa.student_id
    order by sa.student_id, sa.done_at desc nulls last
  ),
  ivs as (
    select se.student_id, count(distinct se.id)::int as sets,
           round(avg(sc.score) filter (where sc.scorer_role = 'teacher'), 1) as avg_score
    from iv_sessions se join st on st.id = se.student_id
    left join iv_scores sc on sc.session_id = se.id
    where se.status <> 'draft'
    group by se.student_id
  ),
  ivd as (
    select distinct on (d.student_id) d.student_id, d.interview_date,
           nullif(concat_ws(' ', coalesce(u.short_name, d.target_university), d.target_faculty), '') as target
    from iv_interview_dates d join st on st.id = d.student_id
    left join iv_universities u on u.id = d.university_id
    where d.interview_date >= (now() at time zone 'Asia/Bangkok')::date
    order by d.student_id, d.interview_date
  ),
  sch as (
    select ap.profile_id, count(*)::int as applied,
           count(*) filter (where ap.status = 'approved')::int as approved,
           count(*) filter (where ap.status in ('submitted','under_review','shortlisted'))::int as pending,
           string_agg(sc.name, ', ' order by ap.submitted_at desc) as names
    from applications ap join st on st.id = ap.profile_id
    join scholarships sc on sc.id = ap.scholarship_id
    where ap.status <> 'withdrawn'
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
    where rd.academic_year = v_year::text
    order by r.student_id, r.submitted_at desc nulls last
  ),
  quo as (
    select q.profile_id, count(*)::int as applied,
           count(*) filter (where q.status in ('approved','promoted'))::int as ok
    from quota_applications q join st on st.id = q.profile_id
    where q.status <> 'withdrawn'
    group by q.profile_id
  ),
  cp as (
    select c.profile_id, count(*)::int as n
    from chang_phueak_applications c join st on st.id = c.profile_id
    group by c.profile_id
  ),
  aw as (
    select ap.profile_id, count(*)::int as n
    from award_participants ap join st on st.id = ap.profile_id
    join award_events e on e.id = ap.event_id
    where e.status = 'verified'
    group by ap.profile_id
  ),
  tg as (
    select t.student_id, count(*)::int as n
    from tgat_prep_attempts t join st on st.id = t.student_id
    group by t.student_id
  ),
  wp as (
    select w.student_id, count(*)::int as n
    from work_permit_requests w join st on st.id = w.student_id
    where w.status <> 'cancelled'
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

-- ภาพรวมทุกห้อง: 1 แถวต่อห้อง (ไม่เกิน ~80 แถว ไม่ติดเพดาน 1,000)
create or replace function public.classroom_overview()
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
  from classroom_student_stats(null) s
  group by s.class_room
  order by 2, 3;
$$;

-- สรุปของห้องเดียว: งานแต่ละชิ้น + เคสให้คำปรึกษา (นับอย่างเดียว ไม่มีชื่อ/เนื้อหา) + ทุนที่เปิดอยู่
create or replace function public.classroom_room_extras(p_room text)
returns jsonb
language plpgsql stable security invoker set search_path = public
as $$
declare r jsonb;
begin
  if not iv_is_staff() then
    raise exception 'เฉพาะครูแนะแนวและผู้ดูแลระบบ' using errcode = '42501';
  end if;
  if p_room is null or p_room !~ '^ม\.[1-6]/\d{1,2}$' then
    raise exception 'รูปแบบห้องไม่ถูกต้อง' using errcode = '22023';
  end if;
  select jsonb_build_object(
    'assignments', coalesce((
      select jsonb_agg(jsonb_build_object('id', a.id, 'title', a.title, 'due_at', a.due_at,
               'type', a.submission_type, 'done', (
                 select count(*) from submissions sub join profiles p on p.id = sub.student_id
                 where sub.assignment_id = a.id and p.class_room = p_room and p.status = 'active'))
             order by a.due_at desc nulls last)
      from (select * from assignments where p_room = any(class_rooms) order by due_at desc nulls last limit 30) a), '[]'),
    'cases_open', (
      select count(*) from counseling_logs c join profiles p on p.id = c.student_id
      where p.class_room = p_room and c.deleted_at is null and c.closed_at is null and c.status <> 'ปิดเคส'),
    'cases_closed', (
      select count(*) from counseling_logs c join profiles p on p.id = c.student_id
      where p.class_room = p_room and c.deleted_at is null and (c.closed_at is not null or c.status = 'ปิดเคส')),
    'open_scholarships', coalesce((
      select jsonb_agg(jsonb_build_object('name', s.name, 'closes_at', s.closes_at) order by s.closes_at nulls last)
      from (select name, closes_at from scholarships where status = 'open' order by closes_at nulls last limit 10) s), '[]')
  ) into r;
  return r;
end $$;

revoke all on function public.classroom_student_stats(text) from public, anon;
revoke all on function public.classroom_overview() from public, anon;
revoke all on function public.classroom_room_extras(text) from public, anon;
grant execute on function public.classroom_student_stats(text) to authenticated;
grant execute on function public.classroom_overview() to authenticated;
grant execute on function public.classroom_room_extras(text) to authenticated;
