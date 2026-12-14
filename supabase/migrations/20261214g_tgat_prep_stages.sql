-- =====================================================================
-- ฝึกข้อสอบ TGAT/TPAT: ด่านสอบ (ม็อกเทสต์เป็นด่าน ผ่านด่านหนึ่งเปิดด่านถัดไป)
-- apply ผ่าน Supabase MCP แล้วเมื่อ 14 ธ.ค. 2569
-- 5 ด่านใช้ร่วมทุกวิชา: ความยาว (frac เทียบข้อสอบเต็ม) และเกณฑ์ผ่านสูงขึ้นเรื่อย ๆ
-- ยังไม่ผ่าน → คืนแค่ถูก/ผิดรายข้อ ไม่เปิดเฉลย/คำอธิบาย · ส่งเกินเวลาไม่นับผ่าน
-- =====================================================================

create table if not exists public.tgat_prep_stages(
  stage_no int primary key check (stage_no between 1 and 20),
  name text not null,
  frac numeric not null check (frac > 0 and frac <= 1),
  pass_pct numeric not null check (pass_pct > 0 and pass_pct <= 100)
);
alter table public.tgat_prep_stages enable row level security;
drop policy if exists "authenticated reads stages" on public.tgat_prep_stages;
create policy "authenticated reads stages" on public.tgat_prep_stages for select to authenticated using ((select get_my_role()) is not null);
drop policy if exists "admin manages stages" on public.tgat_prep_stages;
create policy "admin manages stages" on public.tgat_prep_stages for all to authenticated
  using ((select get_my_role()) = 'admin') with check ((select get_my_role()) = 'admin');
insert into public.tgat_prep_stages(stage_no, name, frac, pass_pct) values
  (1, 'อุ่นเครื่อง', 0.25, 50), (2, 'ทดลองสนาม', 0.5, 55), (3, 'เต็มสนาม', 1, 60),
  (4, 'เข้มข้น', 1, 70), (5, 'จำลองสนามจริง', 1, 80)
on conflict (stage_no) do nothing;

alter table public.tgat_prep_sessions add column if not exists stage_no int;
alter table public.tgat_prep_attempts add column if not exists stage_no int;
alter table public.tgat_prep_attempts add column if not exists passed boolean;
create index if not exists tgat_prep_attempts_stage_idx on public.tgat_prep_attempts(student_id, stage_no) where mode = 'stage';

drop function if exists public.tgat_prep_start(text[], uuid);

-- ด่าน n เปิดเมื่อ n = 1 หรือผ่านด่าน n-1 ของวิชานั้นแล้ว (ใช้ภายในเท่านั้น)
create or replace function public.tgat_prep_stage_unlocked(p_uid uuid, p_code text, p_stage int)
returns boolean language sql stable security definer set search_path = public as $$
  select p_stage = 1 or exists (
    select 1 from tgat_prep_attempts a
    where a.student_id = p_uid and a.mode = 'stage' and a.stage_no = p_stage - 1
      and a.subjects[1] = p_code and a.passed);
$$;
revoke all on function public.tgat_prep_stage_unlocked(uuid, text, int) from public, anon, authenticated;

