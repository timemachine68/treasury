-- ระบบรับสมัครโควตาสถานศึกษาเครือข่าย MOU (รอบแรก: มทร.กรุงเทพ ปีการศึกษา 2570)
-- เลขบัตรประชาชนไม่เก็บซ้ำ: อ่านจาก student_identity ตอนส่งออก (เฉพาะ iv_is_staff) · นักเรียนเห็นแค่ 4 ตัวท้ายของตัวเอง

create table public.mouq_rounds (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  university text not null,
  academic_year integer not null check (academic_year between 2560 and 2700),
  is_open boolean not null default false,
  closes_at timestamptz not null,
  announced_at timestamptz,
  calendar jsonb not null default '[]',
  links jsonb not null default '{}',
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  unique (university, academic_year)
);

create table public.mouq_programs (
  id uuid primary key default gen_random_uuid(),
  round_id uuid not null references public.mouq_rounds(id) on delete cascade,
  code text not null,
  faculty text not null,
  name text not null,
  study_type text not null,
  seats integer not null check (seats >= 0),
  min_gpax numeric(3,2) check (min_gpax between 0 and 4),
  fee_first integer,
  fee_next integer,
  req jsonb not null default '{}',
  note text,
  schedule text,
  is_active boolean not null default true,
  sort integer not null default 0,
  unique (round_id, code)
);

