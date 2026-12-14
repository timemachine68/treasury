-- แหล่งคำนวณเดียว (single source) ของตัวเลขสรุปรายนักเรียน
-- ใช้ร่วมกัน: classroom.html (classroom_student_stats → classroom_overview) และ student-profile.html (student_profile_360.summary)
-- กติกากลาง:
--   งานของห้อง   = assignments ที่ class_rooms มีห้องนี้ หรือ class_rooms ว่าง (= ทุกห้อง)
--   ค้างส่ง      = ยังไม่ส่ง และ (ไม่มีกำหนดส่ง หรือเลยกำหนดแล้ว)
--   ทุน/โควตา    = ไม่นับใบที่ถอนแล้ว (withdrawn)
--   ผลงาน       = กิจกรรมที่ยืนยันแล้ว (verified)
--   ซ้อมสัมภาษณ์ = เซ็ตที่ไม่ใช่ฉบับร่าง · คะแนนเฉลี่ยจากครูเท่านั้น
--   แบบสำรวจ    = รายห้อง: รอบของปีการศึกษานี้ · รายคน (p_profile): รอบล่าสุดที่ตอบ
-- p_profile ระบุ = ดึงคนเดียว (รวมคนที่จบแล้ว) · ไม่ระบุ = นักเรียน active ทั้งห้อง/ทั้งโรงเรียน

create or replace function public.student_summary(p_room text default null, p_profile uuid default null)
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
    where p.role = 'student'
      and (case when p_profile is not null then p.id = p_profile
                else p.status = 'active' and p.class_room ~ '^ม\.[1-6]/\d{1,2}$'
                     and (p_room is null or p.class_room = p_room) end)
  ),
  asg as (
    select s.id,
           count(a.id)::int as total,
           count(sub.id)::int as done,
           count(a.id) filter (where sub.id is null and (a.due_at is null or a.due_at < now()))::int as overdue,
           (array_agg(a.title order by a.due_at) filter (where sub.id is null and (a.due_at is null or a.due_at < now())))[1:5] as titles
    from st s
    join assignments a on (s.class_room = any(a.class_rooms) or a.class_rooms is null or cardinality(a.class_rooms) = 0)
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
    where (p_profile is not null or rd.academic_year = v_year::text)
    order by r.student_id, rd.academic_year desc, r.submitted_at desc nulls last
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


-- classroom_student_stats เดิม: เรียกแหล่งกลาง (คงชื่อ/คอลัมน์เดิมให้หน้าเว็บ)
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
language sql stable security invoker set search_path = public
as $$ select * from public.student_summary(p_room, null) $$;

-- โปรไฟล์ 360°: เพิ่ม summary จากแหล่งกลาง + ใช้กติกา "ค้างส่ง" เดียวกัน (late รายงาน)
do $do$
declare d text := pg_get_functiondef('public.student_profile_360(uuid)'::regprocedure); n text;
begin
  n := replace(d, $a$filter (where s.id is null and a.due_at < now())$a$,
                  $a$filter (where s.id is null and (a.due_at is null or a.due_at < now()))$a$);
  n := replace(n, $a$'title', a.title, 'due_at', a.due_at, 'submitted', s.id is not null,$a$,
                  $a$'title', a.title, 'due_at', a.due_at, 'submitted', s.id is not null,
                    'late', (s.id is null and (a.due_at is null or a.due_at < now())),$a$);
  n := replace(n, $a$  return jsonb_build_object(
    'student', jsonb_build_object($a$,
                  $a$  return jsonb_build_object(
    'summary', (select to_jsonb(x) from public.student_summary(null, p_profile_id) x),
    'student', jsonb_build_object($a$);
  if position($a$'summary', (select to_jsonb(x)$a$ in n) = 0
     or position($a$'late', (s.id is null$a$ in n) = 0
     or position($a$filter (where s.id is null and (a.due_at is null$a$ in n) = 0 then
    raise exception 'student_profile_360: แก้ไม่ครบ ยกเลิกทั้งหมด';
  end if;
  execute n;
end $do$;

revoke all on function public.student_summary(text, uuid) from public, anon;
grant execute on function public.student_summary(text, uuid) to authenticated;
revoke all on function public.classroom_student_stats(text) from public, anon;
grant execute on function public.classroom_student_stats(text) to authenticated;
revoke all on function public.student_profile_360(uuid) from public, anon;
grant execute on function public.student_profile_360(uuid) to authenticated;
