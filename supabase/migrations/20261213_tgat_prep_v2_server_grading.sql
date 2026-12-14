-- =====================================================================
-- ฝึกข้อสอบ TGAT/TPAT v2 — ย้ายคลังข้อสอบขึ้นฐานข้อมูล + ตรวจคะแนนฝั่งเซิร์ฟเวอร์
-- (apply ผ่าน Supabase MCP แล้วเมื่อ 13 ธ.ค. 2569 · ไฟล์นี้บันทึกไว้ให้ตรงกับฐานข้อมูลจริง)
--
-- ปัญหาเดิม: เฉลยฝังใน tgat-prep-app.html, นโยบาย "read active questions" เปิดให้
--   ทุกคน (รวมคนไม่ล็อกอิน) อ่านโจทย์+เฉลย, นักเรียน insert คะแนนเองได้
-- แก้: นักเรียนรับโจทย์ผ่าน tgat_prep_start() (ไม่มีเฉลย) และส่งคำตอบผ่าน
--   tgat_prep_submit() ซึ่งตรวจ+บันทึกผลเอง · อ่านตาราง questions/sets ตรงได้เฉพาะ admin
-- =====================================================================

-- ---------- วิชา: ระดับชั้นที่เปิดให้ทำ ----------
alter table public.tgat_prep_subjects add column if not exists levels int[] not null default '{4,5,6}';
create unique index if not exists tgat_prep_subjects_code_uq on public.tgat_prep_subjects(code);

-- ---------- ส่วน (section) ในวิชา ----------
create table if not exists public.tgat_prep_sections(
  id uuid primary key default gen_random_uuid(),
  subject_id uuid not null references public.tgat_prep_subjects(id) on delete cascade,
  name text not null,
  score numeric not null default 100,
  sort_order int not null default 0
);
alter table public.tgat_prep_groups add column if not exists section_id uuid references public.tgat_prep_sections(id) on delete cascade;
-- quota = จำนวน "หน่วย" ที่สุ่ม (ข้อเดี่ยว หรือ ชุดบทอ่าน) · null = ใช้ทั้งหมด
alter table public.tgat_prep_groups alter column quota drop default;
alter table public.tgat_prep_groups alter column quota drop not null;
alter table public.tgat_prep_groups drop constraint if exists tgat_prep_groups_quota_chk;
alter table public.tgat_prep_groups add constraint tgat_prep_groups_quota_chk check (quota is null or quota > 0);

-- ---------- ชุดบทอ่าน/บทสนทนา ----------
create table if not exists public.tgat_prep_sets(
  id uuid primary key default gen_random_uuid(),
  group_id uuid not null references public.tgat_prep_groups(id) on delete cascade,
  passage text,
  sort_order int not null default 0
);

-- ---------- คำถาม: รูปแบบเพิ่มเติม ----------
alter table public.tgat_prep_questions
  add column if not exists set_id uuid references public.tgat_prep_sets(id) on delete cascade,
  add column if not exists svg text,
  add column if not exists points int[],
  add column if not exists paired boolean not null default false,
  add column if not exists pair_idx int;
alter table public.tgat_prep_questions drop constraint if exists tgat_prep_questions_format_check;
alter table public.tgat_prep_questions drop constraint if exists tgat_prep_questions_format_chk;
alter table public.tgat_prep_questions add constraint tgat_prep_questions_format_chk
  check (format in ('single','multi_select','points'));
alter table public.tgat_prep_questions drop constraint if exists tgat_prep_questions_answer_valid;
alter table public.tgat_prep_questions add constraint tgat_prep_questions_answer_valid check (
  (format = 'single' and answer_index is not null and ms_answers is null and answer_index < array_length(choices,1))
  or (format = 'multi_select' and ms_answers is not null and answer_index is null and array_length(ms_answers,1) = array_length(choices,1))
  or (format = 'points' and points is not null and array_length(points,1) = array_length(choices,1) and ms_answers is null));
