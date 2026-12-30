-- ตรวจพอร์ตเทียบประกาศรับสมัคร (portfolio-check.html / portfolio-teacher.html)
-- ไม่เก็บไฟล์พอร์ต เก็บเฉพาะผลตรวจ · นักเรียนอ่าน/เขียนตารางตรงไม่ได้ ผ่าน RPC เท่านั้น

create type public.pf_status as enum ('draft','open','closed');

create table public.pf_announcements (
  id uuid primary key default gen_random_uuid(),
  university text not null check (length(btrim(university)) between 1 and 200),
  faculty text not null default '' check (length(faculty) <= 200),
  major text not null default '' check (length(major) <= 200),
  project text not null default '' check (length(project) <= 200),
  tcas_year integer not null check (tcas_year between 2560 and 2700),
  closes_on date,
  source_url text not null default '' check (source_url = '' or source_url ~* '^https?://'),
  max_pages integer check (max_pages between 1 and 500),
  max_file_mb numeric check (max_file_mb > 0 and max_file_mb <= 1000),
  items jsonb not null default '[]'::jsonb,       -- [{kind:must|score,label,detail,weight,page}]
  version integer not null default 1,             -- เพิ่มทุกครั้งที่เกณฑ์เปลี่ยน
  status public.pf_status not null default 'draft',
  confirmed_by uuid references public.profiles(id) on delete set null,
  confirmed_at timestamptz,
  created_by uuid not null default auth.uid() references public.profiles(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create unique index pf_announcements_uniq on public.pf_announcements
  (tcas_year, lower(btrim(university)), lower(btrim(faculty)), lower(btrim(major)), lower(btrim(project)));
create index pf_announcements_created_by on public.pf_announcements(created_by);
create index pf_announcements_confirmed_by on public.pf_announcements(confirmed_by);
create trigger pf_announcements_touch before update on public.pf_announcements
  for each row execute function public.touch_updated_at();

create table public.pf_checks (
  id uuid primary key default gen_random_uuid(),
  announcement_id uuid references public.pf_announcements(id) on delete restrict,  -- ว่าง = นักเรียนใช้ประกาศที่อัปโหลดเอง
  own_info jsonb,             -- {university,faculty,major,project,max_pages,max_file_mb} ของประกาศที่นักเรียนอัปโหลดเอง
  tcas_year integer not null check (tcas_year between 2560 and 2700),
  profile_id uuid not null references public.profiles(id) on delete cascade,
  version integer not null,
  page_count integer not null check (page_count between 1 and 2000),
  file_mb numeric not null check (file_mb >= 0),
  blank_pages integer[] not null default '{}',
  file_ok boolean not null,
  items jsonb not null,       -- สำเนาเกณฑ์ตอนที่ตรวจ
  results jsonb not null,     -- [{n,status,pages,reason,fix}]
  top_fixes jsonb not null default '[]'::jsonb,
  must_total integer not null,
  must_ok integer not null,
  score numeric,              -- 0-100 · ว่างได้ถ้าประกาศไม่มีหัวข้อคะแนน
  teacher_note text,
  teacher_note_by uuid references public.profiles(id) on delete set null,
  teacher_note_at timestamptz,
  created_at timestamptz not null default now(),
  check ((announcement_id is null) <> (own_info is null))
);
create index pf_checks_student on public.pf_checks(profile_id, announcement_id, created_at desc);
create index pf_checks_ann on public.pf_checks(announcement_id, created_at desc);
create index pf_checks_note_by on public.pf_checks(teacher_note_by);

alter table public.pf_announcements enable row level security;
alter table public.pf_checks enable row level security;
revoke all on public.pf_announcements, public.pf_checks from public, anon, authenticated;
grant select on public.pf_announcements, public.pf_checks to authenticated;
create policy "pf staff read announcements" on public.pf_announcements for select to authenticated
  using ((select public.iv_is_staff()));
create policy "pf staff read checks" on public.pf_checks for select to authenticated
  using ((select public.iv_is_staff()));

-- ---------- ครู: บันทึกประกาศ ----------
-- ตรวจและจัดรูปเกณฑ์ (ใช้ภายใน เรียกจากหน้าเว็บไม่ได้)
create function public.pf_clean_items(p_items jsonb) returns jsonb
language plpgsql immutable set search_path = public as $$
declare v_items jsonb := '[]'; it jsonb; v_kind text; v_label text; v_w numeric; v_score int := 0; v_weighted int := 0;
begin
  if jsonb_typeof(p_items) is distinct from 'array' then raise exception 'รูปแบบเกณฑ์ไม่ถูกต้อง'; end if;
  if jsonb_array_length(p_items) > 60 then raise exception 'ใส่เกณฑ์ได้ไม่เกิน 60 ข้อ'; end if;
  for it in select * from jsonb_array_elements(p_items) loop
    v_kind := it->>'kind'; v_label := btrim(coalesce(it->>'label',''));
    if v_kind is null or v_kind not in ('must','score') then raise exception 'ประเภทเกณฑ์ไม่ถูกต้อง'; end if;
    if v_label = '' then raise exception 'มีเกณฑ์ที่ยังไม่ได้กรอกชื่อ'; end if;
    v_w := null;
    if v_kind = 'score' then
      v_score := v_score + 1;
      v_w := nullif(it->>'weight','')::numeric;
      if v_w is not null then
        if v_w <= 0 or v_w > 1000 then raise exception 'น้ำหนักคะแนนต้องมากกว่า 0'; end if;
        v_weighted := v_weighted + 1;
      end if;
    end if;
    v_items := v_items || jsonb_build_object('kind',v_kind,'label',left(v_label,300),
      'detail',left(btrim(coalesce(it->>'detail','')),1000),'weight',v_w,
      'page',left(btrim(coalesce(it->>'page','')),30));
  end loop;
  if v_weighted not in (0, v_score) then
    raise exception 'กรุณาใส่น้ำหนักให้ครบทุกหัวข้อคะแนน หรือเว้นว่างทั้งหมด';
  end if;
  return v_items;
end $$;

create function public.pf_save_announcement(p_id uuid, p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare v_id uuid; v_items jsonb;
begin
  if not iv_is_staff() then raise exception 'เฉพาะครูแนะแนวเท่านั้น'; end if;
  if btrim(coalesce(p->>'university','')) = '' then raise exception 'กรุณากรอกชื่อมหาวิทยาลัย'; end if;
  v_items := pf_clean_items(p->'items');

  if p_id is null then
    insert into pf_announcements(university,faculty,major,project,tcas_year,closes_on,source_url,max_pages,max_file_mb,items,created_by)
    values (btrim(p->>'university'),btrim(coalesce(p->>'faculty','')),btrim(coalesce(p->>'major','')),btrim(coalesce(p->>'project','')),
      (p->>'tcas_year')::int, nullif(p->>'closes_on','')::date, btrim(coalesce(p->>'source_url','')),
      nullif(p->>'max_pages','')::int, nullif(p->>'max_file_mb','')::numeric, v_items, auth.uid())
    returning id into v_id;
  else
    if jsonb_array_length(v_items) = 0 and exists(select 1 from pf_announcements where id=p_id and status='open') then
      raise exception 'ประกาศที่เปิดใช้อยู่ต้องมีเกณฑ์อย่างน้อย 1 ข้อ';
    end if;
    update pf_announcements a set
      university=btrim(p->>'university'), faculty=btrim(coalesce(p->>'faculty','')), major=btrim(coalesce(p->>'major','')),
      project=btrim(coalesce(p->>'project','')), tcas_year=(p->>'tcas_year')::int, closes_on=nullif(p->>'closes_on','')::date,
      source_url=btrim(coalesce(p->>'source_url','')), max_pages=nullif(p->>'max_pages','')::int,
      max_file_mb=nullif(p->>'max_file_mb','')::numeric, items=v_items,
      version = a.version + case when a.items is distinct from v_items
        or a.max_pages is distinct from nullif(p->>'max_pages','')::int
        or a.max_file_mb is distinct from nullif(p->>'max_file_mb','')::numeric then 1 else 0 end
    where a.id = p_id returning a.id into v_id;
    if v_id is null then raise exception 'ไม่พบประกาศนี้'; end if;
  end if;
  return v_id;
exception when unique_violation then
  raise exception 'มีประกาศของคณะ/สาขา/โครงการนี้ในปีเดียวกันอยู่แล้ว';
end $$;

create function public.pf_set_status(p_id uuid, p_status text, p_confirmed boolean default false) returns void
language plpgsql security definer set search_path = public as $$
declare a pf_announcements;
begin
  if not iv_is_staff() then raise exception 'เฉพาะครูแนะแนวเท่านั้น'; end if;
  select * into a from pf_announcements where id = p_id for update;
  if not found then raise exception 'ไม่พบประกาศนี้'; end if;
  if p_status = 'open' then
    if not coalesce(p_confirmed,false) then raise exception 'กรุณายืนยันว่าตรวจเกณฑ์เทียบกับประกาศจริงแล้ว'; end if;
    if jsonb_array_length(a.items) = 0 then raise exception 'ยังไม่มีเกณฑ์ เปิดให้นักเรียนใช้ไม่ได้'; end if;
    update pf_announcements set status='open', confirmed_by=auth.uid(), confirmed_at=now() where id=p_id;
  elsif p_status in ('draft','closed') then
    update pf_announcements set status=p_status::pf_status where id=p_id;
  else raise exception 'สถานะไม่ถูกต้อง'; end if;
end $$;

create function public.pf_delete_announcement(p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not iv_is_staff() then raise exception 'เฉพาะครูแนะแนวเท่านั้น'; end if;
  if exists(select 1 from pf_checks where announcement_id=p_id) then
    raise exception 'มีนักเรียนตรวจพอร์ตกับประกาศนี้แล้ว ลบไม่ได้ ให้กดปิดแทน'; end if;
  delete from pf_announcements where id=p_id;
end $$;

-- ---------- นักเรียน ----------
create function public.pf_open_list() returns jsonb
language sql stable security definer set search_path = public as $$
  select case when auth.uid() is null then '[]'::jsonb else coalesce(jsonb_agg(jsonb_build_object(
    'id',id,'university',university,'faculty',faculty,'major',major,'project',project,'tcas_year',tcas_year,
    'closes_on',closes_on,'source_url',source_url,'max_pages',max_pages,'max_file_mb',max_file_mb,
    'items',items,'version',version) order by closes_on nulls last, university, faculty),'[]'::jsonb) end
  from pf_announcements
  where status='open' and (closes_on is null or closes_on >= (now() at time zone 'Asia/Bangkok')::date);
$$;

create function public.pf_my_checks() returns jsonb
language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(x.j order by x.created_at desc),'[]'::jsonb) from (
    select c.created_at, jsonb_build_object('id',c.id,'announcement_id',c.announcement_id,'created_at',c.created_at,
      'own', c.own_info is not null,
      'university',coalesce(a.university,c.own_info->>'university'),'faculty',coalesce(a.faculty,c.own_info->>'faculty'),
      'major',coalesce(a.major,c.own_info->>'major'),'project',coalesce(a.project,c.own_info->>'project'),
      'outdated', coalesce(a.version > c.version,false),
      'page_count',c.page_count,'file_mb',c.file_mb,'blank_pages',c.blank_pages,'file_ok',c.file_ok,
      'items',c.items,'results',c.results,'top_fixes',c.top_fixes,'must_total',c.must_total,'must_ok',c.must_ok,
      'score',c.score,'teacher_note',c.teacher_note,'teacher_note_at',c.teacher_note_at) j
    from pf_checks c left join pf_announcements a on a.id=c.announcement_id
    where c.profile_id = auth.uid() order by c.created_at desc limit 50) x;
$$;

-- บันทึกผล (ใช้ภายใน เรียกจากหน้าเว็บไม่ได้)
create function public.pf_record(p_ann uuid, p_own jsonb, p_year integer, p_version integer, p_items jsonb,
  p_max_pages integer, p_max_mb numeric, p_page_count integer, p_file_mb numeric, p_blank_pages integer[],
  p_results jsonb, p_top_fixes jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare v_n int; v_res jsonb; v_fix jsonb; v_id uuid; v_mt int; v_mo int; v_score numeric;
begin
  if coalesce(get_my_role(),'') <> 'student' then raise exception 'บันทึกผลได้เฉพาะบัญชีนักเรียน'; end if;
  perform pg_advisory_xact_lock(hashtext('pf'||auth.uid()::text));
  if p_page_count is null or p_page_count not between 1 and 2000 or p_file_mb is null or p_file_mb < 0 then
    raise exception 'ข้อมูลไฟล์ไม่ถูกต้อง กรุณาเลือกไฟล์ใหม่'; end if;
  v_n := jsonb_array_length(p_items);
  if jsonb_typeof(p_results) is distinct from 'array' or jsonb_array_length(p_results) <> v_n
     or exists(select 1 from jsonb_array_elements(p_results) e where jsonb_typeof(e) <> 'object'
       or coalesce(e->>'n','') !~ '^\d{1,3}$' or coalesce(e->>'status','') not in ('pass','improve','missing','unsure'))
  then raise exception 'ผลตรวจไม่ครบทุกข้อ กรุณาคัดลอกคำตอบจาก AI ให้ครบ'; end if;
  if (select count(distinct (e->>'n')::int) from jsonb_array_elements(p_results) e where (e->>'n')::int between 1 and v_n) <> v_n
  then raise exception 'ผลตรวจมีเลขข้อซ้ำหรือขาด'; end if;
  if (select count(*) from pf_checks where profile_id=auth.uid() and created_at > now()-interval '1 day') >= 20
  then raise exception 'บันทึกได้ไม่เกิน 20 ครั้งต่อวัน'; end if;

  select jsonb_agg(jsonb_build_object('n',(e->>'n')::int,'status',e->>'status','pages',left(coalesce(e->>'pages',''),60),
      'reason',left(coalesce(e->>'reason',''),600),'fix',left(coalesce(e->>'fix',''),600)) order by (e->>'n')::int)
    into v_res from jsonb_array_elements(p_results) e;
  select coalesce(jsonb_agg(left(t.v,400) order by t.o),'[]'::jsonb) into v_fix
    from jsonb_array_elements_text(case when jsonb_typeof(p_top_fixes)='array' then p_top_fixes else '[]'::jsonb end)
      with ordinality t(v,o) where t.o <= 3 and btrim(coalesce(t.v,'')) <> '';

  -- คะแนนคำนวณที่ฐานข้อมูล ไม่รับตัวเลขจากหน้าเว็บ
  select count(*) filter (where i.v->>'kind'='must'),
         count(*) filter (where i.v->>'kind'='must' and r.v->>'status'='pass'),
         round(100 * sum(case when i.v->>'kind'='score' then coalesce((i.v->>'weight')::numeric,1)
             * case r.v->>'status' when 'pass' then 1 when 'improve' then 0.5 else 0 end end)
           / nullif(sum(case when i.v->>'kind'='score' then coalesce((i.v->>'weight')::numeric,1) end),0))
    into v_mt, v_mo, v_score
    from jsonb_array_elements(p_items) with ordinality i(v,o)
    join jsonb_array_elements(v_res) with ordinality r(v,o) on r.o=i.o;

  -- กดซ้ำ: ผลเดิมภายใน 10 นาที คืนรายการเดิม
  select id into v_id from pf_checks where profile_id=auth.uid() and announcement_id is not distinct from p_ann
    and own_info is not distinct from p_own and items=p_items and version=p_version
    and results=v_res and page_count=p_page_count and file_mb=round(p_file_mb,2) and created_at > now()-interval '10 minutes' limit 1;
  if v_id is not null then return v_id; end if;

  insert into pf_checks(announcement_id,own_info,tcas_year,profile_id,version,page_count,file_mb,blank_pages,file_ok,items,results,top_fixes,must_total,must_ok,score)
  values (p_ann,p_own,p_year,auth.uid(),p_version,p_page_count,round(p_file_mb,2),coalesce(p_blank_pages[1:50],'{}'),
    (p_max_pages is null or p_page_count<=p_max_pages) and (p_max_mb is null or p_file_mb<=p_max_mb),
    p_items,v_res,v_fix,v_mt,v_mo,v_score)
  returning id into v_id;
  return v_id;
end $$;

create function public.pf_submit_check(p_announcement_id uuid, p_version integer, p_page_count integer,
  p_file_mb numeric, p_blank_pages integer[], p_results jsonb, p_top_fixes jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare a pf_announcements;
begin
  select * into a from pf_announcements where id=p_announcement_id and status='open'
    and (closes_on is null or closes_on >= (now() at time zone 'Asia/Bangkok')::date);
  if not found then raise exception 'ประกาศนี้ปิดแล้ว'; end if;
  if p_version is distinct from a.version then
    raise exception 'ครูเพิ่งแก้เกณฑ์ของประกาศนี้ กรุณาเปิดหน้าใหม่แล้วคัดลอกคำสั่งอีกครั้ง'; end if;
  return pf_record(a.id,null,a.tcas_year,a.version,a.items,a.max_pages,a.max_file_mb,p_page_count,p_file_mb,p_blank_pages,p_results,p_top_fixes);
end $$;

-- นักเรียนใช้ประกาศที่อัปโหลดเอง (เกณฑ์มาจาก AI ครูยังไม่ได้ตรวจ)
create function public.pf_submit_own_check(p_info jsonb, p_items jsonb, p_page_count integer,
  p_file_mb numeric, p_blank_pages integer[], p_results jsonb, p_top_fixes jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare v_items jsonb := pf_clean_items(p_items); v_own jsonb; v_mp int; v_mb numeric; d date := (now() at time zone 'Asia/Bangkok')::date;
begin
  if jsonb_array_length(v_items) = 0 then raise exception 'ไม่พบเกณฑ์ในคำตอบจาก AI'; end if;
  if btrim(coalesce(p_info->>'university','')) = '' or btrim(coalesce(p_info->>'faculty','')) = '' then
    raise exception 'กรุณากรอกมหาวิทยาลัยและคณะ'; end if;
  v_mp := nullif(p_info->>'max_pages','')::int; v_mb := nullif(p_info->>'max_file_mb','')::numeric;
  if v_mp not between 1 and 500 or v_mb <= 0 or v_mb > 1000 then raise exception 'จำนวนหน้าหรือขนาดไฟล์ไม่ถูกต้อง'; end if;
  v_own := jsonb_build_object('university',left(btrim(p_info->>'university'),200),'faculty',left(btrim(p_info->>'faculty'),200),
    'major',left(btrim(coalesce(p_info->>'major','')),200),'project',left(btrim(coalesce(p_info->>'project','')),200),
    'max_pages',v_mp,'max_file_mb',v_mb);
  -- ปี TCAS = ปีการศึกษาถัดไป (เปลี่ยนปีการศึกษาเดือน พ.ค.)
  return pf_record(null,v_own,(extract(year from d)+544-case when extract(month from d)<5 then 1 else 0 end)::int,1,
    v_items,v_mp,v_mb,p_page_count,p_file_mb,p_blank_pages,p_results,p_top_fixes);
end $$;

-- ---------- ครู: ดูผล ----------
create function public.pf_results(p_year integer) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not iv_is_staff() then raise exception 'เฉพาะครูแนะแนวเท่านั้น'; end if;
  return jsonb_build_object(
    'rooms', (select coalesce(jsonb_agg(jsonb_build_object('room',class_room,'total',n)),'[]'::jsonb) from
      (select class_room, count(*) n from profiles where role='student' and coalesce(status,'active')='active'
        and class_room like 'ม.6/%' group by 1) r),
    'rows', (select coalesce(jsonb_agg(to_jsonb(z) order by z.created_at desc),'[]'::jsonb) from (
      select distinct on (y.profile_id, y.k) y.* from (
        select c.id, c.profile_id, c.announcement_id, c.created_at, c.own_info is not null as own,
          p.display_name, p.student_id, p.class_room,
          coalesce(a.university,c.own_info->>'university') university, coalesce(a.faculty,c.own_info->>'faculty') faculty,
          coalesce(a.major,c.own_info->>'major') major, coalesce(a.project,c.own_info->>'project') project,
          c.must_total, c.must_ok, c.file_ok, c.score, c.teacher_note is not null as has_note,
          coalesce(a.version > c.version,false) as outdated, x.k,
          count(*) over (partition by c.profile_id, x.k) as times
        from pf_checks c join profiles p on p.id=c.profile_id left join pf_announcements a on a.id=c.announcement_id
        cross join lateral (select coalesce(c.announcement_id::text, lower(concat_ws('|',c.own_info->>'university',
          c.own_info->>'faculty',c.own_info->>'major',c.own_info->>'project'))) k) x
        where c.tcas_year = p_year) y
      order by y.profile_id, y.k, y.created_at desc) z));
end $$;

create function public.pf_set_note(p_check_id uuid, p_note text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not iv_is_staff() then raise exception 'เฉพาะครูแนะแนวเท่านั้น'; end if;
  update pf_checks set teacher_note=nullif(left(btrim(coalesce(p_note,'')),2000),''),
    teacher_note_by=auth.uid(), teacher_note_at=now() where id=p_check_id;
  if not found then raise exception 'ไม่พบผลตรวจนี้'; end if;
end $$;

revoke all on function public.pf_save_announcement(uuid,jsonb), public.pf_set_status(uuid,text,boolean),
  public.pf_delete_announcement(uuid), public.pf_open_list(), public.pf_my_checks(),
  public.pf_submit_check(uuid,integer,integer,numeric,integer[],jsonb,jsonb),
  public.pf_submit_own_check(jsonb,jsonb,integer,numeric,integer[],jsonb,jsonb), public.pf_results(integer),
  public.pf_set_note(uuid,text) from public, anon;
grant execute on function public.pf_save_announcement(uuid,jsonb), public.pf_set_status(uuid,text,boolean),
  public.pf_delete_announcement(uuid), public.pf_open_list(), public.pf_my_checks(),
  public.pf_submit_check(uuid,integer,integer,numeric,integer[],jsonb,jsonb),
  public.pf_submit_own_check(jsonb,jsonb,integer,numeric,integer[],jsonb,jsonb), public.pf_results(integer),
  public.pf_set_note(uuid,text) to authenticated;
revoke all on function public.pf_clean_items(jsonb),
  public.pf_record(uuid,jsonb,integer,integer,jsonb,integer,numeric,integer,numeric,integer[],jsonb,jsonb)
  from public, anon, authenticated;
