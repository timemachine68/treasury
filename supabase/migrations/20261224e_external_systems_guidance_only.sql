-- เมนูที่เห็นเฉพาะครูแนะแนวกับแอดมิน: visible_to = {guidance}
drop policy if exists "see external systems" on public.external_systems;
create policy "see external systems" on public.external_systems for select to authenticated
using (
  (select public.get_my_role()) = 'admin'
  or ('guidance' = any(visible_to) and (select public.iv_is_staff()))
  or ((select public.get_my_role()) = any(visible_to)
      and ((select public.get_my_role()) <> 'student' or student_grades is null
           or split_part((select public.get_my_room()), '/', 1) = any(student_grades)))
);
