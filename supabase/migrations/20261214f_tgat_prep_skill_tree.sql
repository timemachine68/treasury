-- =====================================================================
-- ฝึกข้อสอบ TGAT/TPAT: ต้นไม้ทักษะ (ฝึกรายหัวข้อ + ความชำนาญรายหัวข้อ)
-- apply ผ่าน Supabase MCP แล้วเมื่อ 14 ธ.ค. 2569
-- ระดับ: 0 ยังไม่เริ่ม · 1 เริ่มฝึก · 2 ผ่าน (ตอบ ≥5 ข้อ ถูก ≥60%) · 3 ชำนาญ (ตอบ ≥10 ข้อ ถูก ≥80%)
-- =====================================================================

create table if not exists public.tgat_prep_mastery(
  student_id uuid not null references auth.users(id) on delete cascade,
  group_id uuid not null references public.tgat_prep_groups(id) on delete cascade,
  answered int not null default 0,      -- ข้อที่ตอบ (ไม่นับข้อที่ข้าม)
  correct int not null default 0,
  sessions int not null default 0,
  last_pct numeric,                     -- % ถูกของรอบล่าสุด
  last_at timestamptz,
  primary key (student_id, group_id)
);
create index if not exists tgat_prep_mastery_group_idx on public.tgat_prep_mastery(group_id);
alter table public.tgat_prep_mastery enable row level security;
drop policy if exists "own or staff reads mastery" on public.tgat_prep_mastery;
create policy "own or staff reads mastery" on public.tgat_prep_mastery for select to authenticated
  using (student_id = (select auth.uid()) or (select iv_is_staff()));
-- ไม่มี policy insert/update: เขียนผ่าน tgat_prep_submit() เท่านั้น

alter table public.tgat_prep_sessions add column if not exists mode text not null default 'full';
alter table public.tgat_prep_sessions add column if not exists group_id uuid references public.tgat_prep_groups(id) on delete set null;
alter table public.tgat_prep_attempts add column if not exists mode text not null default 'full';
alter table public.tgat_prep_attempts add column if not exists group_id uuid references public.tgat_prep_groups(id) on delete set null;