-- ---------- เริ่มทำ: ทั้งวิชา / หัวข้อ (p_group) / ด่าน (p_stage + 1 วิชา) ----------
create or replace function public.tgat_prep_start(p_codes text[] default null, p_group uuid default null, p_stage int default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_role text; v_room text; v_level int;
  s record; sec record; g record; u record; q record; st record;
  v_list jsonb := '[]'; v_out jsonb := '[]'; v_ppq jsonb := '{}';
  v_minutes int := 0; v_start int; v_cnt int; v_n int; v_perm int[]; v_choices jsonb;
  v_codes text[]; v_sid uuid; v_limit int; v_units int; v_has_sets boolean;
  v_topic boolean := p_group is not null; v_isstage boolean := p_stage is not null; v_mode text;
begin
  if v_uid is null then raise exception 'กรุณาเข้าสู่ระบบก่อน'; end if;
  select role, class_room into v_role, v_room from profiles where id = v_uid;
  if v_role is null then raise exception 'ไม่พบข้อมูลผู้ใช้'; end if;
  if v_topic and v_isstage then raise exception 'เลือกได้อย่างใดอย่างหนึ่ง: หัวข้อ หรือ ด่าน'; end if;
  v_mode := case when v_topic then 'topic' when v_isstage then 'stage' else 'full' end;

  if v_topic then
    select array[t.code] into v_codes from tgat_prep_groups gg join tgat_prep_subjects t on t.id = gg.subject_id
      where gg.id = p_group and gg.section_id is not null;
    if v_codes is null then raise exception 'ไม่พบหัวข้อนี้'; end if;
  else
    select array_agg(distinct c) into v_codes from unnest(p_codes) c where c is not null;
    if v_codes is null then raise exception 'กรุณาเลือกอย่างน้อย 1 วิชา'; end if;
    if array_length(v_codes,1) > 6 then raise exception 'เลือกได้ไม่เกิน 6 วิชาต่อครั้ง'; end if;
    if v_isstage and array_length(v_codes,1) <> 1 then raise exception 'ด่านสอบทำได้ทีละ 1 วิชา'; end if;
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
  if v_isstage then
    select * into st from tgat_prep_stages where stage_no = p_stage;
    if not found then raise exception 'ไม่พบด่านนี้'; end if;
    if not tgat_prep_stage_unlocked(v_uid, v_codes[1], p_stage) then
      raise exception 'ต้องผ่านด่าน % ก่อน จึงจะทำด่านนี้ได้', p_stage - 1;
    end if;
  end if;
  if (select count(*) from tgat_prep_sessions where student_id = v_uid and started_at > now() - interval '1 minute') >= 5 then
    raise exception 'เริ่มทำบ่อยเกินไป รอสักครู่แล้วลองใหม่นะคะ';
  end if;

  for s in select * from tgat_prep_subjects where code = any(v_codes) and is_active order by sort_order, code loop
    if not v_topic then v_minutes := v_minutes + case when v_isstage then ceil(s.minutes * st.frac)::int else s.minutes end; end if;
    for sec in select * from tgat_prep_sections where subject_id = s.id order by sort_order loop
      v_start := jsonb_array_length(v_list);
      for g in select * from tgat_prep_groups where section_id = sec.id and (not v_topic or id = p_group) order by sort_order loop
        if v_topic then
          v_has_sets := exists (select 1 from tgat_prep_sets where group_id = g.id);
          v_limit := case when v_has_sets then 2 else 10 end;
        elsif v_isstage then
          v_units := (select count(*) from tgat_prep_questions qq where qq.group_id = g.id and qq.set_id is null and qq.is_active)
                   + (select count(*) from tgat_prep_sets ss2 where ss2.group_id = g.id
                        and exists (select 1 from tgat_prep_questions qq where qq.set_id = ss2.id and qq.is_active));
          v_limit := greatest(1, ceil(least(coalesce(g.quota, v_units), v_units) * st.frac)::int);
        else
          v_limit := coalesce(g.quota, 1000000);
        end if;
        for u in
          select * from (
            select 'q'::text kind, qq.id uid from tgat_prep_questions qq
              where qq.group_id = g.id and qq.set_id is null and qq.is_active
            union all
            select 's', ss3.id from tgat_prep_sets ss3
              where ss3.group_id = g.id and exists (select 1 from tgat_prep_questions qq where qq.set_id = ss3.id and qq.is_active)
          ) x order by random() limit v_limit
        loop
          for q in
            select qq.*, ss4.passage from tgat_prep_questions qq left join tgat_prep_sets ss4 on ss4.id = qq.set_id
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
      if v_cnt > 0 then v_ppq := v_ppq || jsonb_build_object(sec.id::text, (case when v_topic then 100 else sec.score end) / v_cnt); end if;
    end loop;
  end loop;

  if jsonb_array_length(v_list) = 0 then raise exception 'ยังไม่มีข้อสอบในหัวข้อที่เลือก'; end if;
  if v_topic then v_minutes := greatest(5, ceil(jsonb_array_length(v_list) * 1.5)::int); end if;

  insert into tgat_prep_sessions(student_id, subjects, items, minutes, mode, group_id, stage_no)
  values (v_uid, v_codes, jsonb_build_object('list', v_list, 'ppq', v_ppq), v_minutes, v_mode, p_group, p_stage)
  returning id into v_sid;

  return jsonb_build_object('session_id', v_sid, 'minutes', v_minutes, 'mode', v_mode, 'stage_no', p_stage,
                            'pass_pct', case when v_isstage then st.pass_pct end, 'questions', v_out);
end $$;
revoke all on function public.tgat_prep_start(text[], uuid, int) from public, anon;
grant execute on function public.tgat_prep_start(text[], uuid, int) to authenticated;

-- ---------- ส่งคำตอบ: ด่าน = ตัดสินผ่าน/ไม่ผ่าน (ต่อจาก 20261214f) ----------
do $m$
declare d text;
begin
  d := pg_get_functiondef('public.tgat_prep_submit(uuid,jsonb)'::regprocedure);
  if position('v_stage_pass' in d) > 0 then return; end if;  -- ทำไปแล้ว
  d := replace(d, 'v_used int; v_timeup boolean; v_room text; v_res jsonb;',
                  'v_used int; v_timeup boolean; v_room text; v_res jsonb; v_stage_pass numeric; v_passed boolean;');
  d := replace(d, 'detail, mode, group_id)', 'detail, mode, group_id, stage_no, passed)');
  d := replace(d, $a$, ss.mode, ss.group_id);$a$, $a$, ss.mode, ss.group_id, ss.stage_no, v_passed);$a$);
  d := replace(d, '  insert into tgat_prep_attempts(', $a$  if ss.mode = 'stage' then
    select pass_pct into v_stage_pass from tgat_prep_stages where stage_no = ss.stage_no;
    v_passed := not v_timeup and coalesce((v_res->>'score')::numeric / nullif((v_res->>'max')::numeric,0) * 100, 0) >= coalesce(v_stage_pass, 101);
    v_res := v_res || jsonb_build_object('stage_no', ss.stage_no, 'pass_pct', v_stage_pass, 'passed', v_passed);
    if not v_passed then
      -- ยังไม่ผ่าน: บอกแค่ถูก/ผิด ไม่เปิดเฉลยและคำอธิบาย
      select coalesce(jsonb_agg(jsonb_build_object('status', x->>'status', 'your', x->'your', 'locked', true) order by o), '[]')
        into v_review from jsonb_array_elements(v_review) with ordinality t(x,o);
    end if;
  end if;
  insert into tgat_prep_attempts($a$);
  execute d;
end $m$;

-- ---------- แผนที่ด่านของฉัน ----------
create or replace function public.tgat_prep_stage_map()
returns jsonb language sql stable security definer set search_path = public as $$
  with me as (
    select id, role, nullif(substring(coalesce(class_room,'') from 'ม\.?\s*([1-6])'),'')::int lv
    from profiles where id = auth.uid()
  ),
  units as (
    select g.id gid, g.subject_id, g.quota, 1 n from tgat_prep_groups g join tgat_prep_questions q on q.group_id = g.id and q.set_id is null and q.is_active where g.section_id is not null
    union all
    select g.id, g.subject_id, g.quota, count(q.*) from tgat_prep_groups g join tgat_prep_sets s on s.group_id = g.id
      join tgat_prep_questions q on q.set_id = s.id and q.is_active where g.section_id is not null group by g.id, s.id
  ),
  gu as (select gid, subject_id, quota, count(*) nu, avg(n) avg_n from units group by gid, subject_id, quota)
  select coalesce(jsonb_agg(jsonb_build_object(
      'code', s.code, 'name', s.name, 'color', s.color,
      'stages', (
        select jsonb_agg(jsonb_build_object(
            'stage_no', st.stage_no, 'name', st.name, 'pass_pct', st.pass_pct,
            'minutes', ceil(s.minutes * st.frac)::int,
            'questions', (select coalesce(sum(round(greatest(1, ceil(least(coalesce(gu.quota, gu.nu), gu.nu) * st.frac)) * gu.avg_n)),0)::int
                          from gu where gu.subject_id = s.id),
            'tries', (select count(*) from tgat_prep_attempts a where a.student_id = me.id and a.mode = 'stage' and a.stage_no = st.stage_no and a.subjects[1] = s.code),
            'best_pct', (select max(a.percentage) from tgat_prep_attempts a where a.student_id = me.id and a.mode = 'stage' and a.stage_no = st.stage_no and a.subjects[1] = s.code),
            'passed', exists (select 1 from tgat_prep_attempts a where a.student_id = me.id and a.mode = 'stage' and a.stage_no = st.stage_no and a.subjects[1] = s.code and a.passed),
            'unlocked', tgat_prep_stage_unlocked(me.id, s.code, st.stage_no)
          ) order by st.stage_no)
        from tgat_prep_stages st)
    ) order by s.sort_order, s.code), '[]')
  from tgat_prep_subjects s, me
  where s.is_active and (me.role <> 'student' or coalesce(me.lv,0) = any(s.levels))
    and exists (select 1 from gu where gu.subject_id = s.id);
$$;
revoke all on function public.tgat_prep_stage_map() from public, anon;
grant execute on function public.tgat_prep_stage_map() to authenticated;