create table public.mouq_applications (
  id uuid primary key default gen_random_uuid(),
  round_id uuid not null references public.mouq_rounds(id) on delete restrict,
  profile_id uuid not null references public.profiles(id) on delete restrict,
  class_room text not null,
  choice1 uuid not null references public.mouq_programs(id) on delete restrict,
  choice2 uuid references public.mouq_programs(id) on delete restrict,
  gpax numeric(3,2) not null check (gpax between 0 and 4),
  study_plan text not null,
  height_cm numeric(4,1) not null check (height_cm between 100 and 230),
  weight_kg numeric(4,1) not null check (weight_kg between 25 and 250),
  phone text not null check (phone ~ '^0\d{8,9}$'),
  email text not null check (email ~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' and length(email) <= 120),
  grades jsonb not null default '{}',
  transcript_path text,
  consent_path text,
  agreed_at timestamptz not null,
  status text not null default 'submitted' check (status in ('submitted','returned','verified','withdrawn')),
  teacher_note text,
  verified_by uuid references public.profiles(id) on delete set null,
  verified_at timestamptz,
  result text check (result in ('selected','reserve','rejected')),
  result_program uuid references public.mouq_programs(id) on delete restrict,
  sent_at timestamptz,
  uni_result text check (uni_result in ('pass','fail')),
  submitted_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (round_id, profile_id),
  check (choice1 is distinct from choice2),
  check (coalesce(result = 'selected', false) = (result_program is not null)),
  check (result is null or status = 'verified'),
  check (sent_at is null or result = 'selected'),
  check (uni_result is null or sent_at is not null)
);
create index mouq_app_profile_idx on public.mouq_applications (profile_id);
create index mouq_app_c1_idx on public.mouq_applications (choice1);
create index mouq_app_c2_idx on public.mouq_applications (choice2);
create index mouq_app_rp_idx on public.mouq_applications (result_program);

alter table public.mouq_rounds enable row level security;
alter table public.mouq_programs enable row level security;
alter table public.mouq_applications enable row level security;
revoke all on public.mouq_rounds, public.mouq_programs, public.mouq_applications from public, anon, authenticated;
grant select on public.mouq_rounds, public.mouq_programs, public.mouq_applications to authenticated;
create policy mouq_rounds_staff_read on public.mouq_rounds for select to authenticated using ((select public.iv_is_staff()));
create policy mouq_programs_staff_read on public.mouq_programs for select to authenticated using ((select public.iv_is_staff()));
create policy mouq_apps_staff_read on public.mouq_applications for select to authenticated using ((select public.iv_is_staff()));

-- ตรวจคุณสมบัติที่วัดเป็นตัวเลขได้ คืนรายการที่ไม่ผ่าน (ว่าง = ผ่าน)
create function public.mouq_check(p public.mouq_programs, p_gpax numeric, p_male boolean, p_height numeric, p_weight numeric, p_grades jsonb)
returns text[] language plpgsql immutable set search_path to '' as $$
declare bad text[] := '{}'; k text; need numeric; have numeric; s text := case when p_male then 'm' else 'f' end;
  nm jsonb := '{"math":"คณิตศาสตร์","sci":"วิทยาศาสตร์และเทคโนโลยี","lang":"ภาษาต่างประเทศ","soc":"สังคมศึกษา"}';
begin
  if p.min_gpax is not null and coalesce(p_gpax, 0) < p.min_gpax then bad := bad || ('เกรดเฉลี่ยสะสมต้องไม่ต่ำกว่า ' || p.min_gpax); end if;
  for k, need in select key, value::text::numeric from jsonb_each(coalesce(p.req->'gpa', '{}')) loop
    have := (p_grades->'gpa'->>k)::numeric;
    if have is null then bad := bad || ('ยังไม่ได้กรอกเกรดเฉลี่ยกลุ่มสาระ' || (nm->>k));
    elsif have < need then bad := bad || ('เกรดเฉลี่ยกลุ่มสาระ' || (nm->>k) || 'ต้องไม่ต่ำกว่า ' || to_char(need, 'FM0.00')); end if;
  end loop;
  for k, need in select key, value::text::numeric from jsonb_each(coalesce(p.req->'credits', '{}')) loop
    have := (p_grades->'credits'->>k)::numeric;
    if have is null then bad := bad || ('ยังไม่ได้กรอกหน่วยกิตกลุ่มสาระ' || (nm->>k));
    elsif have < need then bad := bad || ('หน่วยกิตกลุ่มสาระ' || (nm->>k) || 'ต้องไม่น้อยกว่า ' || need); end if;
  end loop;
  need := (p.req->'height'->>s)::numeric;
  if need is not null and p_height < need then bad := bad || ('ส่วนสูงต้องไม่ต่ำกว่า ' || need || ' ซม.'); end if;
  if p.req ? 'weight' and (p_weight < (p.req->'weight'->s->>0)::numeric or p_weight > (p.req->'weight'->s->>1)::numeric) then
    bad := bad || ('น้ำหนักต้องอยู่ระหว่าง ' || (p.req->'weight'->s->>0) || '-' || (p.req->'weight'->s->>1) || ' กก.'); end if;
  return bad;
end $$;

create function public.mouq_current_round() returns public.mouq_rounds
language sql stable security definer set search_path to '' as $$
  select * from public.mouq_rounds order by created_at desc, id limit 1
$$;

-- นักเรียนแก้ใบสมัครได้ไหม: รอบเปิดและยังไม่ถูกตรวจ หรือครูส่งกลับให้แก้ (แก้ได้แม้ปิดรับแล้ว)
create function public.mouq_can_edit(p_uid uuid) returns boolean
language sql stable security definer set search_path to '' as $$
  select exists (
    select 1 from public.profiles me cross join public.mouq_current_round() r
    left join public.mouq_applications a on a.round_id = r.id and a.profile_id = me.id
    where me.id = p_uid and me.role = 'student' and me.status = 'active' and me.class_room like 'ม.6/%' and r.id is not null
      and (a.status = 'returned' or (r.is_open and now() < r.closes_at and coalesce(a.status, 'withdrawn') in ('submitted','withdrawn')))
  )
$$;

create function public.mouq_my_form() returns json
language plpgsql stable security definer set search_path to '' as $$
declare me public.profiles; r public.mouq_rounds; a public.mouq_applications; i public.student_identity;
begin
  select * into me from public.profiles where id = auth.uid();
  if not found then raise exception 'กรุณาเข้าสู่ระบบ' using errcode = '42501'; end if;
  if me.role <> 'student' then return json_build_object('role', me.role); end if;
  r := public.mouq_current_round();
  select * into i from public.student_identity where profile_id = me.id;
  select * into a from public.mouq_applications where round_id = r.id and profile_id = me.id;
  return json_build_object('role', 'student',
    'me', json_build_object('id', me.id, 'name', me.display_name, 'room', me.class_room, 'prefix', i.prefix,
        'first', i.first_name, 'last', i.last_name, 'id_tail', right(i.citizen_id, 4)),
    'is_m6', coalesce(me.class_room like 'ม.6/%' and me.status = 'active', false),
    'can_edit', public.mouq_can_edit(me.id),
    'round', case when r.id is null then null else json_build_object('id', r.id, 'name', r.name, 'university', r.university,
        'is_open', r.is_open and now() < r.closes_at, 'closes_at', r.closes_at, 'announced', r.announced_at is not null,
        'calendar', r.calendar, 'links', r.links - 'teacher_system') end,
    'programs', coalesce((select json_agg(json_build_object('id', p.id, 'code', p.code, 'faculty', p.faculty, 'name', p.name,
        'type', p.study_type, 'seats', p.seats, 'min_gpax', p.min_gpax, 'fee_first', p.fee_first, 'fee_next', p.fee_next,
        'req', p.req, 'note', p.note, 'schedule', p.schedule, 'active', p.is_active,
        'applied', (select count(*) from public.mouq_applications o where o.choice1 = p.id and o.status <> 'withdrawn' and o.profile_id <> me.id)) order by p.sort)
      from public.mouq_programs p where p.round_id = r.id and (p.is_active or p.id in (a.choice1, a.choice2))), '[]'::json),
    'mine', case when a.id is null then null else json_build_object('status', a.status, 'choice1', a.choice1, 'choice2', a.choice2,
        'gpax', a.gpax, 'study_plan', a.study_plan, 'height_cm', a.height_cm, 'weight_kg', a.weight_kg, 'phone', a.phone, 'email', a.email,
        'grades', a.grades, 'transcript_path', a.transcript_path, 'consent_path', a.consent_path,
        'note', case when a.status = 'returned' then a.teacher_note end, 'submitted_at', a.submitted_at,
        'result', case when r.announced_at is not null then a.result end,
        'result_program', case when r.announced_at is not null then a.result_program end,
        'sent', r.announced_at is not null and a.sent_at is not null,
        'uni_result', case when r.announced_at is not null then a.uni_result end) end);
end $$;

create function public.mouq_submit(p_form jsonb) returns void
language plpgsql security definer set search_path to '' as $$
declare me public.profiles; r public.mouq_rounds; a public.mouq_applications; i public.student_identity;
  c1 public.mouq_programs; c2 public.mouq_programs; pr public.mouq_programs;
  v_gpax numeric; v_h numeric; v_w numeric; v_male boolean; v_plan text := btrim(coalesce(p_form->>'study_plan', ''));
  v_phone text := regexp_replace(coalesce(p_form->>'phone', ''), '[\s-]', '', 'g'); v_email text := lower(btrim(coalesce(p_form->>'email', '')));
  v_g jsonb := '{}'; v_t text := nullif(p_form->>'transcript_path', ''); v_c text := nullif(p_form->>'consent_path', ''); bad text[]; k text; f text; n numeric;
begin
  select * into me from public.profiles where id = auth.uid();
  if not found or me.role <> 'student' or me.status <> 'active' or coalesce(me.class_room, '') not like 'ม.6/%' then
    raise exception 'สมัครได้เฉพาะนักเรียน ม.6 ที่กำลังเรียนอยู่' using errcode = '42501'; end if;
  r := public.mouq_current_round();
  if r.id is null then raise exception 'ยังไม่มีรอบรับสมัคร'; end if;
  perform 1 from public.mouq_rounds where id = r.id for share;
  select * into a from public.mouq_applications where round_id = r.id and profile_id = me.id for update;
  if not public.mouq_can_edit(me.id) then
    if a.status = 'verified' then raise exception 'ครูตรวจใบสมัครแล้ว แก้ไขไม่ได้ ถ้าต้องการแก้ให้แจ้งครูแนะแนว'; end if;
    raise exception 'ปิดรับสมัครแล้ว'; end if;
  select * into i from public.student_identity where profile_id = me.id;
  if not found then raise exception 'ยังไม่มีข้อมูลชื่อและเลขบัตรประชาชนของนักเรียนในระบบ กรุณาแจ้งครูแนะแนว'; end if;
  v_male := i.prefix in ('นาย', 'เด็กชาย', 'ด.ช.');

  begin
    v_gpax := (p_form->>'gpax')::numeric; v_h := (p_form->>'height_cm')::numeric; v_w := (p_form->>'weight_kg')::numeric;
    foreach f in array array['gpa','credits'] loop
      foreach k in array array['math','sci','lang','soc'] loop
        n := nullif(p_form->'grades'->f->>k, '')::numeric;
        if n is null then continue; end if;
        if n < 0 or (f = 'gpa' and (n > 4 or n <> round(n, 2))) or (f = 'credits' and n > 100) then raise exception 'x' using errcode = '22003'; end if;
        v_g := v_g || jsonb_build_object(f, coalesce(v_g->f, '{}') || jsonb_build_object(k, n));
      end loop;
    end loop;
  exception when invalid_text_representation or numeric_value_out_of_range then
    raise exception 'ตัวเลขที่กรอกไม่ถูกต้อง กรุณาตรวจเกรด หน่วยกิต ส่วนสูง และน้ำหนัก'; end;
  if v_gpax is null or v_gpax < 0 or v_gpax > 4 or v_gpax <> round(v_gpax, 2) then raise exception 'กรอกเกรดเฉลี่ยสะสม 0.00 ถึง 4.00 ทศนิยมไม่เกิน 2 ตำแหน่ง'; end if;
  if v_h is null or v_h not between 100 and 230 then raise exception 'กรอกส่วนสูงเป็นเซนติเมตร เช่น 165'; end if;
  if v_w is null or v_w not between 25 and 250 then raise exception 'กรอกน้ำหนักเป็นกิโลกรัม เช่น 52'; end if;
  if length(v_plan) not between 2 and 80 then raise exception 'กรุณาเลือกแผนการเรียน'; end if;
  if v_phone !~ '^0\d{8,9}$' then raise exception 'เบอร์โทรศัพท์ไม่ถูกต้อง'; end if;
  if v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' or length(v_email) > 120 then raise exception 'อีเมลไม่ถูกต้อง'; end if;
  if coalesce((p_form->>'agree')::boolean, false) is not true then raise exception 'กรุณายืนยันข้อมูลและยินยอมให้ส่งข้อมูลให้มหาวิทยาลัย'; end if;

  select * into c1 from public.mouq_programs where id = nullif(p_form->>'choice1', '')::uuid and round_id = r.id and is_active and seats > 0;
  if not found then raise exception 'กรุณาเลือกหลักสูตรอันดับ 1'; end if;
  if nullif(p_form->>'choice2', '') is not null then
    select * into c2 from public.mouq_programs where id = (p_form->>'choice2')::uuid and round_id = r.id and is_active and seats > 0;
    if not found then raise exception 'ไม่พบหลักสูตรสำรองที่เลือก'; end if;
    if c2.id = c1.id then raise exception 'หลักสูตรอันดับ 1 กับหลักสูตรสำรองต้องไม่ซ้ำกัน'; end if;
  end if;
  foreach pr in array array[c1, c2] loop
    if pr.id is null then continue; end if;
    bad := public.mouq_check(pr, v_gpax, v_male, v_h, v_w, v_g);
    if cardinality(bad) > 0 then raise exception 'คุณสมบัติไม่ตรงกับ % : %', pr.name, array_to_string(bad, ', '); end if;
  end loop;

  foreach f in array array[v_t, v_c] loop
    if f is null then continue; end if;
    if f !~ ('^' || me.id::text || '/(transcript|consent)-[0-9a-f-]{36}\.pdf$')
      or not exists (select 1 from storage.objects where bucket_id = 'mou-quota-docs' and name = f) then
      raise exception 'ไม่พบไฟล์ที่แนบ กรุณาแนบใหม่'; end if;
  end loop;

  insert into public.mouq_applications as t (round_id, profile_id, class_room, choice1, choice2, gpax, study_plan, height_cm, weight_kg,
      phone, email, grades, transcript_path, consent_path, agreed_at)
  values (r.id, me.id, me.class_room, c1.id, c2.id, v_gpax, v_plan, v_h, v_w, v_phone, v_email, v_g, v_t, v_c, now())
  on conflict (round_id, profile_id) do update set class_room = excluded.class_room, choice1 = excluded.choice1, choice2 = excluded.choice2,
    gpax = excluded.gpax, study_plan = excluded.study_plan, height_cm = excluded.height_cm, weight_kg = excluded.weight_kg, phone = excluded.phone,
    email = excluded.email, grades = excluded.grades, transcript_path = excluded.transcript_path, consent_path = excluded.consent_path,
    agreed_at = now(), status = 'submitted', submitted_at = now(), updated_at = now();
end $$;

create function public.mouq_withdraw() returns void
language plpgsql security definer set search_path to '' as $$
begin
  update public.mouq_applications a set status = 'withdrawn', result = null, result_program = null, verified_at = null, verified_by = null, updated_at = now()
  where a.profile_id = auth.uid() and a.round_id = (public.mouq_current_round()).id and a.sent_at is null and a.status <> 'withdrawn';
  if not found then raise exception 'ยกเลิกไม่ได้ ถ้าครูส่งชื่อให้มหาวิทยาลัยแล้วให้แจ้งครูแนะแนว'; end if;
end $$;

-- ===== ครูแนะแนว / แอดมิน =====
create function public.mouq_staff_data(p_round uuid default null) returns json
language plpgsql stable security definer set search_path to '' as $$
declare r public.mouq_rounds;
begin
  if not public.iv_is_staff() then raise exception 'หน้านี้สำหรับครูแนะแนวและผู้ดูแลระบบ' using errcode = '42501'; end if;
  if p_round is null then r := public.mouq_current_round(); else select * into r from public.mouq_rounds where id = p_round; end if;
  return json_build_object('round', case when r.id is null then null else to_json(r) end,
    'programs', coalesce((select json_agg(to_json(p) order by p.sort) from public.mouq_programs p where p.round_id = r.id), '[]'::json),
    'apps', coalesce((select json_agg(json_build_object('id', a.id, 'room', a.class_room, 'sid', me.student_id,
        'prefix', i.prefix, 'name', coalesce(i.first_name || ' ' || i.last_name, me.display_name), 'id_tail', right(i.citizen_id, 4),
        'choice1', a.choice1, 'choice2', a.choice2, 'gpax', a.gpax, 'study_plan', a.study_plan, 'height_cm', a.height_cm, 'weight_kg', a.weight_kg,
        'phone', a.phone, 'email', a.email, 'grades', a.grades, 'transcript_path', a.transcript_path, 'consent_path', a.consent_path,
        'status', a.status, 'note', a.teacher_note, 'result', a.result, 'result_program', a.result_program, 'sent_at', a.sent_at,
        'uni_result', a.uni_result, 'submitted_at', a.submitted_at, 'inactive', me.status <> 'active') order by a.submitted_at)
      from public.mouq_applications a join public.profiles me on me.id = a.profile_id left join public.student_identity i on i.profile_id = a.profile_id
      where a.round_id = r.id), '[]'::json));
end $$;

create function public.mouq_review(p_app uuid, p_action text, p_note text default null, p_gpax numeric default null) returns void
language plpgsql security definer set search_path to '' as $$
declare a public.mouq_applications; v_male boolean; pr public.mouq_programs; bad text[]; v_gpax numeric;
begin
  if not public.iv_is_staff() then raise exception 'ไม่มีสิทธิ์' using errcode = '42501'; end if;
  select * into a from public.mouq_applications where id = p_app for update;
  if not found then raise exception 'ไม่พบใบสมัคร'; end if;
  if a.sent_at is not null then raise exception 'ส่งชื่อให้มหาวิทยาลัยแล้ว ต้องยกเลิกเครื่องหมาย "ส่งแล้ว" ก่อน'; end if;
  if p_action = 'return' then
    if a.status not in ('submitted','verified') then raise exception 'ใบสมัครนี้ส่งกลับไม่ได้'; end if;
    if length(btrim(coalesce(p_note, ''))) < 3 then raise exception 'พิมพ์บอกนักเรียนด้วยว่าต้องแก้อะไร'; end if;
    update public.mouq_applications set status = 'returned', teacher_note = btrim(p_note), result = null, result_program = null,
      verified_at = null, verified_by = null, updated_at = now() where id = a.id;
  elsif p_action = 'verify' then
    if a.status <> 'submitted' then raise exception 'ใบสมัครนี้ไม่ได้รอตรวจ'; end if;
    if a.transcript_path is null or a.consent_path is null then raise exception 'เอกสารยังไม่ครบ ส่งกลับให้นักเรียนแนบก่อน'; end if;
    v_gpax := coalesce(p_gpax, a.gpax);
    if v_gpax < 0 or v_gpax > 4 or v_gpax <> round(v_gpax, 2) then raise exception 'เกรดไม่ถูกต้อง'; end if;
    select i.prefix in ('นาย', 'เด็กชาย', 'ด.ช.') into v_male from public.student_identity i where i.profile_id = a.profile_id;
    for pr in select * from public.mouq_programs where id in (a.choice1, a.choice2) loop
      bad := public.mouq_check(pr, v_gpax, v_male, a.height_cm, a.weight_kg, a.grades);
      if cardinality(bad) > 0 then raise exception 'คุณสมบัติไม่ตรงกับ % : %', pr.name, array_to_string(bad, ', '); end if;
    end loop;
    update public.mouq_applications set status = 'verified', gpax = v_gpax, teacher_note = nullif(btrim(coalesce(p_note, '')), ''),
      verified_at = now(), verified_by = auth.uid(), updated_at = now() where id = a.id;
  else raise exception 'คำสั่งไม่ถูกต้อง'; end if;
end $$;

create function public.mouq_set_result(p_app uuid, p_result text, p_program uuid default null) returns void
language plpgsql security definer set search_path to '' as $$
declare a public.mouq_applications; p public.mouq_programs;
begin
  if not public.iv_is_staff() then raise exception 'ไม่มีสิทธิ์' using errcode = '42501'; end if;
  select * into a from public.mouq_applications where id = p_app;
  if not found then raise exception 'ไม่พบใบสมัคร'; end if;
  if p_result = 'selected' then
    -- ล็อกหลักสูตรก่อน กันครูสองคนกดพร้อมกันแล้วเกินจำนวนรับ
    select * into p from public.mouq_programs where id = p_program and round_id = a.round_id for update;
    if not found or p.id not in (a.choice1, coalesce(a.choice2, a.choice1)) then raise exception 'เลือกได้เฉพาะหลักสูตรที่นักเรียนสมัคร'; end if;
    if (select count(*) from public.mouq_applications where result_program = p.id and id <> a.id) >= p.seats then
      raise exception '% รับได้ % คน เต็มแล้ว', p.name, p.seats; end if;
  end if;
  select * into a from public.mouq_applications where id = p_app for update;
  if a.status <> 'verified' then raise exception 'ต้องตรวจใบสมัครให้ผ่านก่อน'; end if;
  if a.sent_at is not null then raise exception 'ส่งชื่อให้มหาวิทยาลัยแล้ว ต้องยกเลิกเครื่องหมาย "ส่งแล้ว" ก่อน'; end if;
  update public.mouq_applications set result = nullif(p_result, ''), result_program = case when p_result = 'selected' then p.id end, updated_at = now()
  where id = a.id;
end $$;

-- เลือกตามเกรดเฉลี่ยสะสม: อันดับ 1 ก่อน แล้วค่อยหลักสูตรสำรองจากที่นั่งเหลือ · เกรดเท่ากันตรงที่นั่งสุดท้ายจะไม่เลือกให้ ครูตัดสินเอง
create function public.mouq_auto_select(p_round uuid) returns json
language plpgsql security definer set search_path to '' as $$
declare p record; v_left int; v_cut numeric; v_over boolean; v_tied uuid[] := '{}'; v_ids uuid[]; pass int; v_sel int := 0; v_res int; n int;
begin
  if not public.iv_is_staff() then raise exception 'ไม่มีสิทธิ์' using errcode = '42501'; end if;
  perform 1 from public.mouq_programs where round_id = p_round order by id for update;
  perform 1 from public.mouq_applications where round_id = p_round order by id for update;
  for pass in 1..2 loop
    for p in select * from public.mouq_programs where round_id = p_round and is_active order by sort loop
      select p.seats - count(*) into v_left from public.mouq_applications where result_program = p.id;
      if v_left <= 0 then continue; end if;
      select array_agg(id order by gpax desc) into v_ids from public.mouq_applications
        where round_id = p_round and status = 'verified' and result is null and not id = any(v_tied)
          and (case pass when 1 then choice1 else choice2 end) = p.id;
      v_over := coalesce(cardinality(v_ids), 0) > v_left;
      if v_over then
        select gpax into v_cut from public.mouq_applications where id = v_ids[v_left + 1];
        if v_cut = (select gpax from public.mouq_applications where id = v_ids[v_left]) then
          v_tied := v_tied || array(select id from public.mouq_applications where id = any(v_ids) and gpax = v_cut);
        end if;
        v_ids := array(select id from public.mouq_applications where id = any(v_ids) and gpax > v_cut);
      end if;
      update public.mouq_applications set result = 'selected', result_program = p.id, updated_at = now() where id = any(v_ids);
      get diagnostics n = row_count; v_sel := v_sel + n;
    end loop;
  end loop;
  update public.mouq_applications set result = 'reserve', updated_at = now()
    where round_id = p_round and status = 'verified' and result is null and not id = any(v_tied);
  get diagnostics v_res = row_count;
  return json_build_object('selected', v_sel, 'reserve', v_res, 'tied', cardinality(v_tied));
end $$;

create function public.mouq_mark_sent(p_apps uuid[], p_sent boolean) returns integer
language plpgsql security definer set search_path to '' as $$
declare n int;
begin
  if not public.iv_is_staff() then raise exception 'ไม่มีสิทธิ์' using errcode = '42501'; end if;
  update public.mouq_applications set sent_at = case when p_sent then coalesce(sent_at, now()) end,
    uni_result = case when p_sent then uni_result end, updated_at = now()
  where id = any(p_apps) and result = 'selected';
  get diagnostics n = row_count; return n;
end $$;

create function public.mouq_set_uni_result(p_app uuid, p_result text) returns void
language plpgsql security definer set search_path to '' as $$
begin
  if not public.iv_is_staff() then raise exception 'ไม่มีสิทธิ์' using errcode = '42501'; end if;
  update public.mouq_applications set uni_result = nullif(p_result, ''), updated_at = now() where id = p_app and sent_at is not null;
  if not found then raise exception 'บันทึกผลได้หลังส่งชื่อให้มหาวิทยาลัยแล้ว'; end if;
end $$;

create function public.mouq_save_round(p_round uuid, p_open boolean, p_closes timestamptz, p_announced boolean) returns void
language plpgsql security definer set search_path to '' as $$
begin
  if not public.iv_is_staff() then raise exception 'ไม่มีสิทธิ์' using errcode = '42501'; end if;
  if p_closes is null then raise exception 'กรุณาเลือกวันปิดรับ'; end if;
  update public.mouq_rounds set is_open = coalesce(p_open, false), closes_at = p_closes,
    announced_at = case when p_announced then coalesce(announced_at, now()) end where id = p_round;
  if not found then raise exception 'ไม่พบรอบรับสมัคร'; end if;
end $$;

create function public.mouq_save_program(p_program uuid, p_seats integer, p_min_gpax numeric, p_active boolean) returns void
language plpgsql security definer set search_path to '' as $$
declare n int;
begin
  if not public.iv_is_staff() then raise exception 'ไม่มีสิทธิ์' using errcode = '42501'; end if;
  perform 1 from public.mouq_programs where id = p_program for update;
  select count(*) into n from public.mouq_applications where result_program = p_program;
  if p_seats is null or p_seats < n then raise exception 'เลือกนักเรียนไว้แล้ว % คน จำนวนรับต้องไม่น้อยกว่านี้', n; end if;
  update public.mouq_programs set seats = p_seats, min_gpax = p_min_gpax, is_active = coalesce(p_active, true) where id = p_program;
end $$;

-- ข้อมูล 12 ช่องตามที่มหาวิทยาลัยให้กรอก มีเลขบัตรเต็ม: เฉพาะผู้ที่โรงเรียนเลือกแล้ว
create function public.mouq_export(p_round uuid) returns json
language plpgsql stable security definer set search_path to '' as $$
begin
  if not public.iv_is_staff() then raise exception 'ไม่มีสิทธิ์' using errcode = '42501'; end if;
  return coalesce((select json_agg(json_build_object('id', a.id, 'prefix', i.prefix, 'first', i.first_name, 'last', i.last_name, 'citizen_id', i.citizen_id,
      'study_plan', a.study_plan, 'gpax', a.gpax, 'height_cm', a.height_cm, 'weight_kg', a.weight_kg, 'phone', a.phone, 'email', a.email,
      'faculty', p.faculty, 'program', p.name, 'code', p.code, 'room', a.class_room, 'sid', me.student_id, 'sent', a.sent_at is not null)
      order by p.sort, a.gpax desc)
    from public.mouq_applications a join public.mouq_programs p on p.id = a.result_program join public.profiles me on me.id = a.profile_id
    left join public.student_identity i on i.profile_id = a.profile_id
    where a.round_id = p_round and a.result = 'selected'), '[]'::json);
end $$;

-- ===== ไฟล์แนบ =====
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('mou-quota-docs', 'mou-quota-docs', false, 4194304, array['application/pdf']);

create function public.mouq_can_upload(p_name text) returns boolean
language sql stable security definer set search_path to '' as $$
  select p_name ~ ('^' || auth.uid()::text || '/(transcript|consent)-[0-9a-f-]{36}\.pdf$') and public.mouq_can_edit(auth.uid())
    and (select count(*) from storage.objects o where o.bucket_id = 'mou-quota-docs' and o.name like auth.uid()::text || '/%') < 8
$$;
create function public.mouq_file_in_use(p_name text) returns boolean
language sql stable security definer set search_path to '' as $$
  select exists (select 1 from public.mouq_applications where transcript_path = p_name or consent_path = p_name)
$$;
create policy mouq_docs_student_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'mou-quota-docs' and public.mouq_can_upload(name));
create policy mouq_docs_read on storage.objects for select to authenticated
  using (bucket_id = 'mou-quota-docs' and ((storage.foldername(name))[1] = (select auth.uid())::text or (select public.iv_is_staff())));
