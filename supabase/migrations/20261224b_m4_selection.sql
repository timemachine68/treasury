-- คัดเลือก ม.4 โครงการรักเดียวใจเดียว (ม.3 เดิม) — ตารางใหม่ 3 ตาราง ไม่แตะตารางเดิม
-- นักเรียนอ่าน/เขียนตารางตรงไม่ได้เลย ผ่าน RPC เท่านั้น · ครูแนะแนวและแอดมินอ่านได้ เขียนผ่าน RPC เท่านั้น

create table public.m4_rounds (
  id uuid primary key default gen_random_uuid(),
  name text not null check (length(btrim(name)) between 1 and 120),
  academic_year int not null,
  is_open boolean not null default false,
  conduct_min int check (conduct_min between 0 and 50),
  decisions jsonb not null default '{}'::jsonb,
  seed int not null default floor(random() * 2147483647)::int,
  draw_no int not null default 1,
  rev int not null default 1,
  result_saved_at timestamptz,
  result_saved_by uuid references public.profiles(id) on delete set null,
  announced_at timestamptz,
  created_by uuid not null default auth.uid(),
  created_at timestamptz not null default now()
);
create table public.m4_plans (
  round_id uuid not null references public.m4_rounds(id) on delete cascade,
  code text not null,
  name text not null,
  seats int not null check (seats between 0 and 500),
  min_gpa numeric(3,2) not null check (min_gpa between 0 and 4),
  tags text[] not null default '{}',
  sort int not null,
  primary key (round_id, code)
);
create table public.m4_applications (
  id uuid primary key default gen_random_uuid(),
  round_id uuid not null references public.m4_rounds(id) on delete cascade,
  profile_id uuid not null references public.profiles(id) on delete cascade,
  class_room text,
  gpa numeric(3,2) not null check (gpa between 0 and 4),
  conduct int not null check (conduct between 0 and 50),
  student_gpa numeric(3,2) not null,
  student_conduct int not null,
  choice1 text not null,
  choice2 text,
  verified_at timestamptz,
  verified_by uuid references public.profiles(id) on delete set null,
  disqualified_reason text,
  result_plan text,
  result_kind text check (result_kind in ('c1','c2','sys','none')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (round_id, profile_id),
  check (choice2 is null or choice2 <> choice1),
  foreign key (round_id, choice1) references public.m4_plans(round_id, code),
  foreign key (round_id, choice2) references public.m4_plans(round_id, code),
  foreign key (round_id, result_plan) references public.m4_plans(round_id, code)
);
create index m4_applications_profile_idx on public.m4_applications(profile_id);
comment on table public.m4_applications is 'ใบเลือกแผน ม.4 — นักเรียนอ่านตรงไม่ได้ ใช้ m4_my_form / m4_submit; ผลเห็นเมื่อครูประกาศเท่านั้น';

alter table public.m4_rounds enable row level security;
alter table public.m4_plans enable row level security;
alter table public.m4_applications enable row level security;
revoke all on public.m4_rounds, public.m4_plans, public.m4_applications from public, anon, authenticated;
grant select on public.m4_rounds, public.m4_plans, public.m4_applications to authenticated;
create policy "m4 rounds staff read" on public.m4_rounds for select to authenticated using ((select public.iv_is_staff()));
create policy "m4 plans staff read" on public.m4_plans for select to authenticated using ((select public.iv_is_staff()));
create policy "m4 applications staff read" on public.m4_applications for select to authenticated using ((select public.iv_is_staff()));

-- ใช้ภายใน: เช็กสิทธิ์ครู ล็อกรอบ ล้างผลเก่าที่ไม่ตรงกับข้อมูลแล้ว
create function public.m4_staff_touch(p_round uuid) returns void
language plpgsql security definer set search_path to 'public' as $$
declare r public.m4_rounds;
begin
  if not public.iv_is_staff() then raise exception 'เฉพาะครูแนะแนวเท่านั้น' using errcode = '42501'; end if;
  select * into r from public.m4_rounds where id = p_round for update;
  if not found then raise exception 'ไม่พบรอบนี้'; end if;
  if r.announced_at is not null then raise exception 'ประกาศผลไปแล้ว ถ้าจะแก้ให้กดยกเลิกประกาศก่อน'; end if;
  update public.m4_rounds set rev = rev + 1, result_saved_at = null, result_saved_by = null where id = p_round;
  if r.result_saved_at is not null then
    update public.m4_applications set result_plan = null, result_kind = null where round_id = p_round;
  end if;
end $$;

-- ===== นักเรียน =====
create function public.m4_my_form() returns json
language plpgsql stable security definer set search_path to 'public' as $$
declare me public.profiles; r public.m4_rounds; a public.m4_applications; v_plans json;
begin
  select * into me from public.profiles where id = auth.uid();
  if not found then raise exception 'กรุณาเข้าสู่ระบบ' using errcode = '42501'; end if;
  if me.role <> 'student' then return json_build_object('role', me.role); end if;
  select * into r from public.m4_rounds order by created_at desc limit 1;
  if found then select * into a from public.m4_applications where round_id = r.id and profile_id = me.id; end if;
  select json_agg(json_build_object('code', p.code, 'name', p.name, 'seats', p.seats, 'min_gpa', p.min_gpa,
      'first', case when a.id is not null then x.n end,
      'above', case when a.id is not null then x.above end,
      'equal', case when a.id is not null then x.eq end) order by p.sort)
    into v_plans
  from public.m4_plans p
  cross join lateral (
    select count(*) n, count(*) filter (where o.gpa > a.gpa) above, count(*) filter (where o.gpa = a.gpa) eq
    from public.m4_applications o
    where o.round_id = r.id and o.choice1 = p.code and o.profile_id <> me.id and o.gpa >= p.min_gpa
      and o.disqualified_reason is null and (r.conduct_min is null or o.conduct >= r.conduct_min)
  ) x
  where p.round_id = r.id;
  return json_build_object(
    'role', 'student',
    'me', json_build_object('name', me.display_name, 'room', me.class_room, 'sid', me.student_id),
    'can_apply', coalesce(me.class_room like 'ม.3/%' and me.status = 'active', false),
    'round', case when r.id is null then null else json_build_object('id', r.id, 'name', r.name, 'is_open', r.is_open,
        'conduct_min', r.conduct_min, 'announced', r.announced_at is not null) end,
    'plans', coalesce(v_plans, '[]'::json),
    'mine', case when a.id is null then null else json_build_object('gpa', a.gpa, 'conduct', a.conduct, 'choice1', a.choice1,
        'choice2', a.choice2, 'verified', a.verified_at is not null,
        'corrected', a.gpa <> a.student_gpa or a.conduct <> a.student_conduct) end,
    'result', case when r.announced_at is not null and a.id is not null
        then json_build_object('plan', a.result_plan, 'kind', a.result_kind, 'reason', a.disqualified_reason) end);
end $$;

create function public.m4_submit(p_round uuid, p_gpa numeric, p_conduct int, p_choice1 text, p_choice2 text) returns void
language plpgsql security definer set search_path to 'public' as $$
declare me public.profiles; r public.m4_rounds; a public.m4_applications; v_gpa numeric; v_con int; v_c2 text := nullif(p_choice2, ''); v_bad text;
begin
  select * into me from public.profiles where id = auth.uid();
  if not found or me.role <> 'student' or me.status <> 'active' or coalesce(me.class_room, '') not like 'ม.3/%' then
    raise exception 'เลือกแผนได้เฉพาะนักเรียน ม.3 ที่กำลังเรียนอยู่' using errcode = '42501';
  end if;
  select * into r from public.m4_rounds where id = p_round for share;
  if not found or p_round is distinct from (select id from public.m4_rounds order by created_at desc limit 1) then
    raise exception 'รอบนี้ไม่ใช่รอบปัจจุบัน กรุณาเปิดหน้านี้ใหม่'; end if;
  if not r.is_open then raise exception 'รอบนี้ปิดรับแล้ว'; end if;
  select * into a from public.m4_applications where round_id = p_round and profile_id = me.id for update;
  if a.verified_at is not null or a.disqualified_reason is not null then v_gpa := a.gpa; v_con := a.conduct;  -- ครูตรวจแล้ว แก้ตัวเลขเองไม่ได้
  else v_gpa := p_gpa; v_con := p_conduct; end if;
  if v_gpa is null or v_gpa < 0 or v_gpa > 4 or v_gpa <> round(v_gpa, 2) then raise exception 'กรอกเกรด 0.00 ถึง 4.00 ทศนิยมไม่เกิน 2 ตำแหน่ง'; end if;
  if v_con is null or v_con < 0 or v_con > 50 then raise exception 'กรอกคะแนนความประพฤติ 0 ถึง 50'; end if;
  if p_choice1 is null or p_choice1 = '' then raise exception 'กรุณาเลือกอันดับ 1'; end if;
  if v_c2 = p_choice1 then raise exception 'อันดับ 1 กับอันดับ 2 ต้องไม่ซ้ำกัน'; end if;
  if (select count(*) from public.m4_plans where round_id = p_round and code in (p_choice1, v_c2)) <> (case when v_c2 is null then 1 else 2 end) then
    raise exception 'ไม่พบแผนที่เลือก กรุณาเปิดหน้านี้ใหม่'; end if;
  select string_agg(name || ' (ขั้นต่ำ ' || min_gpa || ')', ', ' order by sort) into v_bad
    from public.m4_plans where round_id = p_round and code in (p_choice1, v_c2) and min_gpa > v_gpa;
  if v_bad is not null then raise exception 'เกรดไม่ถึงขั้นต่ำของ %', v_bad; end if;
  insert into public.m4_applications as t (round_id, profile_id, class_room, gpa, conduct, student_gpa, student_conduct, choice1, choice2)
  values (p_round, me.id, me.class_room, v_gpa, v_con, v_gpa, v_con, p_choice1, v_c2)
  on conflict (round_id, profile_id) do update set class_room = excluded.class_room, gpa = excluded.gpa, conduct = excluded.conduct,
    student_gpa = case when t.verified_at is null and t.disqualified_reason is null then excluded.gpa else t.student_gpa end,
    student_conduct = case when t.verified_at is null and t.disqualified_reason is null then excluded.conduct else t.student_conduct end,
    choice1 = excluded.choice1, choice2 = excluded.choice2, updated_at = now();
end $$;

create function public.m4_withdraw(p_round uuid) returns void
language plpgsql security definer set search_path to 'public' as $$
begin
  perform 1 from public.m4_rounds where id = p_round and is_open for share;
  if not found then raise exception 'รอบนี้ปิดรับแล้ว ถ้าต้องการยกเลิกให้แจ้งครูแนะแนว'; end if;
  delete from public.m4_applications where round_id = p_round and profile_id = auth.uid() and disqualified_reason is null;
end $$;

-- ===== ครูแนะแนว =====
create function public.m4_admin_data(p_round uuid default null) returns json
language plpgsql stable security definer set search_path to 'public' as $$
declare v uuid := p_round;
begin
  if not public.iv_is_staff() then raise exception 'เฉพาะครูแนะแนวเท่านั้น' using errcode = '42501'; end if;
  if v is null then select id into v from public.m4_rounds order by created_at desc limit 1; end if;
  return json_build_object(
    'rounds', (select coalesce(json_agg(json_build_object('id', id, 'name', name) order by created_at desc), '[]'::json) from public.m4_rounds),
    'round', (select row_to_json(r) from public.m4_rounds r where id = v),
    'plans', (select coalesce(json_agg(row_to_json(p) order by sort), '[]'::json) from public.m4_plans p where round_id = v),
    'apps', (select coalesce(json_agg(json_build_object('id', a.id, 'name', p.display_name, 'sid', p.student_id, 'room', a.class_room,
        'gpa', a.gpa, 'conduct', a.conduct, 'sgpa', a.student_gpa, 'sconduct', a.student_conduct, 'c1', a.choice1, 'c2', a.choice2,
        'verified', a.verified_at is not null, 'dq', a.disqualified_reason, 'plan', a.result_plan, 'kind', a.result_kind) order by a.id), '[]'::json)
      from public.m4_applications a join public.profiles p on p.id = a.profile_id where a.round_id = v),
    'missing', (select coalesce(json_agg(json_build_object('name', p.display_name, 'sid', p.student_id, 'room', p.class_room)), '[]'::json)
      from public.profiles p where p.role = 'student' and p.status = 'active' and p.class_room like 'ม.3/%'
        and v is not null and not exists (select 1 from public.m4_applications a where a.round_id = v and a.profile_id = p.id)));
end $$;

create function public.m4_round_create(p_name text) returns uuid
language plpgsql security definer set search_path to 'public' as $$
declare v uuid; prev uuid;
begin
  if not public.iv_is_staff() then raise exception 'เฉพาะครูแนะแนวเท่านั้น' using errcode = '42501'; end if;
  perform pg_advisory_xact_lock(hashtext('m4_round_create'));
  select id into prev from public.m4_rounds order by created_at desc limit 1;
  if exists (select 1 from public.m4_rounds where is_open) then raise exception 'ปิดรับรอบปัจจุบันก่อน แล้วค่อยเริ่มรอบใหม่'; end if;
  insert into public.m4_rounds (name, academic_year, conduct_min, created_by, created_at)
  values (btrim(p_name), public.thai_academic_year((now() at time zone 'Asia/Bangkok')::date) + 1,
    (select conduct_min from public.m4_rounds where id = prev), auth.uid(), clock_timestamp()) returning id into v;
  if prev is not null then
    insert into public.m4_plans select v, code, name, seats, min_gpa, tags, sort from public.m4_plans where round_id = prev;
  else
    insert into public.m4_plans (round_id, code, name, seats, min_gpa, tags, sort) values
      (v, 'sci', 'วิทย์-คณิต', 120, 3.00, '{sci,math}', 1),
      (v, 'em', 'อังกฤษ-คณิต', 40, 2.00, '{math,eng}', 2),
      (v, 'en', 'อังกฤษ-ฝรั่งเศส (อังกฤษ)', 20, 2.00, '{eng,lang}', 3),
      (v, 'fr', 'อังกฤษ-ฝรั่งเศส (ฝรั่งเศส)', 20, 2.00, '{eng,lang}', 4),
      (v, 'cn', 'จีน-ญี่ปุ่น (จีน)', 20, 2.00, '{lang,asia}', 5),
      (v, 'jp', 'จีน-ญี่ปุ่น (ญี่ปุ่น)', 20, 2.00, '{lang,asia}', 6),
      (v, 'co', 'คอมพิวเตอร์-ธุรกิจ', 40, 2.00, '{biz,com}', 7),
      (v, 'bi', 'การงานอาชีพ-ธุรกิจ', 40, 2.00, '{biz,work}', 8);
  end if;
  return v;
end $$;

create function public.m4_round_open(p_round uuid, p_open boolean) returns void
language plpgsql security definer set search_path to 'public' as $$
begin
  perform public.m4_staff_touch(p_round);
  if p_open and p_round is distinct from (select id from public.m4_rounds order by created_at desc limit 1) then
    raise exception 'เปิดรับได้เฉพาะรอบล่าสุด'; end if;
  update public.m4_rounds set is_open = p_open where id = p_round;
end $$;

create function public.m4_round_settings(p_round uuid, p_name text, p_conduct_min int, p_plans jsonb) returns void
language plpgsql security definer set search_path to 'public' as $$
begin
  perform public.m4_staff_touch(p_round);
  update public.m4_rounds set name = btrim(p_name), conduct_min = p_conduct_min where id = p_round;
  update public.m4_plans p set seats = x.seats, min_gpa = x.min_gpa
    from jsonb_to_recordset(p_plans) as x(code text, seats int, min_gpa numeric) where p.round_id = p_round and p.code = x.code;
end $$;

-- ยืนยันเฉพาะใบที่ตัวเลขยังตรงกับที่ครูเห็นบนจอ (กันนักเรียนแก้เกรดระหว่างครูกดยืนยัน)
create function public.m4_verify(p_round uuid, p_items jsonb) returns int
language plpgsql security definer set search_path to 'public' as $$
declare n int;
begin
  perform public.m4_staff_touch(p_round);
  update public.m4_applications a set verified_at = now(), verified_by = auth.uid(), updated_at = now()
    from jsonb_to_recordset(p_items) as x(id uuid, gpa numeric, conduct int)
    where a.id = x.id and a.round_id = p_round and a.gpa = x.gpa and a.conduct = x.conduct and a.verified_at is null;
  get diagnostics n = row_count;
  return n;
end $$;

create function public.m4_staff_edit(p_app uuid, p_gpa numeric, p_conduct int, p_verified boolean, p_dq text) returns void
language plpgsql security definer set search_path to 'public' as $$
declare v uuid;
begin
  if not public.iv_is_staff() then raise exception 'เฉพาะครูแนะแนวเท่านั้น' using errcode = '42501'; end if;
  select round_id into v from public.m4_applications where id = p_app;
  if v is null then raise exception 'ไม่พบใบเลือกแผนนี้ นักเรียนอาจยกเลิกไปแล้ว'; end if;
  perform public.m4_staff_touch(v);
  if p_gpa <> round(p_gpa, 2) then raise exception 'เกรดใส่ทศนิยมได้ไม่เกิน 2 ตำแหน่ง'; end if;
  update public.m4_applications set gpa = p_gpa, conduct = p_conduct,
    verified_at = case when p_verified then now() end, verified_by = case when p_verified then auth.uid() end,
    disqualified_reason = nullif(btrim(p_dq), ''), updated_at = now() where id = p_app;
end $$;

create function public.m4_set_decisions(p_round uuid, p_decisions jsonb) returns void
language plpgsql security definer set search_path to 'public' as $$
begin
  perform public.m4_staff_touch(p_round);
  if jsonb_typeof(p_decisions) is distinct from 'object' then raise exception 'ข้อมูลการตัดสินไม่ถูกต้อง'; end if;
  update public.m4_rounds set decisions = p_decisions where id = p_round;
end $$;

create function public.m4_redraw(p_round uuid) returns void
language plpgsql security definer set search_path to 'public' as $$
begin
  perform public.m4_staff_touch(p_round);
  update public.m4_rounds set seed = floor(random() * 2147483647)::int, draw_no = draw_no + 1 where id = p_round;
end $$;

create function public.m4_save_result(p_round uuid, p_rev int, p_results jsonb) returns void
language plpgsql security definer set search_path to 'public' as $$
declare r public.m4_rounds; n int;
begin
  if not public.iv_is_staff() then raise exception 'เฉพาะครูแนะแนวเท่านั้น' using errcode = '42501'; end if;
  select * into r from public.m4_rounds where id = p_round for update;
  if not found then raise exception 'ไม่พบรอบนี้'; end if;
  if r.announced_at is not null then raise exception 'ประกาศผลไปแล้ว ถ้าจะแก้ให้กดยกเลิกประกาศก่อน'; end if;
  if r.is_open then raise exception 'ปิดรับก่อน แล้วค่อยบันทึกผล'; end if;
  if r.rev <> p_rev then raise exception 'ข้อมูลเพิ่งเปลี่ยน กดโหลดใหม่ แล้วตรวจผลอีกครั้ง'; end if;
  select count(*) into n from public.m4_applications where round_id = p_round and verified_at is null and disqualified_reason is null;
  if n > 0 then raise exception 'ยังมี % คนที่ครูไม่ได้ยืนยันเกรด', n; end if;
  update public.m4_applications a set result_plan = x.plan, result_kind = x.kind
    from jsonb_to_recordset(p_results) as x(id uuid, plan text, kind text) where a.id = x.id and a.round_id = p_round;
  if exists (select 1 from public.m4_applications where round_id = p_round and result_kind is null) then raise exception 'ผลไม่ครบทุกคน กดโหลดใหม่'; end if;
  if exists (select 1 from public.m4_applications a left join public.m4_plans p on p.round_id = a.round_id and p.code = a.result_plan
      where a.round_id = p_round and (
        (a.result_kind = 'none') <> (a.result_plan is null)
        or (a.result_plan is not null and (a.disqualified_reason is not null or a.gpa < p.min_gpa or (r.conduct_min is not null and a.conduct < r.conduct_min)))
        or (a.result_kind = 'c1' and a.result_plan <> a.choice1)
        or (a.result_kind = 'c2' and a.result_plan is distinct from a.choice2)))
    or exists (select 1 from public.m4_plans p where p.round_id = p_round
      and (select count(*) from public.m4_applications a where a.round_id = p_round and a.result_plan = p.code) > p.seats) then
    raise exception 'ผลไม่ตรงกับกติกา ยังไม่ได้บันทึก'; end if;
  update public.m4_rounds set result_saved_at = now(), result_saved_by = auth.uid() where id = p_round;
end $$;

create function public.m4_announce(p_round uuid, p_on boolean) returns void
language plpgsql security definer set search_path to 'public' as $$
declare r public.m4_rounds;
begin
  if not public.iv_is_staff() then raise exception 'เฉพาะครูแนะแนวเท่านั้น' using errcode = '42501'; end if;
  select * into r from public.m4_rounds where id = p_round for update;
  if not found then raise exception 'ไม่พบรอบนี้'; end if;
  if p_on and r.result_saved_at is null then raise exception 'บันทึกผลก่อน แล้วค่อยประกาศ'; end if;
  update public.m4_rounds set announced_at = case when p_on then now() end where id = p_round;
end $$;

do $$ declare f record; begin
  for f in select p.oid::regprocedure s, p.proname from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname like 'm4\_%' loop
    execute format('revoke all on function %s from public, anon, authenticated', f.s);
    if f.proname <> 'm4_staff_touch' then execute format('grant execute on function %s to authenticated', f.s); end if;
  end loop;
end $$;
