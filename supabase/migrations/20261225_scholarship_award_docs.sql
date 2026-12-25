-- หลักฐานทุนรายคน (ครูแนะแนว/แอดมินแนบ) — แยกจากไฟล์เรียงความของนักเรียนในบักเก็ต scholarship-evidence
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('scholarship-award-docs', 'scholarship-award-docs', false, 2097152, array['image/jpeg','application/pdf'])
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit,
  allowed_mime_types = excluded.allowed_mime_types;

create table public.scholarship_award_docs (
  id uuid primary key default gen_random_uuid(),
  -- restrict: ลบใบสมัครที่ยังมีหลักฐานไม่ได้ กันไฟล์ค้างในคลังโดยไม่มีใครเห็น
  application_id uuid not null references public.applications(id) on delete restrict,
  doc_type text not null check (doc_type in ('certificate','payment','photo','other')),
  file_path text not null unique,
  file_name text not null check (char_length(btrim(file_name)) between 1 and 200),
  mime_type text not null check (mime_type in ('image/jpeg','application/pdf')),
  size_bytes integer not null check (size_bytes between 1 and 2097152),
  uploaded_by uuid default auth.uid() references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  constraint scholarship_award_docs_path_chk
    check (file_path ~ ('^' || application_id::text || '/[0-9a-f-]{36}\.(jpg|pdf)$'))
);
create index scholarship_award_docs_app_idx on public.scholarship_award_docs (application_id);
create index scholarship_award_docs_uploader_idx on public.scholarship_award_docs (uploaded_by);

alter table public.scholarship_award_docs enable row level security;
revoke all on public.scholarship_award_docs from public, anon, authenticated;
grant select, insert, delete on public.scholarship_award_docs to authenticated;

create policy sad_staff_read on public.scholarship_award_docs for select to authenticated
  using ((select public.iv_is_staff()));
create policy sad_staff_insert on public.scholarship_award_docs for insert to authenticated
  with check ((select public.iv_is_staff()));
create policy sad_staff_delete on public.scholarship_award_docs for delete to authenticated
  using ((select public.iv_is_staff()));

create function public.scholarship_award_docs_guard() returns trigger
language plpgsql security definer set search_path to '' as $$
declare v_status text; v_size bigint; v_mime text;
begin
  if not public.iv_is_staff() then
    raise exception 'ไม่มีสิทธิ์แนบหลักฐานทุน' using errcode = '42501';
  end if;
  -- ล็อกใบสมัคร กันแนบพร้อมกันหลายเครื่องแล้วเกิน 5 ไฟล์
  select status::text into v_status from public.applications where id = new.application_id for update;
  if v_status is distinct from 'approved' then
    raise exception 'แนบหลักฐานได้เฉพาะนักเรียนที่ได้รับทุนแล้ว' using errcode = '23514';
  end if;
  if (select count(*) from public.scholarship_award_docs where application_id = new.application_id) >= 5 then
    raise exception 'แนบได้ไม่เกิน 5 ไฟล์ต่อคนต่อทุน' using errcode = '23514';
  end if;
  select (metadata->>'size')::bigint, metadata->>'mimetype' into v_size, v_mime
    from storage.objects where bucket_id = 'scholarship-award-docs' and name = new.file_path;
  if not found then
    raise exception 'ไม่พบไฟล์ที่อัปโหลด กรุณาแนบใหม่' using errcode = '23514';
  end if;
  new.size_bytes := v_size;
  new.mime_type := v_mime;
  new.uploaded_by := auth.uid();
  new.created_at := now();
  return new;
end $$;
revoke all on function public.scholarship_award_docs_guard() from public, anon, authenticated;

create trigger trg_scholarship_award_docs_guard before insert on public.scholarship_award_docs
  for each row execute function public.scholarship_award_docs_guard();

-- ไฟล์: เฉพาะครูแนะแนว/แอดมิน ไม่มี policy แก้ทับ (update)
create policy sad_files_staff_read on storage.objects for select to authenticated
  using (bucket_id = 'scholarship-award-docs' and (select public.iv_is_staff()));
create policy sad_files_staff_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'scholarship-award-docs' and (select public.iv_is_staff())
    and name ~ '^[0-9a-f-]{36}/[0-9a-f-]{36}\.(jpg|pdf)$');
create policy sad_files_staff_delete on storage.objects for delete to authenticated
  using (bucket_id = 'scholarship-award-docs' and (select public.iv_is_staff()));
