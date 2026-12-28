-- แนบสลิป/ใบเสร็จในบัญชีกองกลางงานแนะแนว
-- ดูได้: ครูแนะแนว + admin · แนบ/ลบได้: ผู้บันทึกรายการนั้น + admin (กติกาเดียวกับการแก้ไขรายการ)
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('ledger-slips', 'ledger-slips', false, 5242880, array['image/jpeg','application/pdf'])
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit,
  allowed_mime_types = excluded.allowed_mime_types;

create table public.ledger_slips (
  id uuid primary key default gen_random_uuid(),
  entry_id uuid not null references public.ledger_entries(id) on delete restrict,
  file_path text not null unique,
  file_name text not null check (char_length(btrim(file_name)) between 1 and 200),
  mime_type text not null check (mime_type in ('image/jpeg','application/pdf')),
  size_bytes integer not null check (size_bytes between 1 and 5242880),
  -- ลายนิ้วมือของไฟล์ต้นฉบับ ใช้เตือนเมื่อสลิปใบเดียวกันถูกแนบซ้ำ
  file_hash text not null check (file_hash ~ '^[0-9a-f]{64}$'),
  uploaded_by uuid default auth.uid() references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  constraint ledger_slips_once_per_entry unique (entry_id, file_hash),
  constraint ledger_slips_path_chk
    check (file_path ~ ('^' || entry_id::text || '/[0-9a-f-]{36}\.(jpg|pdf)$'))
);
create index ledger_slips_hash_idx on public.ledger_slips (file_hash);
create index ledger_slips_uploader_idx on public.ledger_slips (uploaded_by);

-- แก้สลิปของรายการนี้ได้ไหม (รับ text เพราะใช้กับชื่อโฟลเดอร์ในคลังไฟล์ด้วย)
create function public.ledger_can_edit_slips(p_entry text) returns boolean
language sql stable security definer set search_path to '' as $$
  select public.iv_is_staff() and exists (
    select 1 from public.ledger_entries e
    where e.id::text = p_entry and e.voided_at is null
      and (e.created_by = auth.uid() or public.get_my_role() = 'admin'));
$$;
revoke all on function public.ledger_can_edit_slips(text) from public, anon;
grant execute on function public.ledger_can_edit_slips(text) to authenticated;

alter table public.ledger_slips enable row level security;
revoke all on public.ledger_slips from public, anon, authenticated;
grant select, insert, delete on public.ledger_slips to authenticated;

create policy ledger_slips_select on public.ledger_slips for select to authenticated
  using ((select public.iv_is_staff()));
create policy ledger_slips_insert on public.ledger_slips for insert to authenticated
  with check (public.ledger_can_edit_slips(entry_id::text));
create policy ledger_slips_delete on public.ledger_slips for delete to authenticated
  using (public.ledger_can_edit_slips(entry_id::text));

create function public.ledger_slips_guard() returns trigger
language plpgsql security definer set search_path to '' as $$
declare v_size bigint; v_mime text;
begin
  if not public.iv_is_staff() then
    raise exception 'ไม่มีสิทธิ์แนบสลิป' using errcode = '42501';
  end if;
  -- ล็อกรายการ กันแนบพร้อมกันหลายเครื่องแล้วเกิน 5 ไฟล์
  perform 1 from public.ledger_entries where id = new.entry_id for update;
  if not public.ledger_can_edit_slips(new.entry_id::text) then
    raise exception 'แนบสลิปได้เฉพาะผู้บันทึกรายการ และรายการต้องยังไม่ถูกยกเลิก' using errcode = 'P0001';
  end if;
  if (select count(*) from public.ledger_slips where entry_id = new.entry_id) >= 5 then
    raise exception 'แนบได้ไม่เกิน 5 ไฟล์ต่อรายการ' using errcode = 'P0001';
  end if;
  select (metadata->>'size')::bigint, metadata->>'mimetype' into v_size, v_mime
    from storage.objects where bucket_id = 'ledger-slips' and name = new.file_path;
  if not found then
    raise exception 'ไม่พบไฟล์ที่อัปโหลด กรุณาแนบใหม่' using errcode = 'P0001';
  end if;
  new.size_bytes := v_size;
  new.mime_type := v_mime;
  new.uploaded_by := auth.uid();
  new.created_at := now();
  return new;
end $$;
revoke all on function public.ledger_slips_guard() from public, anon, authenticated;
create trigger ledger_slips_guard_trg before insert on public.ledger_slips
  for each row execute function public.ledger_slips_guard();

-- ไฟล์: ไม่มี policy แก้ทับ (update) และลบไฟล์ได้ต่อเมื่อไม่มีรายการอ้างถึงแล้ว
create function public.ledger_slip_in_use(p_path text) returns boolean
language sql stable security definer set search_path to '' as $$
  select public.iv_is_staff() and exists (select 1 from public.ledger_slips where file_path = p_path);
$$;
revoke all on function public.ledger_slip_in_use(text) from public, anon;
grant execute on function public.ledger_slip_in_use(text) to authenticated;

create policy ledger_slip_files_read on storage.objects for select to authenticated
  using (bucket_id = 'ledger-slips' and (select public.iv_is_staff()));
create policy ledger_slip_files_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'ledger-slips'
    and name ~ '^[0-9a-f-]{36}/[0-9a-f-]{36}\.(jpg|pdf)$'
    and public.ledger_can_edit_slips((storage.foldername(name))[1]));
create policy ledger_slip_files_delete on storage.objects for delete to authenticated
  using (bucket_id = 'ledger-slips'
    and public.ledger_can_edit_slips((storage.foldername(name))[1])
    and not public.ledger_slip_in_use(name));