create index if not exists tgat_prep_questions_group_idx on public.tgat_prep_questions(group_id);
create index if not exists tgat_prep_questions_set_idx on public.tgat_prep_questions(set_id);
create index if not exists tgat_prep_groups_section_idx on public.tgat_prep_groups(section_id);
create index if not exists tgat_prep_sets_group_idx on public.tgat_prep_sets(group_id);
create index if not exists tgat_prep_sections_subject_idx on public.tgat_prep_sections(subject_id);

-- ---------- รอบการทำข้อสอบ (ลำดับข้อ/ตัวเลือกที่สุ่มให้) ----------
create table if not exists public.tgat_prep_sessions(
  id uuid primary key default gen_random_uuid(),
  student_id uuid not null references auth.users(id) on delete cascade,
  subjects text[] not null,
  items jsonb not null,
  minutes int not null,
  started_at timestamptz not null default now(),
  submitted_at timestamptz
);
create index if not exists tgat_prep_sessions_student_idx on public.tgat_prep_sessions(student_id, started_at desc);

-- ---------- ผลสอบ: รายละเอียดเพิ่ม (percentage เป็น generated column อยู่แล้ว) ----------
alter table public.tgat_prep_attempts
  add column if not exists session_id uuid unique references public.tgat_prep_sessions(id) on delete set null,
  add column if not exists class_room text,
  add column if not exists time_used_sec int,
  add column if not exists time_up boolean not null default false,
  add column if not exists detail jsonb;
create index if not exists tgat_prep_attempts_student_idx on public.tgat_prep_attempts(student_id, completed_at desc);
create index if not exists tgat_prep_attempts_room_idx on public.tgat_prep_attempts(class_room);

-- ---------- RLS ----------
alter table public.tgat_prep_sections enable row level security;
alter table public.tgat_prep_sets enable row level security;
alter table public.tgat_prep_sessions enable row level security;

drop policy if exists "read active subjects" on public.tgat_prep_subjects;
create policy "read active subjects" on public.tgat_prep_subjects for select to authenticated
  using (is_active = true and (select get_my_role()) is not null);

-- คำถาม/เฉลย: เลิกเปิดให้อ่านตรง (นโยบาย admin เดิมยังอยู่)
drop policy if exists "read active questions" on public.tgat_prep_questions;

drop policy if exists "authenticated reads sections" on public.tgat_prep_sections;
create policy "authenticated reads sections" on public.tgat_prep_sections for select to authenticated using ((select get_my_role()) is not null);
drop policy if exists "admin manages sections" on public.tgat_prep_sections;
create policy "admin manages sections" on public.tgat_prep_sections for all to authenticated
  using ((select get_my_role()) = 'admin') with check ((select get_my_role()) = 'admin');

drop policy if exists "admin manages sets" on public.tgat_prep_sets;
create policy "admin manages sets" on public.tgat_prep_sets for all to authenticated
  using ((select get_my_role()) = 'admin') with check ((select get_my_role()) = 'admin');

drop policy if exists "staff reads sessions" on public.tgat_prep_sessions;
create policy "staff reads sessions" on public.tgat_prep_sessions for select to authenticated using ((select iv_is_staff()));

-- ผลสอบบันทึกผ่าน tgat_prep_submit() เท่านั้น (กันใส่คะแนนปลอม)
drop policy if exists "student inserts own attempts" on public.tgat_prep_attempts;

-- =====================================================================
-- ฟังก์ชัน (SECURITY DEFINER + เช็คสิทธิ์ในฟังก์ชันเอง)
-- =====================================================================