-- ---------- เริ่มทำ: ทั้งวิชา (p_codes) หรือ ฝึกหัวข้อเดียว (p_group) ----------
drop function if exists public.tgat_prep_start(text[]);
create or replace function public.tgat_prep_start(p_codes text[] default null, p_group uuid default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_role text; v_room text; v_level int;
  s record; sec record; g record; u record; q record;
  v_list jsonb := '[]'; v_out jsonb := '[]'; v_ppq jsonb := '{}';
  v_minutes int := 0; v_start int; v_cnt int; v_n int; v_perm int[]; v_choices jsonb;
  v_codes text[]; v_sid uuid; v_limit int; v_has_sets boolean; v_topic boolean := p_group is not null;
begin
  if v_uid is null then raise exception 'กรุณาเข้าสู่ระบบก่อน'; end if;
  select role, class_room into v_role, v_room from profiles where id = v_uid;
  if v_role is null then raise exception 'ไม่พบข้อมูลผู้ใช้'; end if;

  if v_topic then
    select array[t.code] into v_codes from tgat_prep_groups gg join tgat_prep_subjects t on t.id = gg.subject_id
      where gg.id = p_group and gg.section_id is not null;
    if v_codes is null then raise exception 'ไม่พบหัวข้อนี้'; end if;
  else
    select array_agg(distinct c) into v_codes from unnest(p_codes) c where c is not null;
    if v_codes is null then raise exception 'กรุณาเลือกอย่างน้อย 1 วิชา'; end if;
    if array_length(v_codes,1) > 6 then raise exception 'เลือกได้ไม่เกิน 6 วิชาต่อครั้ง'; end if;
  end if;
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
  if (select count(*) from tgat_prep_sessions where student_id = v_uid and started_at > now() - interval '1 minute') >= 5 then
    raise exception 'เริ่มทำบ่อยเกินไป รอสักครู่แล้วลองใหม่นะคะ';
  end if;

  for s in select * from tgat_prep_subjects where code = any(v_codes) and is_active order by sort_order, code loop
    if not v_topic then v_minutes := v_minutes + s.minutes; end if;
    for sec in select * from tgat_prep_sections where subject_id = s.id order by sort_order loop
      v_start := jsonb_array_length(v_list);
      for g in select * from tgat_prep_groups where section_id = sec.id and (not v_topic or id = p_group) order by sort_order loop
        if v_topic then
          v_has_sets := exists (select 1 from tgat_prep_sets where group_id = g.id);
          v_limit := case when v_has_sets then 2 else 10 end;   -- ฝึกหัวข้อ: 10 ข้อ หรือ 2 ชุดบทอ่าน
        else
          v_limit := coalesce(g.quota, 1000000);
        end if;
        for u in
          select * from (
            select 'q'::text kind, qq.id uid from tgat_prep_questions qq
              where qq.group_id = g.id and qq.set_id is null and qq.is_active
            union all
            select 's', st.id from tgat_prep_sets st
              where st.group_id = g.id and exists (select 1 from tgat_prep_questions qq where qq.set_id = st.id and qq.is_active)
          ) x order by random() limit v_limit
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
            v_list := v_list || jsonb_build_object('qid', q.id, 'code', s.code, 'sec_id', sec.id, 'grp_id', g.id,
                        'sec', sec.name, 'grp', g.name, 'set_id', q.set_id, 'perm', to_jsonb(v_perm));
            v_out := v_out || jsonb_build_object('code', s.code, 'sec', sec.name, 'grp', g.name,
                        'passage', q.passage, 'svg', q.svg, 'q', q.question, 'choices', v_choices,
                        'format', q.format, 'paired', q.paired, 'pair_idx', q.pair_idx);
          end loop;
        end loop;
      end loop;
      v_cnt := jsonb_array_length(v_list) - v_start;
      -- ฝึกหัวข้อ: เต็ม 100 แบ่งเท่ากันทุกข้อ · ทั้งวิชา: ตามคะแนนของส่วน
      if v_cnt > 0 then v_ppq := v_ppq || jsonb_build_object(sec.id::text, (case when v_topic then 100 else sec.score end) / v_cnt); end if;
    end loop;
  end loop;

  if jsonb_array_length(v_list) = 0 then raise exception 'ยังไม่มีข้อสอบในหัวข้อที่เลือก'; end if;
  if v_topic then v_minutes := greatest(5, ceil(jsonb_array_length(v_list) * 1.5)::int); end if;

  insert into tgat_prep_sessions(student_id, subjects, items, minutes, mode, group_id)
  values (v_uid, v_codes, jsonb_build_object('list', v_list, 'ppq', v_ppq), v_minutes,
          case when v_topic then 'topic' else 'full' end, p_group)
  returning id into v_sid;

  return jsonb_build_object('session_id', v_sid, 'minutes', v_minutes, 'mode', case when v_topic then 'topic' else 'full' end,
                            'questions', v_out);
end $$;
revoke all on function public.tgat_prep_start(text[], uuid) from public, anon;
grant execute on function public.tgat_prep_start(text[], uuid) to authenticated;

-- ---------- ส่งคำตอบ: เก็บ mode/group และอัปเดตความชำนาญรายหัวข้อ ----------
do $m$
declare d text;
begin
  d := pg_get_functiondef('public.tgat_prep_submit(uuid,jsonb)'::regprocedure);
  if position('tgat_prep_mastery' in d) > 0 then return; end if;  -- ทำไปแล้ว
  d := replace(d, $a$'status', v_status, 'earned', v_earned, 'ppq'$a$,
                  $a$'grp_id', it->>'grp_id', 'status', v_status, 'earned', v_earned, 'ppq'$a$);
  d := replace(d, $a$session_id, class_room, time_used_sec, time_up, detail)$a$,
                  $a$session_id, class_room, time_used_sec, time_up, detail, mode, group_id)$a$);
  d := replace(d, $a$jsonb_build_object('sections', v_res->'sections', 'groups', v_res->'groups'));$a$,
                  $a$jsonb_build_object('sections', v_res->'sections', 'groups', v_res->'groups'), ss.mode, ss.group_id);

  insert into tgat_prep_mastery as m (student_id, group_id, answered, correct, sessions, last_pct, last_at)
  select v_uid, (x->>'grp_id')::uuid,
         count(*) filter (where x->>'status' <> 'skipped'),
         count(*) filter (where x->>'status' = 'correct'), 1,
         round(100.0 * count(*) filter (where x->>'status' = 'correct') / nullif(count(*) filter (where x->>'status' <> 'skipped'),0), 1),
         now()
  from jsonb_array_elements(v_rows) x
  where x->>'grp_id' is not null and exists (select 1 from tgat_prep_groups gg where gg.id = (x->>'grp_id')::uuid)
  group by x->>'grp_id'
  having count(*) filter (where x->>'status' <> 'skipped') > 0
  on conflict (student_id, group_id) do update set
    answered = m.answered + excluded.answered, correct = m.correct + excluded.correct,
    sessions = m.sessions + 1, last_pct = excluded.last_pct, last_at = excluded.last_at;$a$);
  execute d;
