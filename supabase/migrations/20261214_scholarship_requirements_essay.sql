-- 20261214_scholarship_requirements_essay
-- คุณสมบัติเพิ่มเติมของทุน (เพศ / เรียงความ / มหาวิทยาลัยที่จะเรียนต่อ / ข้อยืนยัน)
-- + ครูตัดสิทธิ์เองได้ (เช่น ตรวจพบใช้ AI) และคำนวณคะแนนใหม่ไม่ล้างการตัดสิทธิ์
-- + ปิดช่องโหว่: นักเรียนแก้สถานะ/ผลตัดสิทธิ์ของใบสมัครตัวเองผ่าน API ได้

-- 1) คอลัมน์เก็บเหตุผลที่ครูตัดสิทธิ์เอง
alter table public.applications add column if not exists officer_disqualified_reason text;

-- 2) ตรวจคุณสมบัติเพิ่มเติมจาก eligibility_rules (ใช้ทั้งตอนสมัครและตอนคำนวณคะแนน)
--    คีย์ที่รองรับ: allowed_levels[], gender ('female'|'male'), require_essay, essay_min_chars,
--                 require_target_university, declarations[]
create or replace function public.scholarship_requirement_issue(
  p_rules jsonb, p_profile uuid, p_statement text, p_attachments text[], p_self jsonb)
returns text
language plpgsql stable security definer
set search_path to 'public'
as $$
declare
  v_name text; v_room text; v_grade text; v_levels text[];
  v_min int;
begin
  p_rules := coalesce(p_rules, '{}'::jsonb);
  p_self  := coalesce(p_self, '{}'::jsonb);
  select p.display_name, p.class_room into v_name, v_room from public.profiles p where p.id = p_profile;

  if jsonb_typeof(p_rules->'allowed_levels') = 'array' and jsonb_array_length(p_rules->'allowed_levels') > 0 then
    v_levels := array(select jsonb_array_elements_text(p_rules->'allowed_levels'));
    v_grade := public.grade_of(v_room);
    if v_grade is null then return 'ไม่มีข้อมูลห้องเรียนในระบบ กรุณาติดต่อครูแนะแนว'; end if;
    if not (v_grade = any(v_levels)) then
      return format('ทุนนี้รับเฉพาะนักเรียนชั้น %s', array_to_string(v_levels, ', '));
    end if;
  end if;

  if p_rules->>'gender' = 'female'
     and coalesce(v_name, '') !~ '^\s*(เด็กหญิง|นางสาว|นาง|ด\.ญ\.|น\.ส\.)' then
    return 'ทุนนี้รับเฉพาะนักเรียนหญิง';
  elsif p_rules->>'gender' = 'male'
     and coalesce(v_name, '') !~ '^\s*(เด็กชาย|นาย|ด\.ช\.)' then
    return 'ทุนนี้รับเฉพาะนักเรียนชาย';
  end if;

  if coalesce((p_rules->>'require_target_university')::boolean, false)
     and nullif(btrim(p_self->>'target_university'), '') is null then
    return 'ยังไม่ได้ระบุมหาวิทยาลัยที่จะศึกษาต่อ';
  end if;

  if coalesce((p_rules->>'require_essay')::boolean, false) then
    v_min := coalesce((p_rules->>'essay_min_chars')::int, 0);
    if coalesce(cardinality(p_attachments), 0) = 0
       and char_length(btrim(coalesce(p_statement, ''))) < greatest(v_min, 1) then
      return case when v_min > 0
        then format('ยังไม่ได้ส่งเรียงความ (พิมพ์อย่างน้อย %s ตัวอักษร หรือแนบรูปเรียงความที่เขียนด้วยลายมือ)', v_min)
        else 'ยังไม่ได้ส่งเรียงความ' end;
    end if;
  end if;

  if jsonb_typeof(p_rules->'declarations') = 'array' and jsonb_array_length(p_rules->'declarations') > 0
     and not (case when jsonb_typeof(p_self->'declarations') = 'array' then p_self->'declarations' else '[]'::jsonb end
              @> (p_rules->'declarations')) then
    return 'ยังไม่ได้ติ๊กยืนยันคุณสมบัติให้ครบทุกข้อ';
  end if;

  return null;