-- รายการวิชาที่ผู้ใช้คนนี้ทำได้ + จำนวนข้อโดยประมาณต่อส่วน (ไม่มีเฉลย)
CREATE OR REPLACE FUNCTION public.tgat_prep_catalog()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  with me as (
    select role, nullif(substring(coalesce(class_room,'') from 'ม\.?\s*([1-6])'),'')::int lv
    from profiles where id = auth.uid()
  ),
  units as (  -- หน่วย = ข้อเดี่ยว หรือ ชุดบทอ่าน พร้อมจำนวนข้อในหน่วย
    select g.id gid, 1 n from tgat_prep_groups g join tgat_prep_questions q on q.group_id = g.id and q.set_id is null and q.is_active
    union all
    select g.id, count(q.*) from tgat_prep_groups g join tgat_prep_sets s on s.group_id = g.id
      join tgat_prep_questions q on q.set_id = s.id and q.is_active group by g.id, s.id
  ),
  gcount as (
    select g.id, g.section_id,
      case when g.quota is null or g.quota >= count(u.*) then coalesce(sum(u.n),0)
           else round(g.quota * avg(u.n)) end::int n
    from tgat_prep_groups g left join units u on u.gid = g.id group by g.id
  )
  select coalesce(jsonb_agg(jsonb_build_object(
      'code', s.code, 'name', s.name, 'minutes', s.minutes, 'color', s.color,
      'sections', (select coalesce(jsonb_agg(jsonb_build_object('name', sec.name, 'score', sec.score,
                     'count', (select coalesce(sum(n),0) from gcount where section_id = sec.id)) order by sec.sort_order), '[]')
                   from tgat_prep_sections sec where sec.subject_id = s.id)
    ) order by s.sort_order, s.code), '[]')
  from tgat_prep_subjects s, me
  where s.is_active and (me.role <> 'student' or coalesce(me.lv,0) = any(s.levels));
$function$;

-- เริ่มทำ: สุ่มข้อ/ตัวเลือก เก็บลำดับไว้ใน session แล้วคืนโจทย์ (ไม่มีเฉลย/คำอธิบาย)
CREATE OR REPLACE FUNCTION public.tgat_prep_start(p_codes text[])
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_uid uuid := auth.uid();
  v_role text; v_room text; v_level int;
  s record; sec record; g record; u record; q record;
  v_list jsonb := '[]'; v_out jsonb := '[]'; v_ppq jsonb := '{}';
  v_minutes int := 0; v_start int; v_cnt int; v_n int; v_perm int[]; v_choices jsonb;
  v_codes text[]; v_sid uuid;
