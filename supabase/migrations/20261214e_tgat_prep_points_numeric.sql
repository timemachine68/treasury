-- ฝึกข้อสอบ TGAT/TPAT v2 (ต่อ): คะแนนรายตัวเลือกเป็นทศนิยมได้
-- TGAT3 ใช้คะแนน 1 / 0.75 / 0.5 / 0.25 / 0 แต่ points เป็น int[] → นำเข้าไม่ได้ (14 ธ.ค. 2569)
-- apply ผ่าน Supabase MCP แล้ว
alter table public.tgat_prep_questions alter column points type numeric[] using points::numeric[];
do $m$
declare d text;
begin
  d := pg_get_functiondef('public.tgat_prep_submit(uuid,jsonb)'::regprocedure);
  if position('v_maxp int;' in d) > 0 then execute replace(d, 'v_maxp int;', 'v_maxp numeric;'); end if;
  d := pg_get_functiondef('public.tgat_prep_import(jsonb,boolean)'::regprocedure);
  if position('jsonb_array_elements_text(q->''points'')::int' in d) > 0 then
    execute replace(d, 'jsonb_array_elements_text(q->''points'')::int', 'jsonb_array_elements_text(q->''points'')::numeric');
  end if;
end $m$;