end $$;
revoke all on function public.scholarship_requirement_issue(jsonb, uuid, text, text[], jsonb) from public, anon, authenticated;

-- 3) check_eligibility: ครูตัดสิทธิ์เอง > เกณฑ์เดิม > คุณสมบัติเพิ่มเติม
create or replace function public.check_eligibility(p_application_id uuid)
returns text
language plpgsql stable security definer
set search_path to 'public'
as $$
declare
  app public.applications%rowtype;
  sch public.scholarships%rowtype;
  vp public.vulnerable_profiles%rowtype;
  v_grade text; rules jsonb; v_levels text[];
  v_gpa numeric; v_gpa_src text;
begin
  select * into app from public.applications where id = p_application_id;
  if not found then return 'ไม่พบใบสมัคร'; end if;
  if nullif(btrim(app.officer_disqualified_reason), '') is not null then
    return app.officer_disqualified_reason;
  end if;
  select * into sch from public.scholarships where id = app.scholarship_id;
  rules := coalesce(sch.eligibility_rules, '{}'::jsonb);

  select * into vp from public.vulnerable_profiles
   where profile_id = app.profile_id and academic_year = sch.academic_year;
  select public.grade_of(p.class_room) into v_grade
    from public.profiles p where p.id = app.profile_id;

  if rules ? 'min_gpa' then
    select r.value, r.source into v_gpa, v_gpa_src
      from public.resolve_raw_value(app.profile_id, 'gpa', app.self_reported, sch.academic_year) r;
    if v_gpa is null then
      return 'ยังไม่ได้กรอกเกรดเฉลี่ยในใบสมัคร';
    elsif v_gpa < (rules->>'min_gpa')::numeric then
      return format('GPA %s ต่ำกว่าเกณฑ์ขั้นต่ำ %s', v_gpa, rules->>'min_gpa');
    end if;
  end if;

  if rules ? 'max_income' then
    if vp.household_income_monthly is not null
       and vp.household_income_monthly > (rules->>'max_income')::numeric then
      return format('รายได้ครัวเรือน %s เกินเกณฑ์ %s', vp.household_income_monthly, rules->>'max_income');
    end if;
  end if;

  if rules ? 'allowed_levels' then
    select array(select jsonb_array_elements_text(rules->'allowed_levels')) into v_levels;
    if array_length(v_levels, 1) is not null then
      if v_grade is null then return 'ไม่มีข้อมูลห้องเรียนในระบบ';
      elsif not (v_grade = any(v_levels)) then
        return format('ระดับชั้น %s ไม่อยู่ในเกณฑ์ที่กำหนด', v_grade);
      end if;
    end if;
  end if;

  return public.scholarship_requirement_issue(rules, app.profile_id, app.student_statement,
                                              app.attachment_paths, app.self_reported);
end $$;

-- 4) ด่านฐานข้อมูลสำหรับนักเรียน (ครูแนะแนว/admin ผ่านได้ตามเดิม)
create or replace function public.applications_student_guard()
returns trigger
language plpgsql security definer
set search_path to 'public'
as $$
declare
  sch public.scholarships%rowtype;
  v_issue text; p text;