begin
  if v_uid is null then raise exception 'กรุณาเข้าสู่ระบบก่อน'; end if;
  select role, class_room into v_role, v_room from profiles where id = v_uid;
  if v_role is null then raise exception 'ไม่พบข้อมูลผู้ใช้'; end if;

  select array_agg(distinct c) into v_codes from unnest(p_codes) c where c is not null;
  if v_codes is null then raise exception 'กรุณาเลือกอย่างน้อย 1 วิชา'; end if;
  if array_length(v_codes,1) > 6 then raise exception 'เลือกได้ไม่เกิน 6 วิชาต่อครั้ง'; end if;
  if exists (select 1 from unnest(v_codes) c where not exists
       (select 1 from tgat_prep_subjects t where t.code = c and t.is_active)) then
    raise exception 'มีวิชาที่ยังไม่เปิดให้ทำ';
  end if;

  if v_role = 'student' then
    v_level := nullif(substring(coalesce(v_room,'') from 'ม\.?\s*([1-6])'),'')::int;
    if exists (select 1 from tgat_prep_subjects t where t.code = any(v_codes)
               and not (coalesce(v_level,0) = any(t.levels))) then
      raise exception 'วิชานี้เปิดให้เฉพาะนักเรียน ม.4–6';
    end if;
  end if;

  -- กันกดเริ่มรัว ๆ
  if (select count(*) from tgat_prep_sessions where student_id = v_uid and started_at > now() - interval '1 minute') >= 5 then
    raise exception 'เริ่มทำบ่อยเกินไป รอสักครู่แล้วลองใหม่นะคะ';
  end if;

  for s in select * from tgat_prep_subjects where code = any(v_codes) and is_active order by sort_order, code loop
    v_minutes := v_minutes + s.minutes;
    for sec in select * from tgat_prep_sections where subject_id = s.id order by sort_order loop
      v_start := jsonb_array_length(v_list);
      for g in select * from tgat_prep_groups where section_id = sec.id order by sort_order loop
        for u in
          select * from (
            select 'q'::text kind, qq.id uid from tgat_prep_questions qq
              where qq.group_id = g.id and qq.set_id is null and qq.is_active
            union all
            select 's', st.id from tgat_prep_sets st
              where st.group_id = g.id and exists (select 1 from tgat_prep_questions qq where qq.set_id = st.id and qq.is_active)
          ) x order by random() limit coalesce(g.quota, 1000000)
        loop
          for q in
            select qq.*, st.passage from tgat_prep_questions qq left join tgat_prep_sets st on st.id = qq.set_id
            where qq.is_active and ((u.kind = 'q' and qq.id = u.uid) or (u.kind = 's' and qq.set_id = u.uid))
            order by qq.sort_order
          loop
            v_n := coalesce(array_length(q.choices,1),0);
            if q.format = 'multi_select' or q.paired then
              v_perm := array(select generate_series(0, v_n-1));
            else
              v_perm := array(select i from generate_series(0, v_n-1) i order by random());
            end if;
            select coalesce(jsonb_agg(q.choices[p+1] order by o), '[]') into v_choices
              from unnest(v_perm) with ordinality t(p,o);
            v_list := v_list || jsonb_build_object('qid', q.id, 'code', s.code, 'sec_id', sec.id,
                        'sec', sec.name, 'grp', g.name, 'set_id', q.set_id, 'perm', to_jsonb(v_perm));
            v_out := v_out || jsonb_build_object('code', s.code, 'sec', sec.name, 'grp', g.name,
                        'passage', q.passage, 'svg', q.svg, 'q', q.question, 'choices', v_choices,
                        'format', q.format, 'paired', q.paired, 'pair_idx', q.pair_idx);
          end loop;
        end loop;
      end loop;
      v_cnt := jsonb_array_length(v_list) - v_start;
      if v_cnt > 0 then v_ppq := v_ppq || jsonb_build_object(sec.id::text, sec.score / v_cnt); end if;
    end loop;
  end loop;

  if jsonb_array_length(v_list) = 0 then raise exception 'วิชาที่เลือกยังไม่มีข้อสอบ'; end if;

  insert into tgat_prep_sessions(student_id, subjects, items, minutes)
  values (v_uid, v_codes, jsonb_build_object('list', v_list, 'ppq', v_ppq), v_minutes)
  returning id into v_sid;

  return jsonb_build_object('session_id', v_sid, 'minutes', v_minutes, 'questions', v_out);
end $function$;

