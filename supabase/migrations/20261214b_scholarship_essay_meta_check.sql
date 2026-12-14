-- 20261214b_scholarship_essay_meta_check
-- ตรวจรูปแบบ self_reported.essay_meta (สัญญาณการพิมพ์เรียงความ) ไม่ให้ยัดข้อมูลแปลก/ยาวเกิน
create or replace function public.validate_self_reported()
 returns trigger
 language plpgsql
 set search_path to 'public'
as $function$
declare v numeric; k text;
begin
  if new.self_reported ? 'gpa' then
    begin
      v := (new.self_reported->>'gpa')::numeric;
    exception when others then
      raise exception 'เกรดเฉลี่ยต้องเป็นตัวเลข';
    end;
    if v < 0 or v > 4 then
      raise exception 'เกรดเฉลี่ยต้องอยู่ระหว่าง 0.00 ถึง 4.00';
    end if;
  end if;

  if new.self_reported ? 'conduct' then
    begin
      v := (new.self_reported->>'conduct')::numeric;
    exception when others then
      raise exception 'คะแนนความประพฤติต้องเป็นตัวเลข';
    end;
    if v < 0 or v > 100 then
      raise exception 'คะแนนความประพฤติต้องอยู่ระหว่าง 0 ถึง 100';
    end if;
  end if;

  if new.self_reported ? 'essay_meta' then
    if jsonb_typeof(new.self_reported->'essay_meta') <> 'object'
       or length((new.self_reported->'essay_meta')::text) > 500 then
      raise exception 'ข้อมูลการพิมพ์เรียงความไม่ถูกต้อง';
    end if;
    for k in select jsonb_object_keys(new.self_reported->'essay_meta') loop
      if k not in ('active_sec','keys','deletes','big_inserts','max_insert','paste_blocked','left_page','sessions')
         or jsonb_typeof(new.self_reported->'essay_meta'->k) <> 'number' then
        raise exception 'ข้อมูลการพิมพ์เรียงความไม่ถูกต้อง';
      end if;
    end loop;
  end if;

  return new;
end $function$;