begin
  if public.is_scholarship_officer() then return new; end if;

  if tg_op = 'UPDATE' then
    if (new.status, new.disqualified, new.disqualified_reason, new.teacher_verified, new.verified_by,
        new.verified_at, new.is_external_award, new.award_note, new.scholarship_id, new.profile_id,
        new.submitted_at, new.officer_disqualified_reason)
       is distinct from
       (old.status, old.disqualified, old.disqualified_reason, old.teacher_verified, old.verified_by,
        old.verified_at, old.is_external_award, old.award_note, old.scholarship_id, old.profile_id,
        old.submitted_at, old.officer_disqualified_reason) then
      raise exception 'นักเรียนแก้สถานะหรือผลการพิจารณาเองไม่ได้' using errcode = '42501';
    end if;
    if old.status <> 'submitted' then
      raise exception 'ใบสมัครนี้อยู่ระหว่างพิจารณาแล้ว แก้ไขไม่ได้' using errcode = '42501';
    end if;
  else
    new.status := 'submitted';
    new.disqualified := false; new.disqualified_reason := null;
    new.teacher_verified := false; new.verified_by := null; new.verified_at := null;
    new.is_external_award := false; new.award_note := null;
    new.officer_disqualified_reason := null;
  end if;

  select * into sch from public.scholarships where id = new.scholarship_id;
  if not found or sch.status <> 'open' or (sch.closes_at is not null and now() > sch.closes_at) then
    raise exception 'ทุนนี้ไม่ได้เปิดรับสมัครแล้ว' using errcode = '42501';
  end if;

  if char_length(coalesce(new.student_statement, '')) > 20000 then
    raise exception 'เรียงความยาวเกินไป (ไม่เกิน 20,000 ตัวอักษร)';
  end if;
  if char_length(coalesce(new.self_reported->>'target_university', '')) > 200 then
    raise exception 'ชื่อมหาวิทยาลัยยาวเกินไป';
  end if;
  if coalesce(cardinality(new.attachment_paths), 0) > 5 then
    raise exception 'แนบไฟล์ได้ไม่เกิน 5 ไฟล์';
  end if;
  foreach p in array coalesce(new.attachment_paths, '{}'::text[]) loop
    if p is null or p not like (auth.uid()::text || '/%') or p like '%..%' then
      raise exception 'ไฟล์แนบไม่ถูกต้อง กรุณาอัปโหลดใหม่';
    end if;
  end loop;

  v_issue := public.scholarship_requirement_issue(sch.eligibility_rules, new.profile_id,
               new.student_statement, new.attachment_paths, new.self_reported);
  if v_issue is not null then raise exception '%', v_issue; end if;

  return new;
end $$;
revoke all on function public.applications_student_guard() from public, anon, authenticated;

drop trigger if exists trg_applications_student_guard on public.applications;
create trigger trg_applications_student_guard
  before insert or update on public.applications
  for each row execute function public.applications_student_guard();

-- 5) ครูตั้งคุณสมบัติเพิ่มเติมของทุน (เฉพาะทุนฉบับร่าง/เปิดรับ) — ไม่แตะ min_gpa / max_income เดิม
create or replace function public.scholarship_set_requirements(p_id uuid, p_rules jsonb)
returns jsonb
language plpgsql
set search_path to 'public'
as $$
declare
  v_old public.scholarships%rowtype;
  v_new jsonb; v_lv jsonb; v_dec jsonb; v_min int; d text;