create policy mouq_docs_student_delete on storage.objects for delete to authenticated
  using (bucket_id = 'mou-quota-docs' and (storage.foldername(name))[1] = (select auth.uid())::text and not public.mouq_file_in_use(name));

-- ===== สิทธิ์เรียกฟังก์ชัน =====
do $$ declare f record; begin
  for f in select oid::regprocedure sig, proname from pg_proc where pronamespace = 'public'::regnamespace and proname like 'mouq\_%' loop
    execute format('revoke all on function %s from public, anon, authenticated', f.sig);
    if f.proname not in ('mouq_check', 'mouq_current_round', 'mouq_can_edit') then
      execute format('grant execute on function %s to authenticated', f.sig); end if;
  end loop;
end $$;

-- ===== ข้อมูลรอบ มทร.กรุงเทพ 2570 (ประกาศ V2 22 ธ.ค. 2569 · ค่าเทอม V4 27 ธ.ค. 2569) — สร้างแบบปิดรับไว้ก่อน =====
insert into public.mouq_rounds (name, university, academic_year, is_open, closes_at, calendar, links) values (
  'โควตาเครือข่าย MOU มทร.กรุงเทพ ปีการศึกษา 2570', 'มหาวิทยาลัยเทคโนโลยีราชมงคลกรุงเทพ', 2570, false, '2027-02-12 23:59:00+07',
  '[{"d":"5 ม.ค. – 26 ก.พ. 2570","t":"ครูบันทึกรายชื่อและส่งเอกสารในระบบมหาวิทยาลัย"},
    {"d":"8 – 15 มี.ค. 2570","t":"ผู้สมัครตรวจรายชื่อ พิมพ์ใบ Pay-in และจ่ายค่าสมัคร"},
    {"d":"20 มี.ค. 2570","t":"มหาวิทยาลัยพิจารณาคุณสมบัติ (ไม่มีสอบสัมภาษณ์)"},
    {"d":"2 เม.ย. 2570","t":"ประกาศรายชื่อผู้มีสิทธิ์เข้าศึกษา"},
    {"d":"2 – 30 เม.ย. 2570","t":"ขึ้นทะเบียนนักศึกษาใหม่และจ่ายค่าเทอม"}]',
  '{"web":"https://admission.rmutk.ac.th","consent":"https://admission.rmutk.ac.th/?p=18072","announcement":"https://drive.google.com/file/d/1ghlCZFvcfJ9PHycigCzqUQQ2L81AV3Iq/view","fee":"https://drive.google.com/file/d/1G6RHcUkvxTjh56Vb4RCl_TwxKp-XLXx_/view","teacher_system":"https://ascar.rmutk.ac.th/mou/","programs":"https://curriculum.rmutk.ac.th/?p=3727","uni_deadline":"26 ก.พ. 2570"}');

