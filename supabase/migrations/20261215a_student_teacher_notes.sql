-- ความคิดเห็นของครูแนะแนวต่อนักเรียนรายคน (แสดงในหน้าโปรไฟล์นักเรียน student-profile.html)
-- ครูกำหนด 15 ธ.ค. 2569: ครูแนะแนวเห็นอย่างเดียว นักเรียนไม่เห็น
-- สิทธิ์: อ่าน = ครูแนะแนว + admin (iv_is_staff) · เขียน = ครูแนะแนว/admin ในชื่อตัวเอง
--        แก้/ลบ = เจ้าของความคิดเห็น (admin แก้/ลบได้ทุกรายการ) · นักเรียน ครูกลุ่มสาระ anon = ไม่เห็นเลย
-- ข้อความล้วน ไม่มีไฟล์แนบ (ไม่กินพื้นที่ storage)

create table if not exists public.student_teacher_notes (
  id uuid primary key default gen_random_uuid(),
  student_id uuid not null constraint student_teacher_notes_student_fkey references public.profiles(id),
  author_id uuid not null default auth.uid() constraint student_teacher_notes_author_fkey references public.profiles(id),
  note text not null check (char_length(btrim(note)) between 1 and 2000),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists student_teacher_notes_student_idx on public.student_teacher_notes (student_id, created_at desc);

alter table public.student_teacher_notes enable row level security;

drop policy if exists stn_read on public.student_teacher_notes;
create policy stn_read on public.student_teacher_notes for select to authenticated
  using (public.iv_is_staff());

drop policy if exists stn_insert on public.student_teacher_notes;
create policy stn_insert on public.student_teacher_notes for insert to authenticated
  with check (public.iv_is_staff() and author_id = auth.uid()
              and exists (select 1 from public.profiles p where p.id = student_teacher_notes.student_id and p.role = 'student'));

drop policy if exists stn_update on public.student_teacher_notes;
create policy stn_update on public.student_teacher_notes for update to authenticated
  using (public.iv_is_staff() and (author_id = auth.uid() or public.get_my_role() = 'admin'))
  with check (public.iv_is_staff());

drop policy if exists stn_delete on public.student_teacher_notes;
create policy stn_delete on public.student_teacher_notes for delete to authenticated
  using (public.iv_is_staff() and (author_id = auth.uid() or public.get_my_role() = 'admin'));

-- กันแก้เจ้าของ/นักเรียน/วันที่สร้าง และอัปเดตเวลาแก้ไขเอง
create or replace function public.student_teacher_notes_guard()
returns trigger language plpgsql set search_path = public as $$
begin
  if tg_op = 'UPDATE' then
    new.id := old.id; new.student_id := old.student_id; new.author_id := old.author_id; new.created_at := old.created_at;
  else
    new.created_at := now();
  end if;
  new.note := btrim(new.note);
  new.updated_at := now();
  return new;
end $$;
drop trigger if exists student_teacher_notes_guard on public.student_teacher_notes;
create trigger student_teacher_notes_guard before insert or update on public.student_teacher_notes
  for each row execute function public.student_teacher_notes_guard();
revoke all on function public.student_teacher_notes_guard() from public, anon, authenticated;

revoke all on public.student_teacher_notes from public, anon, authenticated;
grant select, insert, update, delete on public.student_teacher_notes to authenticated;