begin
  if not public.is_scholarship_officer() then
    raise exception 'เฉพาะผู้ดูแลระบบและครูแนะแนวเท่านั้นที่จัดการทุนได้' using errcode = '42501';
  end if;
  select * into v_old from public.scholarships where id = p_id for update;
  if not found then raise exception 'ไม่พบทุนนี้'; end if;
  if v_old.status not in ('draft', 'open') then
    raise exception 'แก้คุณสมบัติผู้สมัครได้เฉพาะทุนที่เป็นฉบับร่างหรือกำลังเปิดรับ';
  end if;
  p_rules := coalesce(p_rules, '{}'::jsonb);

  v_new := coalesce(v_old.eligibility_rules, '{}'::jsonb)
           - 'allowed_levels' - 'gender' - 'require_essay' - 'essay_min_chars'
           - 'require_target_university' - 'declarations';

  if jsonb_typeof(p_rules->'allowed_levels') = 'array' and jsonb_array_length(p_rules->'allowed_levels') > 0 then
    select jsonb_agg(distinct x order by x) into v_lv
      from jsonb_array_elements_text(p_rules->'allowed_levels') x;
    if exists (select 1 from jsonb_array_elements_text(v_lv) x
                where x not in ('ม.1','ม.2','ม.3','ม.4','ม.5','ม.6')) then
      raise exception 'ระดับชั้นไม่ถูกต้อง';
    end if;
    v_new := v_new || jsonb_build_object('allowed_levels', v_lv);
  end if;

  if p_rules->>'gender' in ('female', 'male') then
    v_new := v_new || jsonb_build_object('gender', p_rules->>'gender');
  end if;

  if coalesce((p_rules->>'require_essay')::boolean, false) then
    v_min := coalesce(nullif(p_rules->>'essay_min_chars', '')::int, 0);
    if v_min < 0 or v_min > 5000 then raise exception 'จำนวนตัวอักษรขั้นต่ำของเรียงความต้องอยู่ระหว่าง 0–5,000'; end if;
    v_new := v_new || jsonb_build_object('require_essay', true, 'essay_min_chars', v_min);
  end if;

  if coalesce((p_rules->>'require_target_university')::boolean, false) then
    v_new := v_new || jsonb_build_object('require_target_university', true);
  end if;

  if jsonb_typeof(p_rules->'declarations') = 'array' then
    v_dec := '[]'::jsonb;
    for d in select btrim(x) from jsonb_array_elements_text(p_rules->'declarations') x loop
      if d = '' then continue; end if;
      if char_length(d) > 300 then raise exception 'ข้อยืนยันแต่ละข้อยาวไม่เกิน 300 ตัวอักษร'; end if;
      if not v_dec @> jsonb_build_array(d) then v_dec := v_dec || jsonb_build_array(d); end if;
    end loop;
    if jsonb_array_length(v_dec) > 10 then raise exception 'ข้อยืนยันได้ไม่เกิน 10 ข้อ'; end if;
    if jsonb_array_length(v_dec) > 0 then v_new := v_new || jsonb_build_object('declarations', v_dec); end if;
  end if;

  if v_new is distinct from v_old.eligibility_rules then
    update public.scholarships set eligibility_rules = v_new where id = p_id;
  end if;
  return v_new;
end $$;
revoke all on function public.scholarship_set_requirements(uuid, jsonb) from public, anon;
grant execute on function public.scholarship_set_requirements(uuid, jsonb) to authenticated;

-- 6) ครูตัดสิทธิ์ / ยกเลิกการตัดสิทธิ์ (p_reason ว่าง = ยกเลิก)
create or replace function public.scholarship_officer_disqualify(p_application_id uuid, p_reason text)
returns void
language plpgsql
set search_path to 'public'
as $$
declare v_reason text := nullif(btrim(p_reason), ''); v_n int; v_status public.application_status;
begin
  if not public.is_scholarship_officer() then
    raise exception 'เฉพาะผู้ดูแลระบบและครูแนะแนวเท่านั้น' using errcode = '42501';
  end if;
  if v_reason is not null and char_length(v_reason) > 300 then
    raise exception 'เหตุผลยาวไม่เกิน 300 ตัวอักษร';
  end if;
  select status into v_status from public.applications where id = p_application_id;
  if not found then raise exception 'ไม่พบใบสมัคร'; end if;
  if v_reason is not null then
    if v_status = 'approved' then
      raise exception 'ผู้สมัครคนนี้ได้รับทุนแล้ว ถ้าจะตัดสิทธิ์ ให้เปลี่ยนสถานะออกจาก "ได้รับทุน" ก่อน';
    end if;
    update public.applications
       set officer_disqualified_reason = v_reason, disqualified = true,
           disqualified_reason = v_reason, status = 'rejected'
     where id = p_application_id;
  else
    update public.applications
       set officer_disqualified_reason = null, disqualified = false,
           disqualified_reason = null, status = 'under_review'
     where id = p_application_id and officer_disqualified_reason is not null;
    get diagnostics v_n = row_count;
    if v_n = 0 then raise exception 'ใบสมัครนี้ไม่ได้ถูกตัดสิทธิ์โดยครู'; end if;
  end if;
end $$;
revoke all on function public.scholarship_officer_disqualify(uuid, text) from public, anon;
grant execute on function public.scholarship_officer_disqualify(uuid, text) to authenticated;

-- 7) บักเก็ตไฟล์ทุน: รูป/PDF ไม่เกิน 10 MB
update storage.buckets
   set file_size_limit = 10485760,
       allowed_mime_types = array['image/jpeg','image/png','image/webp','image/heic','image/heif','application/pdf']
 where id = 'scholarship-evidence';