-- ส่งคำตอบ: ตรวจ บันทึกผลลง tgat_prep_attempts แล้วคืนคะแนน+เฉลย (ส่งได้ครั้งเดียวต่อ session)
CREATE OR REPLACE FUNCTION public.tgat_prep_submit(p_session uuid, p_answers jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_uid uuid := auth.uid();
  ss tgat_prep_sessions%rowtype;
  v_list jsonb; v_ppq jsonb; it jsonb; q record;
  i int; v_n int; v_total int; ua jsonb; ua_orig int; v_perm int[];
  my_ok boolean[] := '{}'; v_key text[] := '{}';
  v_rows jsonb := '[]'; v_review jsonb := '[]';
  v_status text; v_earned numeric; v_best boolean; v_partner int; v_ms boolean[]; v_pick boolean[];
  v_maxp int; v_hit numeric; v_ans_disp int; v_pts jsonb; v_your jsonb;
  v_used int; v_timeup boolean; v_room text; v_res jsonb;
begin
  if v_uid is null then raise exception 'กรุณาเข้าสู่ระบบก่อน'; end if;
  select * into ss from tgat_prep_sessions where id = p_session and student_id = v_uid for update;
  if not found then raise exception 'ไม่พบชุดข้อสอบนี้'; end if;
  if ss.submitted_at is not null then raise exception 'ชุดนี้ส่งคำตอบไปแล้ว'; end if;
  if jsonb_typeof(p_answers) is distinct from 'array' then p_answers := '[]'; end if;

  v_list := ss.items->'list'; v_ppq := ss.items->'ppq'; v_total := jsonb_array_length(v_list);
  v_used := extract(epoch from now() - ss.started_at)::int;
  v_timeup := v_used > ss.minutes * 60 + 60;

  -- รอบแรก: ถูก/ผิดรายข้อ (ใช้ตัดสินข้อคู่)
  for i in 0 .. v_total-1 loop
    it := v_list->i;
    select * into q from tgat_prep_questions where id = (it->>'qid')::uuid;
    v_perm := array(select jsonb_array_elements_text(it->'perm')::int);
    ua := p_answers->i; ua_orig := null;
    if jsonb_typeof(ua) = 'number' and (ua::int) between 0 and coalesce(array_length(v_perm,1),0)-1 then
      ua_orig := v_perm[(ua::int)+1];
    end if;
    my_ok := my_ok || (ua_orig is not null and ua_orig = q.answer_index);
    v_key := v_key || (coalesce(it->>'set_id','') || ':' || coalesce(q.pair_idx::text,''));
  end loop;

  for i in 0 .. v_total-1 loop
    it := v_list->i;
    select * into q from tgat_prep_questions where id = (it->>'qid')::uuid;
    v_perm := array(select jsonb_array_elements_text(it->'perm')::int);
    v_n := coalesce(array_length(v_perm,1),0);
    ua := p_answers->i; ua_orig := null; v_earned := 0; v_best := false; v_your := 'null';
    if jsonb_typeof(ua) = 'number' and (ua::int) between 0 and v_n-1 then
      ua_orig := v_perm[(ua::int)+1]; v_your := to_jsonb(ua::int);
    end if;
    v_ans_disp := case when q.answer_index is null then null else array_position(v_perm, q.answer_index) - 1 end;
    v_pts := null;

    if q.format = 'multi_select' then
      v_ms := coalesce(q.ms_answers, '{}');
      v_pick := array(select coalesce((case when jsonb_typeof(ua) = 'array' then (ua->>(k-1))::boolean end), false)
                      from generate_series(1, coalesce(array_length(v_ms,1),0)) k);
      v_hit := (select count(*) from generate_series(1, coalesce(array_length(v_ms,1),0)) k where v_pick[k] = v_ms[k]);
      v_best := coalesce(array_length(v_ms,1),0) > 0 and v_hit = array_length(v_ms,1);
      if true = any(v_pick) then
        v_your := to_jsonb(v_pick);
        v_earned := case when v_best then 1 else v_hit / array_length(v_ms,1) end;
        v_status := case when v_best then 'correct' else 'wrong' end;
      else v_status := 'skipped'; v_earned := 0; end if;
    elsif q.format = 'points' then
      v_maxp := (select max(x) from unnest(q.points) x);
      select jsonb_agg(q.points[p+1] order by o) into v_pts from unnest(v_perm) with ordinality t(p,o);
      if ua_orig is null then v_status := 'skipped';
      else
        v_earned := q.points[ua_orig+1]::numeric / nullif(v_maxp,0);
        v_best := q.points[ua_orig+1] = v_maxp;
        v_status := case when v_best then 'correct' else 'wrong' end;
      end if;
    elsif q.paired and q.pair_idx in (2,3) then
      v_partner := array_position(v_key, coalesce(it->>'set_id','') || ':' || (case when q.pair_idx = 2 then 3 else 2 end)::text);
      v_best := my_ok[i+1] and v_partner is not null and my_ok[v_partner];
      v_earned := case when v_best then 1 else 0 end;
      v_status := case when ua_orig is null then 'skipped' when v_best then 'correct' else 'wrong' end;
    else
      v_best := my_ok[i+1];
      v_earned := case when v_best then 1 else 0 end;
      v_status := case when ua_orig is null then 'skipped' when v_best then 'correct' else 'wrong' end;
    end if;

    v_earned := v_earned * (v_ppq->>(it->>'sec_id'))::numeric;
    v_rows := v_rows || jsonb_build_object('sec', it->>'sec', 'grp', it->>'grp', 'code', it->>'code',
                 'status', v_status, 'earned', v_earned, 'ppq', (v_ppq->>(it->>'sec_id'))::numeric);
    v_review := v_review || jsonb_build_object('status', v_status, 'earned', round(v_earned,2),
                 'your', v_your, 'answer', v_ans_disp, 'points', v_pts,
                 'ms_answers', case when q.format = 'multi_select' then to_jsonb(q.ms_answers) end,
                 'self_ok', my_ok[i+1], 'explain', q.explain);
  end loop;

  select class_room into v_room from profiles where id = v_uid;

  with r as (select x from jsonb_array_elements(v_rows) x),
  tot as (
    select count(*) filter (where x->>'status'='correct') c, count(*) filter (where x->>'status'='wrong') w,
           count(*) filter (where x->>'status'='skipped') sk, count(*) n,
           sum((x->>'earned')::numeric) e, sum((x->>'ppq')::numeric) m from r),
  secs as (
    select jsonb_agg(jsonb_build_object('name', sec, 'code', code, 'correct', c, 'total', n,
             'earned', round(e,2), 'score', round(m,2)) order by ord) j from (
      select x->>'sec' sec, x->>'code' code, min(o) ord, count(*) filter (where x->>'status'='correct') c, count(*) n,
             sum((x->>'earned')::numeric) e, sum((x->>'ppq')::numeric) m
      from jsonb_array_elements(v_rows) with ordinality t(x,o) group by 1,2) z),
  grps as (
    select jsonb_agg(jsonb_build_object('name', grp, 'sec', sec, 'code', code, 'correct', c, 'total', n) order by ord) j from (
      select x->>'grp' grp, x->>'sec' sec, x->>'code' code, min(o) ord, count(*) filter (where x->>'status'='correct') c, count(*) n
      from jsonb_array_elements(v_rows) with ordinality t(x,o) group by 1,2,3) z)
  select jsonb_build_object('score', round(tot.e,2), 'max', round(tot.m,2), 'correct', tot.c, 'wrong', tot.w,
           'skip', tot.sk, 'total', tot.n, 'time_up', v_timeup, 'time_used_sec', v_used,
           'sections', secs.j, 'groups', grps.j)
    into v_res from tot, secs, grps;

  insert into tgat_prep_attempts(student_id, subjects, raw_score, max_score, question_count,
      correct_count, wrong_count, skip_count, session_id, class_room, time_used_sec, time_up, detail)
  values (v_uid, ss.subjects, (v_res->>'score')::numeric, (v_res->>'max')::numeric,
      v_total, (v_res->>'correct')::int, (v_res->>'wrong')::int, (v_res->>'skip')::int,
      ss.id, v_room, v_used, v_timeup, jsonb_build_object('sections', v_res->'sections', 'groups', v_res->'groups'));

  update tgat_prep_sessions set submitted_at = now() where id = ss.id;

  return v_res || jsonb_build_object('review', v_review);
end $function$;

-- นำเข้าวิชาทั้งก้อน (JSON) — admin เท่านั้น · ใช้กับไฟล์นำเข้าที่เปิดจากเครื่องครู (ไม่ขึ้น repo)
CREATE OR REPLACE FUNCTION public.tgat_prep_import(p jsonb, p_replace boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_sub uuid; v_sec uuid; v_grp uuid; v_set uuid; s jsonb; g jsonb; st jsonb; q jsonb;
        si bigint; gi bigint; ti bigint; qi bigint; v_n int := 0;
begin
  if (select get_my_role()) is distinct from 'admin' then raise exception 'เฉพาะผู้ดูแลระบบเท่านั้น'; end if;
  if coalesce(p->>'code','') = '' then raise exception 'ข้อมูลวิชาไม่ถูกต้อง'; end if;
  select id into v_sub from tgat_prep_subjects where code = p->>'code';
  if v_sub is not null then
    if not p_replace then raise exception 'มีวิชา % อยู่ในระบบแล้ว', p->>'code'; end if;
    delete from tgat_prep_subjects where id = v_sub;
  end if;
  insert into tgat_prep_subjects(code,name,minutes,color,sort_order,levels,created_by)
  values(p->>'code', p->>'name', (p->>'minutes')::int, p->>'color', (p->>'sort')::int, '{4,5,6}', auth.uid())
  returning id into v_sub;
  for s, si in select x, o from jsonb_array_elements(p->'sections') with ordinality t(x,o) loop
    insert into tgat_prep_sections(subject_id,name,score,sort_order) values(v_sub, s->>'name', (s->>'score')::numeric, si) returning id into v_sec;
    for g, gi in select x, o from jsonb_array_elements(s->'groups') with ordinality t(x,o) loop
      insert into tgat_prep_groups(subject_id,section_id,name,quota,sort_order)
      values(v_sub, v_sec, g->>'name', (g->>'quota')::int, gi) returning id into v_grp;
      for q, qi in select x, o from jsonb_array_elements(coalesce(g->'questions','[]')) with ordinality t(x,o) loop
        insert into tgat_prep_questions(group_id,set_id,format,question,choices,answer_index,ms_answers,points,explain,svg,paired,pair_idx,sort_order,created_by)
        values(v_grp, null, q->>'format', q->>'q', array(select jsonb_array_elements_text(q->'choices')),
          (q->>'answer')::int,
          case when jsonb_typeof(q->'ms')='array' then array(select jsonb_array_elements_text(q->'ms')::boolean) end,
          case when jsonb_typeof(q->'points')='array' then array(select jsonb_array_elements_text(q->'points')::int) end,
          q->>'explain', q->>'svg', coalesce((q->>'paired')::boolean,false), null, qi, auth.uid());
        v_n := v_n + 1;
      end loop;
      for st, ti in select x, o from jsonb_array_elements(coalesce(g->'sets','[]')) with ordinality t(x,o) loop
        insert into tgat_prep_sets(group_id,passage,sort_order) values(v_grp, st->>'passage', ti) returning id into v_set;
        for q, qi in select x, o from jsonb_array_elements(st->'items') with ordinality t(x,o) loop
          insert into tgat_prep_questions(group_id,set_id,format,question,choices,answer_index,ms_answers,points,explain,svg,paired,pair_idx,sort_order,created_by)
          values(v_grp, v_set, q->>'format', q->>'q', array(select jsonb_array_elements_text(q->'choices')),
            (q->>'answer')::int,
            case when jsonb_typeof(q->'ms')='array' then array(select jsonb_array_elements_text(q->'ms')::boolean) end,
            case when jsonb_typeof(q->'points')='array' then array(select jsonb_array_elements_text(q->'points')::int) end,
            q->>'explain', q->>'svg', coalesce((q->>'paired')::boolean,false), (qi-1)::int, qi, auth.uid());
          v_n := v_n + 1;
        end loop;
      end loop;
    end loop;
  end loop;
  return jsonb_build_object('code', p->>'code', 'questions', v_n);
end $function$;

revoke all on function public.tgat_prep_catalog() from public, anon;
revoke all on function public.tgat_prep_start(text[]) from public, anon;
revoke all on function public.tgat_prep_submit(uuid, jsonb) from public, anon;
revoke all on function public.tgat_prep_import(jsonb, boolean) from public, anon;
grant execute on function public.tgat_prep_catalog() to authenticated;
grant execute on function public.tgat_prep_start(text[]) to authenticated;
grant execute on function public.tgat_prep_submit(uuid, jsonb) to authenticated;
grant execute on function public.tgat_prep_import(jsonb, boolean) to authenticated;