end $m$;

-- ---------- ต้นไม้ทักษะของฉัน ----------
create or replace function public.tgat_prep_tree()
returns jsonb language sql stable security definer set search_path = public as $$
  with me as (
    select id, role, nullif(substring(coalesce(class_room,'') from 'ม\.?\s*([1-6])'),'')::int lv
    from profiles where id = auth.uid()
  ),
  gstat as (
    select g.id, g.section_id,
      (select count(*) from tgat_prep_questions q where q.group_id = g.id and q.is_active) nq,
      exists (select 1 from tgat_prep_sets st where st.group_id = g.id) has_sets,
      m.answered, m.correct, m.sessions, m.last_pct, m.last_at
    from tgat_prep_groups g cross join me
    left join tgat_prep_mastery m on m.group_id = g.id and m.student_id = me.id
  )
  select coalesce(jsonb_agg(jsonb_build_object(
      'code', s.code, 'name', s.name, 'color', s.color,
      'sections', (
        select coalesce(jsonb_agg(jsonb_build_object('name', sec.name, 'topics', (
            select coalesce(jsonb_agg(jsonb_build_object(
                'id', g.id, 'name', g.name, 'questions', gs.nq, 'has_sets', gs.has_sets,
                'answered', coalesce(gs.answered,0), 'correct', coalesce(gs.correct,0),
                'sessions', coalesce(gs.sessions,0), 'last_pct', gs.last_pct, 'last_at', gs.last_at,
                'level', case
                  when coalesce(gs.answered,0) = 0 then 0
                  when gs.answered >= 10 and gs.correct >= 0.8 * gs.answered then 3
                  when gs.answered >= 5 and gs.correct >= 0.6 * gs.answered then 2
                  else 1 end
              ) order by g.sort_order), '[]')
            from tgat_prep_groups g join gstat gs on gs.id = g.id
            where g.section_id = sec.id and gs.nq > 0)
          ) order by sec.sort_order), '[]')
        from tgat_prep_sections sec where sec.subject_id = s.id)
    ) order by s.sort_order, s.code), '[]')
  from tgat_prep_subjects s, me
  where s.is_active and (me.role <> 'student' or coalesce(me.lv,0) = any(s.levels));
$$;
revoke all on function public.tgat_prep_tree() from public, anon;
grant execute on function public.tgat_prep_tree() to authenticated;