insert into public.mouq_programs (round_id, code, faculty, name, study_type, seats, min_gpax, fee_first, fee_next, req, note, schedule, sort)
select r.id, v.* from public.mouq_rounds r cross join (values
  ('5010110','คณะศิลปศาสตร์','ศศ.บ. (การท่องเที่ยว)','ปกติ',2,2.5,13970,9550,'{}'::jsonb,null,'จ.-ศ. 08.00-17.00 น.',1),
  ('5010210','คณะศิลปศาสตร์','ศศ.บ. (การโรงแรม)','ปกติ',10,2.25,13970,9550,'{"height": {"m": 170, "f": 155}, "weight": {"m": [50, 70], "f": [40, 60]}}'::jsonb,null,'จ.-ศ. 08.00-17.00 น.',2),
  ('5010310','คณะศิลปศาสตร์','ศศ.บ. (ภาษาอังกฤษเพื่อการสื่อสารสากล)','ปกติ',15,2.5,13970,9550,'{"gpa": {"lang": 2.5}}'::jsonb,null,'จ.-ศ. 08.00-17.00 น.',3),
  ('5010510','คณะศิลปศาสตร์','ศศ.บ. (ภาษาญี่ปุ่น)','ปกติ',5,2.75,13970,9550,'{}'::jsonb,null,'จ.-ศ. 08.00-17.00 น.',4),
  ('5010710','คณะศิลปศาสตร์','ศศ.บ. (ภาษาจีนเพื่อการสื่อสาร)','ปกติ',3,2.75,13970,9550,'{}'::jsonb,null,'จ.-ศ. 08.00-17.00 น.',5),
  ('5010910','คณะศิลปศาสตร์','ศศ.บ. (การออกแบบนวัตกรรมผลิตภัณฑ์ภูมิปัญญาไทย)','ปกติ',25,null,13970,9550,'{}'::jsonb,null,'จ.-ศ. 08.00-17.00 น.',6),
  ('5020310','คณะวิทยาศาสตร์และเทคโนโลยี','วท.บ. (เคมี)','ปกติ',5,2,14970,10550,'{"credits": {"math": 6, "sci": 6}}'::jsonb,null,'จ.-ศ. 08.30-16.30 น.',7),
  ('5020710','คณะวิทยาศาสตร์และเทคโนโลยี','ทล.บ. (ออกแบบผลิตภัณฑ์อุตสาหกรรมและดิจิทัลกราฟิก)','ปกติ',10,2,16120,11700,'{}'::jsonb,null,'จ.-ศ. 08.00-18.00 น.',8),
  ('5020810','คณะวิทยาศาสตร์และเทคโนโลยี','ทล.บ. (เทคโนโลยีการถ่ายภาพและภาพยนตร์)','ปกติ',2,2.5,16120,11700,'{}'::jsonb,null,'จ.-ศ. 08.00-17.00 น.',9),
  ('5020910','คณะวิทยาศาสตร์และเทคโนโลยี','ทล.บ. (เทคโนโลยีการพิมพ์ดิจิทัลและออกแบบบรรจุภัณฑ์)','ปกติ',5,2,16120,11700,'{"gpa": {"math": 2, "sci": 2}}'::jsonb,null,'จ.-ศ. 08.00-17.00 น.',10),
  ('5021010','คณะวิทยาศาสตร์และเทคโนโลยี','วท.บ. (วิทยาการคอมพิวเตอร์)','ปกติ',1,3,14970,10550,'{}'::jsonb,null,'จ.-ศ. 08.00-17.00 น.',11),
  ('5021410','คณะวิทยาศาสตร์และเทคโนโลยี','วท.บ. (เทคโนโลยีและการจัดการความปลอดภัยของอาหาร)','ปกติ',5,2.5,16120,11700,'{"gpa": {"math": 2, "sci": 2}}'::jsonb,null,'จ.-ศ. 08.00-17.00 น.',12),
  ('5021710','คณะวิทยาศาสตร์และเทคโนโลยี','วท.บ. (วิทยาศาสตร์เพื่อสุขภาพและความงาม)','ปกติ',1,2.75,14970,10550,'{}'::jsonb,null,'จ.-ศ. 08.00-18.00 น.',13),
  ('5021910','คณะวิทยาศาสตร์และเทคโนโลยี','วท.บ. (เทคโนโลยีพลังงานเพื่อสิ่งแวดล้อม)','ปกติ',5,null,14970,10550,'{}'::jsonb,null,'จ.-ศ. 09.00-16.00 น.',14),
  ('5022010','คณะวิทยาศาสตร์และเทคโนโลยี','วท.บ. (เทคโนโลยีสารสนเทศ)','ปกติ',1,3,14970,10550,'{}'::jsonb,null,'จ.-ศ. 08.00-17.00 น.',15),
  ('5031810','คณะครุศาสตร์อุตสาหกรรม','ค.อ.บ. (วิศวกรรมเครื่องกล)','ปกติ',10,null,16120,11700,'{}'::jsonb,null,'จ.-ศ. 08.00-17.00 น.',16),
  ('5031910','คณะครุศาสตร์อุตสาหกรรม','ค.อ.บ. (วิศวกรรมอุตสาหการ)','ปกติ',20,null,16120,11700,'{}'::jsonb,null,'จ.-ศ. 08.00-17.00 น.',17),
  ('5032010','คณะครุศาสตร์อุตสาหกรรม','อส.บ. (เทคโนโลยีวิศวกรรมอุตสาหการสมัยใหม่) วิชาเอกวิศวกรรมการผลิต','ปกติ',5,null,16120,11700,'{}'::jsonb,null,'จ.-ศ. 08.00-17.00 น.',18),
  ('5032020','คณะครุศาสตร์อุตสาหกรรม','อส.บ. (เทคโนโลยีวิศวกรรมอุตสาหการสมัยใหม่) วิชาเอกเทคโนโลยีโลหการและนวัตกรรมวัสดุ','ปกติ',5,null,16120,11700,'{}'::jsonb,null,'จ.-ศ. 08.00-17.00 น.',19),
  ('5032030','คณะครุศาสตร์อุตสาหกรรม','อส.บ. (เทคโนโลยีวิศวกรรมอุตสาหการสมัยใหม่) วิชาเอกวิศวกรรมเครื่องกลและพลังงาน','ปกติ',5,null,16120,11700,'{}'::jsonb,null,'จ.-ศ. 08.00-17.00 น.',20),
  ('5040110','คณะวิศวกรรมศาสตร์','วศ.บ. (วิศวกรรมโยธา)','ปกติ',2,3.25,16120,11700,'{"gpa": {"sci": 2.75}, "plan_sci": true}'::jsonb,null,'จ.-ศ. 08.00-17.00 น.',21),
  ('5040210','คณะวิศวกรรมศาสตร์','วศ.บ. (วิศวกรรมไฟฟ้า)','ปกติ',2,3,16120,11700,'{"gpa": {"math": 3, "sci": 3}, "plan_sci": true}'::jsonb,null,'จ.-ศ. 09.00-16.00 น.',22),
  ('5040213','คณะวิศวกรรมศาสตร์','วศ.บ. (วิศวกรรมไฟฟ้า) ห้องพิเศษ','ปกติ (ห้องพิเศษ)',2,3,21120,16700,'{"gpa": {"math": 3, "sci": 3}, "plan_sci": true}'::jsonb,null,'จ.-ศ. 09.00-16.00 น.',23),
  ('5040310','คณะวิศวกรรมศาสตร์','วศ.บ. (วิศวกรรมเครื่องกล)','ปกติ',2,2.75,16120,11700,'{"credits": {"math": 12, "sci": 6, "lang": 3}, "gpa": {"math": 2.5, "sci": 2.5, "lang": 2}, "plan_sci": true}'::jsonb,null,'จ.-ศ. 08.00-17.00 น.',24),
  ('5040410','คณะวิศวกรรมศาสตร์','วศ.บ. (วิศวกรรมอุตสาหการ) วิชาเอกวิศวกรรมอุตสาหการ','ปกติ',2,2.75,16120,11700,'{}'::jsonb,null,'จ.-ศ. 08.00-18.00 น.',25),
  ('5040413','คณะวิศวกรรมศาสตร์','วศ.บ. (วิศวกรรมอุตสาหการ) วิชาเอกวิศวกรรมอุตสาหการ ห้องพิเศษ','ปกติ (ห้องพิเศษ)',2,2.25,21120,16700,'{}'::jsonb,null,'จ.-ศ. 08.00-18.00 น.',26),
  ('5040420','คณะวิศวกรรมศาสตร์','วศ.บ. (วิศวกรรมอุตสาหการ) วิชาเอกวิศวกรรมการผลิตความแม่นยำสูง','ปกติ',2,2.75,16120,11700,'{}'::jsonb,null,'จ.-ศ. 08.00-18.00 น.',27),
  ('5040610','คณะวิศวกรรมศาสตร์','วศ.บ. (วิศวกรรมอิเล็กทรอนิกส์และโทรคมนาคม)','ปกติ',2,2.75,16120,11700,'{"credits": {"math": 14, "sci": 22}, "gpa": {"math": 2.75, "sci": 2.75}, "plan_sci": true}'::jsonb,null,'จ.-ศ. 08.00-17.00 น.',28),
  ('5040810','คณะวิศวกรรมศาสตร์','วศ.บ. (วิศวกรรมเคมี)','ปกติ',2,2.5,16120,11700,'{"plan_sci": true}'::jsonb,null,'จ.-ศ. 08.00-17.00 น.',29),
  ('5041110','คณะวิศวกรรมศาสตร์','วศ.บ. (วิศวกรรมสำรวจ)','ปกติ',2,3,16120,11700,'{"plan_sci": true}'::jsonb,null,'จ.-ศ. 08.00-17.00 น.',30),
  ('5041310','คณะวิศวกรรมศาสตร์','วศ.บ. (วิศวกรรมอัตโนมัติและหุ่นยนต์)','ปกติ',2,3,16120,11700,'{"credits": {"math": 15, "sci": 10}, "gpa": {"math": 2, "sci": 2}, "plan_sci": true}'::jsonb,'ถ้าไม่ได้เรียนสายวิทย์-คณิต ต้องเรียนวิทย์และคณิตรวมกันไม่น้อยกว่า 20 หน่วยกิต','จ.-ศ. 08.00-17.00 น.',31),
  ('5050210','คณะบริหารธุรกิจ','บธ.บ. (การตลาด) กลุ่มวิชาการบริหารการตลาด','ปกติ',5,2,13920,9500,'{}'::jsonb,null,'จ.-ศ. 08.00-17.00 น.',32),
  ('5050212','คณะบริหารธุรกิจ','บธ.บ. (การตลาด) กลุ่มวิชาการบริหารการตลาด ภาคพิเศษ','พิเศษ',10,null,18920,14500,'{}'::jsonb,null,'จ.-ศ. 13.00-19.00 น.',33),
  ('5050220','คณะบริหารธุรกิจ','บธ.บ. (การตลาด) กลุ่มวิชาการตลาดระหว่างประเทศและโลจิสติกส์','ปกติ',10,2,13920,9500,'{}'::jsonb,null,'จ.-ศ. 08.00-17.00 น.',34),
  ('5050222','คณะบริหารธุรกิจ','บธ.บ. (การตลาด) กลุ่มวิชาการตลาดระหว่างประเทศและโลจิสติกส์ ภาคพิเศษ','พิเศษ',20,null,18920,14500,'{}'::jsonb,null,'จ.-ศ. 08.00-17.00 น.',35),
  ('5050310','คณะบริหารธุรกิจ','บธ.บ. (การจัดการธุรกิจสมัยใหม่) กลุ่มวิชาการจัดการทั่วไป','ปกติ',2,2,13920,9500,'{}'::jsonb,null,'จ.-ศ. 08.00-17.00 น.',36),
  ('5050320','คณะบริหารธุรกิจ','บธ.บ. (การจัดการธุรกิจสมัยใหม่) กลุ่มวิชาการจัดการทรัพยากรมนุษย์','ปกติ',2,2,13920,9500,'{}'::jsonb,null,'จ.-ศ. 08.00-17.00 น.',37),
  ('5050410','คณะบริหารธุรกิจ','บช.บ. (การบัญชี)','ปกติ',2,3,13920,9500,'{}'::jsonb,null,'จ.-ศ. 08.00-17.00 น.',38),
  ('5050510','คณะบริหารธุรกิจ','บธ.บ. (นวัตกรรมระบบสารสนเทศ)','ปกติ',5,2,15420,11000,'{}'::jsonb,null,'จ.-ศ. 08.00-17.00 น.',39),
  ('5050610','คณะบริหารธุรกิจ','บธ.บ. (การเงินและนวัตกรรมทางการเงิน)','ปกติ',3,2.5,13920,9500,'{}'::jsonb,null,'จ.-ศ. 09.00-16.00 น.',40),
  ('5050710','คณะบริหารธุรกิจ','บธ.บ. (การสื่อสารธุรกิจระหว่างประเทศ)','ปกติ',1,2.75,13920,9500,'{}'::jsonb,null,'จ.-ศ. 09.00-16.00 น.',41),
  ('5050910','คณะบริหารธุรกิจ','บธ.บ. (การประเมินราคาทรัพย์สิน)','ปกติ',10,null,13920,9500,'{}'::jsonb,null,'จ.-ศ. 08.00-17.00 น.',42),
  ('5051020','คณะบริหารธุรกิจ','ทล.บ. (เทคโนโลยีสารสนเทศและธุรกิจดิจิทัล)','ปกติ',5,2.5,15420,11000,'{}'::jsonb,null,'จ.-ศ. 08.00-17.00 น.',43),
  ('5051022','คณะบริหารธุรกิจ','ทล.บ. (เทคโนโลยีสารสนเทศและธุรกิจดิจิทัล) ภาคพิเศษ','พิเศษ',5,2.5,20420,16000,'{}'::jsonb,null,'จ.-ศ. 08.00-17.00 น.',44),
  ('5051110','คณะบริหารธุรกิจ','บธ.บ. (ธุรกิจการบิน)','ปกติ',5,2,26920,22500,'{}'::jsonb,null,'จ.-ศ. 08.00-17.00 น.',45),
  ('5051210','คณะบริหารธุรกิจ','บธ.บ. (ดิจิทัลสตาร์ตอัป)','ปกติ',5,2.5,13920,9500,'{}'::jsonb,null,'จ.-ศ. 08.00-17.00 น.',46),
  ('5060210','คณะเทคโนโลยีคหกรรมศาสตร์','คศ.บ. (อาหารและโภชนาการ)','ปกติ',10,2,14970,10550,'{"height": {"m": 150, "f": 140}}'::jsonb,null,'จ.-ศ. 08.00-19.00 น.',47),
  ('5060310','คณะเทคโนโลยีคหกรรมศาสตร์','ศษ.บ. (คหกรรมศาสตร์ศึกษา)','ปกติ',30,2,14970,10550,'{}'::jsonb,null,'จ.-ศ. 08.00-19.00 น.',48),
  ('5060610','คณะเทคโนโลยีคหกรรมศาสตร์','วท.บ. (เทคโนโลยีอาหารและนวัตกรรม)','ปกติ',30,2,14970,10550,'{}'::jsonb,null,'จ.-ศ. 08.00-17.00 น.',49),
  ('5060810','คณะเทคโนโลยีคหกรรมศาสตร์','คศ.บ. (เทคโนโลยีเสื้อผ้าและแพตเทิร์น)','ปกติ',25,2,14970,10550,'{"height": {"m": 165, "f": 155}}'::jsonb,null,'จ.-ศ. 08.00-17.00 น.',50),
  ('5060910','คณะเทคโนโลยีคหกรรมศาสตร์','ศป.บ. (การออกแบบแฟชั่น)','ปกติ',30,2,14970,10550,'{}'::jsonb,null,'จ.-ศ. 08.00-17.00 น.',51),
  ('5061010','คณะเทคโนโลยีคหกรรมศาสตร์','คศ.บ. (ธุรกิจอาหาร)','ปกติ',20,2,14970,10550,'{}'::jsonb,null,'จ.-ศ. 08.00-18.00 น.',52),
  ('5061210','คณะเทคโนโลยีคหกรรมศาสตร์','วท.บ. (อาหารและการพัฒนาผลิตภัณฑ์)','ปกติ',30,2,14970,10550,'{}'::jsonb,null,'จ.-ศ. 08.00-17.00 น.',53),
  ('5061310','คณะเทคโนโลยีคหกรรมศาสตร์','คศ.บ. (คหกรรมศาสตร์)','ปกติ',20,2,14970,10550,'{}'::jsonb,null,'จ.-ศ. 08.00-17.00 น.',54),
  ('5061313','คณะเทคโนโลยีคหกรรมศาสตร์','คศ.บ. (คหกรรมศาสตร์) ห้องพิเศษ','ปกติ (ห้องพิเศษ)',40,2,19970,15550,'{}'::jsonb,null,'จ.-ศ. 08.00-17.00 น.',55),
  ('5072010','คณะอุตสาหกรรมสิ่งทอ','ทล.บ. (ออกแบบสิ่งทอและแฟชั่น)','ปกติ',5,2,16120,11700,'{}'::jsonb,null,'จ.-ศ. 08.00-17.00 น.',56),
  ('5072210','คณะอุตสาหกรรมสิ่งทอ','บธ.บ. (ผู้ประกอบการธุรกิจแฟชั่น)','ปกติ',15,null,16120,11700,'{}'::jsonb,null,'จ.-ศ. 08.00-17.00 น.',57),
  ('5072212','คณะอุตสาหกรรมสิ่งทอ','บธ.บ. (ผู้ประกอบการธุรกิจแฟชั่น) ภาคพิเศษ','พิเศษ',10,null,29150,27000,'{}'::jsonb,null,'จ.-ศ. 17.00-22.00 น. หรือออนไลน์',58),
  ('5080310','วิทยาลัยนานาชาติ','บธ.บ. (การจัดการธุรกิจระหว่างประเทศ)','นานาชาติ',5,2.5,50770,40300,'{"credits": {"math": 3, "sci": 3, "soc": 3, "lang": 12}, "gpa": {"math": 2, "sci": 2, "soc": 2, "lang": 2}}'::jsonb,null,'จ.-ศ. 08.00-17.00 น.',59),
  ('5080410','วิทยาลัยนานาชาติ','บธ.บ. (การจัดการการท่องเที่ยวและบริการนานาชาติ)','นานาชาติ',5,2.5,50770,40300,'{"credits": {"math": 3, "sci": 3, "soc": 3, "lang": 12}, "gpa": {"math": 2, "sci": 2, "soc": 2, "lang": 2}}'::jsonb,'ต้องมีผลภาษาอังกฤษอย่างใดอย่างหนึ่ง: TOEFL iBT 64, IELTS 5.0, CU-TEP 60 หรือ TOEIC 600 ถ้าไม่มีต้องสอบวัดระดับของวิทยาลัยให้ได้ 70% หรือเรียนปรับพื้นฐานภาษาอังกฤษ','จ.-ศ. 08.00-17.00 น.',60),
  ('5080510','วิทยาลัยนานาชาติ','บธ.บ. (การบัญชีและเทคโนโลยีสารสนเทศ)','นานาชาติ',5,2.5,50770,40300,'{"credits": {"math": 3, "sci": 3, "soc": 3, "lang": 12}, "gpa": {"math": 2, "sci": 2, "soc": 2, "lang": 2}}'::jsonb,null,'จ.-ศ. 08.00-17.00 น.',61),
  ('5080710','วิทยาลัยนานาชาติ','วท.บ. (ปัญญาประดิษฐ์เพื่อธุรกิจ)','นานาชาติ',5,2.5,58100,48600,'{}'::jsonb,'ต้องมีผลภาษาอังกฤษตามประกาศของวิทยาลัยนานาชาติ','จ.-ศ. 08.00-17.00 น.',62),
  ('5240410','สถาบันวิทยาศาสตร์ นวัตกรรม และวัฒนธรรม','ศศ.บ. (การศึกษาด้านสังคมและการจัดการ)','นานาชาติ',10,null,40250,37250,'{}'::jsonb,'ต้องมีผลภาษาอังกฤษอย่างใดอย่างหนึ่ง: TOEFL iBT 70, IELTS 5.0, CU-TEP 60 หรือ TOEIC 600 ถ้าไม่มีต้องสอบวัดระดับของสถาบันให้ได้ 70 คะแนน หรือเรียนหลักสูตรภาษาอังกฤษแบบเข้มข้น','จ.-ศ. 08.00-17.00 น.',63),
  ('5240110','สถาบันวิทยาศาสตร์ นวัตกรรม และวัฒนธรรม','ศศ.บ. (พุทธศาสนาในโลก)','นานาชาติ',10,null,55750,44750,'{}'::jsonb,null,'จ.-ศ. 08.00-17.00 น.',64),
  ('5240610','สถาบันวิทยาศาสตร์ นวัตกรรม และวัฒนธรรม','ดศ.บ. (ดุริยางคศาสตร์)','นานาชาติ',10,null,69500,58500,'{}'::jsonb,null,'จ.-ศ. 08.00-17.00 น.',65)
) v(code, faculty, name, study_type, seats, min_gpax, fee_first, fee_next, req, note, schedule, sort)
where r.university = 'มหาวิทยาลัยเทคโนโลยีราชมงคลกรุงเทพ' and r.academic_year = 2570;
