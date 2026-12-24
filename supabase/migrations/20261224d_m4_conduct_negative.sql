-- คะแนนความประพฤติติดลบ สมัครไม่ได้ (0 ยังสมัครได้)
-- ครูแก้คะแนนเป็นค่าติดลบได้ ระบบจะไม่นำคนนั้นไปคัดเลือก
alter table public.m4_applications drop constraint m4_applications_conduct_check;
alter table public.m4_applications add constraint m4_applications_conduct_check check (conduct between -999 and 50);

create or replace function public.m4_my_form() returns json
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
      and o.disqualified_reason is null and o.conduct >= 0 and (r.conduct_min is null or o.conduct >= r.conduct_min)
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

create or replace function public.m4_submit(p_round uuid, p_gpa numeric, p_conduct int, p_choice1 text, p_choice2 text) returns void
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
  if v_con < 0 then raise exception 'คะแนนความประพฤติติดลบ สมัครไม่ได้'; end if;
  if v_con is null or v_con > 50 then raise exception 'กรอกคะแนนความประพฤติ ไม่เกิน 50'; end if;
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

create or replace function public.m4_save_result(p_round uuid, p_rev int, p_results jsonb) returns void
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
        or (a.result_plan is not null and (a.disqualified_reason is not null or a.gpa < p.min_gpa or a.conduct < 0 or (r.conduct_min is not null and a.conduct < r.conduct_min)))
        or (a.result_kind = 'c1' and a.result_plan <> a.choice1)
        or (a.result_kind = 'c2' and a.result_plan is distinct from a.choice2)))
    or exists (select 1 from public.m4_plans p where p.round_id = p_round
      and (select count(*) from public.m4_applications a where a.round_id = p_round and a.result_plan = p.code) > p.seats) then
    raise exception 'ผลไม่ตรงกับกติกา ยังไม่ได้บันทึก'; end if;
  update public.m4_rounds set result_saved_at = now(), result_saved_by = auth.uid() where id = p_round;
end $$;
