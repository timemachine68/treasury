-- ประวัติการแก้ไขระบบคัดเลือก ม.4 (บันทึกด้วย trigger เพิ่ม/แก้/ลบผ่านหน้าเว็บไม่ได้)
create table public.m4_audit (
  id bigint generated always as identity primary key,
  round_id uuid not null,
  app_id uuid,
  subject text,
  actor uuid,
  actor_name text,
  action text not null,
  detail jsonb not null default '{}',
  at timestamptz not null default clock_timestamp()
);
create index m4_audit_round on public.m4_audit (round_id, id desc);
alter table public.m4_audit enable row level security;
revoke all on public.m4_audit from anon, authenticated;
grant select on public.m4_audit to authenticated;
create policy m4_audit_staff on public.m4_audit for select to authenticated using ((select public.iv_is_staff()));

create function public.m4_log(p_round uuid, p_app uuid, p_subject text, p_action text, p_detail jsonb) returns void
language sql security definer set search_path to 'public' as $$
  insert into public.m4_audit (round_id, app_id, subject, actor, actor_name, action, detail)
  values (p_round, p_app, p_subject, auth.uid(), (select display_name from public.profiles where id = auth.uid()), p_action, coalesce(p_detail, '{}'))
$$;

create function public.m4_audit_app() returns trigger
language plpgsql security definer set search_path to 'public' as $$
declare a public.m4_applications; who text; d jsonb := '{}';
begin
  if tg_op = 'DELETE' then a := old; else a := new; end if;
  select concat_ws(' ', display_name, '(' || student_id || ')') into who from public.profiles where id = a.profile_id;
  if tg_op = 'INSERT' then
    d := jsonb_build_object('gpa', a.gpa, 'conduct', a.conduct, 'c1', a.choice1, 'c2', a.choice2);
    perform public.m4_log(a.round_id, a.id, who, 'submit', d);
  elsif tg_op = 'DELETE' then
    d := jsonb_build_object('gpa', a.gpa, 'conduct', a.conduct, 'c1', a.choice1, 'c2', a.choice2);
    perform public.m4_log(a.round_id, a.id, who, 'withdraw', d);
  else
    if old.gpa is distinct from new.gpa then d := d || jsonb_build_object('gpa', jsonb_build_array(old.gpa, new.gpa)); end if;
    if old.conduct is distinct from new.conduct then d := d || jsonb_build_object('conduct', jsonb_build_array(old.conduct, new.conduct)); end if;
    if old.choice1 is distinct from new.choice1 then d := d || jsonb_build_object('c1', jsonb_build_array(old.choice1, new.choice1)); end if;
    if old.choice2 is distinct from new.choice2 then d := d || jsonb_build_object('c2', jsonb_build_array(old.choice2, new.choice2)); end if;
    if (old.verified_at is null) <> (new.verified_at is null) then d := d || jsonb_build_object('verified', new.verified_at is not null); end if;
    if old.disqualified_reason is distinct from new.disqualified_reason then d := d || jsonb_build_object('dq', jsonb_build_array(old.disqualified_reason, new.disqualified_reason)); end if;
    if d <> '{}' then perform public.m4_log(new.round_id, new.id, who, 'edit', d); end if;
  end if;
  return null;
end $$;
create trigger m4_audit_app after insert or update or delete on public.m4_applications for each row execute function public.m4_audit_app();

create function public.m4_audit_round() returns trigger
language plpgsql security definer set search_path to 'public' as $$
declare k text; names text;
begin
  if tg_op = 'INSERT' then perform public.m4_log(new.id, null, null, 'round_new', jsonb_build_object('name', new.name)); return null; end if;
  if old.is_open <> new.is_open then perform public.m4_log(new.id, null, null, case when new.is_open then 'open' else 'close' end, null); end if;
  if old.name is distinct from new.name then perform public.m4_log(new.id, null, null, 'round_name', jsonb_build_object('v', jsonb_build_array(old.name, new.name))); end if;
  if old.conduct_min is distinct from new.conduct_min then perform public.m4_log(new.id, null, null, 'conduct_min', jsonb_build_object('v', jsonb_build_array(old.conduct_min, new.conduct_min))); end if;
  if old.decisions is distinct from new.decisions then
    -- กุญแจของกรณีเกรดเท่ากัน: รอบ|แผน|เกรดคูณ100|จำนวนที่นั่ง|รหัสใบสมัคร...
    for k in select key from jsonb_each(new.decisions) e where old.decisions -> e.key is distinct from e.value loop
      select string_agg(p.display_name, ', ' order by p.display_name) into names
        from jsonb_array_elements_text(new.decisions -> k) i join public.m4_applications a on a.id::text = i join public.profiles p on p.id = a.profile_id;
      perform public.m4_log(new.id, null, null, 'tie', jsonb_build_object('round', split_part(k, '|', 1), 'plan', split_part(k, '|', 2),
        'gpa', round(nullif(split_part(k, '|', 3), '')::numeric / 100, 2), 'names', names));
    end loop;
  end if;
  if old.draw_no <> new.draw_no then perform public.m4_log(new.id, null, null, 'redraw', jsonb_build_object('no', new.draw_no)); end if;
  if old.result_saved_at is distinct from new.result_saved_at and new.result_saved_at is not null then perform public.m4_log(new.id, null, null, 'save', null); end if;
  if (old.announced_at is null) <> (new.announced_at is null) then perform public.m4_log(new.id, null, null, case when new.announced_at is null then 'unannounce' else 'announce' end, null); end if;
  return null;
end $$;
create trigger m4_audit_round after insert or update on public.m4_rounds for each row execute function public.m4_audit_round();

create function public.m4_audit_plan() returns trigger
language plpgsql security definer set search_path to 'public' as $$
begin
  if old.seats <> new.seats or old.min_gpa <> new.min_gpa then
    perform public.m4_log(new.round_id, null, new.name, 'plan', jsonb_build_object('seats', jsonb_build_array(old.seats, new.seats), 'min_gpa', jsonb_build_array(old.min_gpa, new.min_gpa)));
  end if;
  return null;
end $$;
create trigger m4_audit_plan after update on public.m4_plans for each row execute function public.m4_audit_plan();

revoke execute on function public.m4_log(uuid, uuid, text, text, jsonb), public.m4_audit_app(), public.m4_audit_round(), public.m4_audit_plan() from public, anon, authenticated;
