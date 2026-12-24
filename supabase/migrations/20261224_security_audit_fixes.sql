-- ตรวจช่องโหว่ทั้งระบบ 21 ธ.ค. 2569 — รันจริง 24 ธ.ค. 2569 (migration security_audit_2026_12_21_fixes)
-- รันเป็นก้อนเดียว (มี begin/commit ในตัว)

begin;

-- 1) รายงานทุนประจำปี: เดิมครูทุกบัญชี (รวมบัญชีกลุ่มสาระ) ดูรายชื่อผู้ได้ทุนได้
create or replace function public.scholarship_annual_summary()
 returns json
 language plpgsql
 security definer
 set search_path to 'public'
as $function$
declare
  v_result json;
begin
  if not public.iv_is_staff() then
    raise exception 'ไม่มีสิทธิ์เข้าถึงรายงานนี้' using errcode = '42501';
  end if;

  select json_build_object(
    'summary', (
      select coalesce(json_agg(t), '[]'::json) from (
        select academic_year, scholarship_id, scholarship_name, provider,
               amount_per_grant, class_level, awarded_count, total_amount
        from public.v_scholarship_annual_summary
        order by academic_year desc, scholarship_name
      ) t
    ),
    'awards', (
      select coalesce(json_agg(t), '[]'::json) from (
        select application_id, scholarship_id, academic_year, scholarship_name, provider,
               amount_per_grant, profile_id, display_name, student_id, class_room, class_level,
               awarded_at
        from public.v_scholarship_awards
        order by awarded_at desc
      ) t
    )
  ) into v_result;

  return v_result;
end;
$function$;
revoke execute on function public.scholarship_annual_summary() from public, anon;
grant execute on function public.scholarship_annual_summary() to authenticated;

-- 2) ใบสมัครโควตา: เดิมนักเรียนตั้งสถานะ "ผ่าน" / อันดับ / ตัดสิทธิ์ ให้ตัวเองได้
create or replace function public.quota_applications_student_guard()
 returns trigger
 language plpgsql
 security definer
 set search_path to 'public'
as $function$
begin
  if auth.uid() is null or public.is_scholarship_officer() then
    return new;
  end if;
  if tg_op = 'INSERT' then
    new.status := 'submitted';
    new.rank := null;
    new.disqualified := false;
    new.disqualified_reason := null;
    new.is_manual := false;
    return new;
  end if;
  -- นักเรียนแก้ได้แค่ข้อมูลที่ตัวเองกรอก และยกเลิกใบสมัครได้
  if new.status is distinct from old.status and new.status <> 'withdrawn' then
    raise exception 'นักเรียนเปลี่ยนสถานะใบสมัครเองไม่ได้ ยกเลิกได้อย่างเดียว' using errcode = '42501';
  end if;
  if (new.rank, new.disqualified, new.disqualified_reason, new.is_manual, new.quota_id, new.profile_id)
     is distinct from
     (old.rank, old.disqualified, old.disqualified_reason, old.is_manual, old.quota_id, old.profile_id) then
    raise exception 'แก้ข้อมูลส่วนที่ครูเป็นคนกำหนดไม่ได้' using errcode = '42501';
  end if;
  return new;
end;
$function$;
revoke execute on function public.quota_applications_student_guard() from public, anon, authenticated;
drop trigger if exists trg_quota_applications_student_guard on public.quota_applications;
create trigger trg_quota_applications_student_guard
  before insert or update on public.quota_applications
  for each row execute function public.quota_applications_student_guard();

-- 3) สมัครช้างเผือก: เดิมนักเรียนตั้งสถานะ "ตรวจแล้ว" และเขียนบันทึกจากครูเองได้
create or replace function public.chang_phueak_student_guard()
 returns trigger
 language plpgsql
 security definer
 set search_path to 'public'
as $function$
begin
  if auth.uid() is null or public.is_scholarship_officer() then
    return new;
  end if;
  if tg_op = 'INSERT' then
    new.status := 'submitted';
    new.teacher_note := null;
  else
    new.status := old.status;
    new.teacher_note := old.teacher_note;
    new.profile_id := old.profile_id;
  end if;
  return new;
end;
$function$;
revoke execute on function public.chang_phueak_student_guard() from public, anon, authenticated;
drop trigger if exists trg_chang_phueak_student_guard on public.chang_phueak_applications;
create trigger trg_chang_phueak_student_guard
  before insert or update on public.chang_phueak_applications
  for each row execute function public.chang_phueak_student_guard();

-- 4) ขอหนังสือฝึกงาน: เดิมนักเรียนส่งคำขอพร้อมสถานะ "พร้อมรับ" และใส่ชื่อครูผู้ดำเนินการเองได้
create or replace function public.work_permit_student_guard()
 returns trigger
 language plpgsql
 security definer
 set search_path to 'public'
as $function$
begin
  if auth.uid() is null or public.iv_is_staff() then
    return new;
  end if;
  new.status := 'submitted';
  new.processed_by := null;
  return new;
end;
$function$;
revoke execute on function public.work_permit_student_guard() from public, anon, authenticated;
drop trigger if exists trg_work_permit_student_guard on public.work_permit_requests;
create trigger trg_work_permit_student_guard
  before insert on public.work_permit_requests
  for each row execute function public.work_permit_student_guard();

-- 5) รอบแบบสำรวจ: เดิมบัญชีกลุ่มสาระสร้าง/เปิด-ปิดรอบได้ → เหลือเฉพาะครูแนะแนวและแอดมิน
alter policy "staff create rounds" on public.survey_rounds
  with check ((select public.iv_is_staff()) and created_by = (select auth.uid()));
alter policy "staff update rounds" on public.survey_rounds
  using ((select public.iv_is_staff()));

-- 6) view ส่งออก TCAS ตั้ง security_invoker ตามกติกา (งานค้าง)
alter view awards.export_course  set (security_invoker = true);
alter view awards.export_prize   set (security_invoker = true);
alter view awards.export_project set (security_invoker = true);
alter view awards.export_activity set (security_invoker = true);

commit;
