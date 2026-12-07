-- เกม "เงินค่าขนม 500 บาท" (ฝึกบริหารเงิน) สำหรับคาบแนะแนว ม.1
-- นักเรียนล็อกอินบัญชีแนะให้แนว เล่นได้เฉพาะรอบที่ครูเปิดให้ห้องตัวเอง
-- ผลของแต่ละตัวเลือก (ความสุข + ผลที่ตามมาทีหลัง) อยู่ในฐานข้อมูลเท่านั้น
-- นักเรียนเลือกผ่าน RPC ที่คิดเงิน/คะแนนฝั่งเซิร์ฟเวอร์ — แก้คะแนนเองไม่ได้
-- ครูแนะแนว/แอดมิน (iv_is_staff) เปิดรอบเล่นรายห้อง แบบเดี่ยวหรือแบบทีม และดูกระดานคะแนนสด
-- คะแนน = เงินเหลือ + ความสุข x 4

-- ---------- เนื้อเรื่อง 7 วัน ----------
create or replace function public.mg_default_days()
returns jsonb language sql immutable set search_path = public as $$
select $j$[
 {"title":"วันจันทร์","lunch":true,
  "story":"หลังเลิกเรียน ร้านหน้าโรงเรียนเปิดชานมไข่มุกเมนูใหม่ เพื่อนทั้งกลุ่มต่อคิวซื้อกันหมด",
  "choices":[
   {"t":"ซื้อแก้วเล็ก แล้วแบ่งชิมกับเพื่อน","cost":25,"happy":6,"msg":"อร่อยและได้คุยกับเพื่อน จ่ายไม่ถึงครึ่งของแก้วใหญ่"},
   {"t":"ซื้อแก้วใหญ่ ใส่ท็อปปิ้งเต็มแก้ว","cost":65,"happy":10,"msg":"อร่อยมาก แต่ 65 บาท เกือบเท่าค่าข้าวเที่ยง 2 วันเลยนะ"},
   {"t":"ไม่ซื้อ เติมน้ำจากตู้กดน้ำของโรงเรียน","cost":0,"happy":-3,"msg":"ประหยัดได้ แต่ยืนดูเพื่อนกินก็แอบเสียดายนิดหน่อย"}]},
 {"title":"วันอังคาร","lunch":true,
  "story":"เกมในมือถือลดราคาสกินตัวละครเหลือ 99 บาท ขึ้นป้ายว่า \"วันนี้วันสุดท้าย!\"",
  "choices":[
   {"t":"ขอเงินผู้ปกครองเพิ่ม มาซื้อสกิน","cost":0,"happy":0,"msg":"ส่งข้อความไปขอแล้ว รอคำตอบอยู่…",
    "later":{"day":2,"money":0,"happy":-8,"msg":"ผู้ปกครองไม่ให้ แถมถามว่าเงินค่าขนมไปไหนหมด โดนบ่นยาวเลย"}},
   {"t":"ซื้อเลย ก่อนหมดโปร","cost":99,"happy":8,"msg":"ได้สกินใหม่ ดีใจมาก! ลองดูว่าจะดีใจได้นานแค่ไหน",
    "later":{"day":3,"money":0,"happy":-6,"msg":"เพื่อนในกลุ่มเลิกเล่นเกมนั้นกันแล้ว สกินที่ซื้อมาเลยไม่มีใครเห็น"}},
   {"t":"รอ 1 วัน ค่อยตัดสินใจ","cost":0,"happy":-2,"msg":"นี่คือกฎ 24 ชั่วโมง: อยากได้อะไร ให้รอ 1 วันก่อนจ่าย",
    "later":{"day":2,"money":0,"happy":5,"msg":"ผ่านไป 1 วัน รู้สึกไม่ได้อยากได้ขนาดนั้นแล้ว ดีใจที่ไม่ได้ซื้อ"}}]},
 {"title":"วันพุธ","lunch":true,
  "story":"ปากกาหมึกหมด พรุ่งนี้ต้องส่งงานที่เขียนด้วยปากกา",
  "choices":[
   {"t":"ซื้อปากกาธรรมดา 2 ด้าม","cost":20,"happy":2,"msg":"ได้ของที่จำเป็นในราคาพอดี เขียนได้เหมือนกัน"},
   {"t":"ซื้อปากกาเซ็ตลายการ์ตูน","cost":89,"happy":6,"msg":"สวยถูกใจ แต่ของจำเป็นไม่ต้องแพงก็ใช้ได้"},
   {"t":"ไม่ซื้อ ยืมเพื่อนเอา","cost":0,"happy":-6,"msg":"ยืมได้ แต่เพื่อนเริ่มทำหน้าเบื่อ เพราะยืมมาหลายวันแล้ว"}]},
 {"title":"วันพฤหัสบดี","lunch":true,
  "story":"เลื่อนคลิปเจอร้านขายหูฟังไร้สาย 59 บาท ส่งฟรี เขียนว่า \"เหลือแค่ 3 ชิ้น!\"",
  "choices":[
   {"t":"อ่านรีวิวก่อนสั่ง","cost":0,"happy":3,"msg":"รีวิวบอกว่าของไม่ตรงปก ดีที่ยังไม่ได้สั่ง! คำว่า \"เหลือแค่ 3 ชิ้น\" คือคำเร่งให้เรารีบจ่าย"},
   {"t":"ซื้อรุ่นที่มีประกันจากร้านในห้าง","cost":290,"happy":12,"msg":"ของดีมีประกัน แต่ราคาสูง และยังต้องใช้เงินอีกหลายวัน"},
   {"t":"กดสั่งเลย ก่อนของหมด","cost":59,"happy":6,"msg":"สั่งแล้ว รอของ 2 วัน…",
    "later":{"day":5,"money":0,"happy":-10,"msg":"หูฟังมาถึงแล้ว แต่ไม่ตรงปก ใช้ได้ 2 วันก็พัง"}}]},
 {"title":"วันศุกร์","lunch":true,
  "story":"เพื่อนชวนไปกินหมูกระทะหลังเลิกเรียน คนละ 159 บาท",
  "choices":[
   {"t":"ไม่ไป บอกเพื่อนตรง ๆ ว่ากำลังเก็บเงิน","cost":0,"happy":-5,"msg":"เพื่อนที่ดีเข้าใจ แต่คืนนี้ก็เหงานิดหน่อย"},
   {"t":"ไปด้วย","cost":159,"happy":15,"msg":"สนุกมาก! แต่เงินหายไปเกือบ 1 ใน 3 ของทั้งสัปดาห์"},
   {"t":"ชวนเพื่อนไปร้านก๋วยเตี๋ยวแทน","cost":50,"happy":10,"msg":"เพื่อนโอเค ได้นั่งคุยกันเหมือนเดิม แต่จ่ายน้อยกว่าเยอะ"}]},
 {"title":"วันเสาร์","lunch":false,
  "story":"เรื่องไม่คาดฝัน! ครูประจำชั้นแจ้งว่าต้องจ่ายค่าเสื้อกีฬาสี 120 บาท ภายในวันจันทร์",
  "choices":[
   {"t":"ยืมเงินเพื่อนไปก่อน","cost":0,"happy":-6,"msg":"ได้เสื้อแล้ว แต่ติดหนี้เพื่อน 120 บาท ต้องคืนสัปดาห์หน้า",
    "later":{"day":7,"money":-120,"happy":0,"msg":"คืนเงินเพื่อนที่ยืมค่าเสื้อกีฬาสี 120 บาท"}},
   {"t":"จ่ายจากเงินที่เหลือ","cost":120,"happy":4,"msg":"สบายใจ ไม่ติดหนี้ใคร นี่แหละประโยชน์ของการมีเงินเหลือไว้ยามฉุกเฉิน"},
   {"t":"ขอให้ผู้ปกครองจ่ายให้","cost":0,"happy":-3,"msg":"ผู้ปกครองจ่ายให้ก่อน แต่บอกว่าจะหักจากค่าขนมสัปดาห์หน้า",
    "later":{"day":7,"money":-120,"happy":0,"msg":"ผู้ปกครองหักค่าเสื้อกีฬาสี 120 บาท จากค่าขนมสัปดาห์หน้า"}}]},
 {"title":"วันอาทิตย์","lunch":false,
  "story":"วันสุดท้ายของสัปดาห์ และวันนี้เป็นวันเกิดของคนในบ้าน จะทำอะไรกับเงินที่เหลือ",
  "choices":[
   {"t":"หยอดกระปุกเก็บไว้","cost":0,"happy":4,"msg":"เงินที่เก็บวันนี้ คือเงินฉุกเฉินของสัปดาห์หน้า"},
   {"t":"ซื้อเค้กชิ้นเล็กให้คนที่เกิดวันนี้","cost":50,"happy":10,"msg":"เขายิ้มกว้างมาก ความสุขจากการให้ก็เป็นความสุขเหมือนกัน"},
   {"t":"ซื้อขนมฉลองให้ตัวเอง","cost":40,"happy":6,"msg":"ให้รางวัลตัวเองบ้างก็ได้ ถ้าเงินยังพอใช้"}]}
]$j$::jsonb
$$;

-- ---------- เริ่มวันใหม่: หักค่าข้าวเที่ยง + ผลที่ตามมาจากวันก่อน ----------
create or replace function public.mg_start_day(p_days jsonb, p_day int, p_money int, p_happy int, p_pending jsonb)
returns jsonb language plpgsql immutable set search_path = public as $$
declare m int := p_money; h int := p_happy; ev jsonb := '[]'::jsonb; x jsonb;
begin
  if p_day < jsonb_array_length(p_days) and coalesce((p_days->p_day->>'lunch')::boolean, false) then
    if m >= 40 then
      m := m - 40;
      ev := ev || jsonb_build_object('msg', 'จ่ายค่าข้าวเที่ยง 40 บาท', 'money', -40, 'happy', 0);
    else
      h := h - 15;
      ev := ev || jsonb_build_object('msg', 'เงินไม่พอค่าข้าวเที่ยง ต้องอดข้าว หิวทั้งบ่าย', 'money', 0, 'happy', -15);
    end if;
  end if;
  for x in select * from jsonb_array_elements(coalesce(p_pending, '[]'::jsonb)) loop
    if (x->>'day')::int = p_day then
      m := m + coalesce((x->>'money')::int, 0);
      h := h + coalesce((x->>'happy')::int, 0);
      ev := ev || jsonb_build_object('msg', x->>'msg', 'money', coalesce((x->>'money')::int, 0), 'happy', coalesce((x->>'happy')::int, 0));
    end if;
  end loop;
  h := least(greatest(h, 0), 100);
  return jsonb_build_object('money', m, 'happy', h, 'events', ev);
end $$;

-- ---------- ตาราง ----------
create table if not exists public.mg_sessions (
  id uuid primary key default gen_random_uuid(),
  title text not null default 'เงินค่าขนม 500 บาท' check (length(btrim(title)) between 1 and 120),
  class_room text not null,
  team_count smallint not null default 0 check (team_count = 0 or team_count between 2 and 8),
  days jsonb not null default public.mg_default_days() check (jsonb_typeof(days) = 'array' and jsonb_array_length(days) between 1 and 10),
  start_money int not null default 500,
  status text not null default 'open' check (status in ('open','closed')),
  created_by uuid not null default auth.uid() references public.profiles(id) on delete cascade,
  opened_at timestamptz not null default now(),
  closed_at timestamptz
);
comment on table public.mg_sessions is 'รอบเล่นเกมเงินค่าขนมรายห้อง — เก็บสำเนาเนื้อเรื่อง ณ ตอนเปิด; team_count 0 = เล่นเดี่ยว';
create unique index if not exists mg_sessions_one_open on public.mg_sessions (class_room) where status = 'open';
create index if not exists mg_sessions_opened on public.mg_sessions (opened_at desc);

create table if not exists public.mg_attempts (
  id uuid primary key default gen_random_uuid(),
  session_id uuid not null references public.mg_sessions(id) on delete cascade,
  student_id uuid not null references public.profiles(id) on delete cascade,
  class_room text not null,
  team smallint check (team between 1 and 8),
  day int not null default 0,
  money int not null,
  happy int not null default 50 check (happy between 0 and 100),
  picks jsonb not null default '[]'::jsonb,
  pending jsonb not null default '[]'::jsonb,
  history jsonb not null default '[]'::jsonb,
  morning jsonb not null default '[]'::jsonb,
  started_at timestamptz not null default now(),
  last_active_at timestamptz not null default now(),
  finished_at timestamptz,
  unique (session_id, student_id)
);
comment on table public.mg_attempts is 'ผลเล่นเกมเงินค่าขนมรายคน — นักเรียนเขียนผ่าน mg_join/mg_pick เท่านั้น';
create index if not exists mg_attempts_student on public.mg_attempts (student_id);

-- ---------- RLS ----------
alter table public.mg_sessions enable row level security;
alter table public.mg_attempts enable row level security;

drop policy if exists mg_sessions_staff_read on public.mg_sessions;
create policy mg_sessions_staff_read on public.mg_sessions for select to authenticated
  using ((select public.iv_is_staff()));
drop policy if exists mg_sessions_staff_insert on public.mg_sessions;
create policy mg_sessions_staff_insert on public.mg_sessions for insert to authenticated
  with check ((select public.iv_is_staff()) and created_by = (select auth.uid()) and status = 'open');
drop policy if exists mg_sessions_staff_update on public.mg_sessions;
create policy mg_sessions_staff_update on public.mg_sessions for update to authenticated
  using ((select public.iv_is_staff())) with check ((select public.iv_is_staff()));

drop policy if exists mg_attempts_staff_read on public.mg_attempts;
create policy mg_attempts_staff_read on public.mg_attempts for select to authenticated
  using ((select public.iv_is_staff()));
drop policy if exists mg_attempts_staff_delete on public.mg_attempts;
create policy mg_attempts_staff_delete on public.mg_attempts for delete to authenticated
  using ((select public.iv_is_staff()));

revoke all on public.mg_sessions, public.mg_attempts from public, anon;
revoke all on public.mg_sessions, public.mg_attempts from authenticated;
grant select on public.mg_sessions to authenticated;
grant insert (title, class_room, team_count) on public.mg_sessions to authenticated;
grant update (status, closed_at) on public.mg_sessions to authenticated;
grant select, delete on public.mg_attempts to authenticated;

-- ---------- ตัวช่วย: สถานะที่ส่งให้นักเรียน (ไม่บอกผลล่วงหน้า) ----------
create or replace function public.mg_state(s public.mg_sessions, a public.mg_attempts)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare n int := jsonb_array_length(s.days); d jsonb; v_today jsonb := null; v_team jsonb;
begin
  if a.day < n then
    d := s.days -> a.day;
    select jsonb_build_object('index', a.day, 'title', d->>'title', 'story', d->>'story',
      'choices', coalesce(jsonb_agg(jsonb_build_object('t', c->>'t', 'cost', (c->>'cost')::int) order by o), '[]'::jsonb))
      into v_today from jsonb_array_elements(d->'choices') with ordinality t(c, o);
  end if;
  if s.team_count > 0 then
    select coalesce(jsonb_agg(jsonb_build_object('team', g, 'members', cnt, 'avg', av) order by g), '[]'::jsonb) into v_team
      from (select t.g, count(x.id)::int cnt, round(avg(x.money + 4 * x.happy))::int av
              from generate_series(1, s.team_count) t(g)
              left join public.mg_attempts x on x.session_id = s.id and x.team = t.g
             group by t.g) q;
  end if;
  return jsonb_build_object(
    'session', jsonb_build_object('id', s.id, 'title', s.title, 'status', s.status, 'class_room', s.class_room,
        'team_count', s.team_count, 'days', n, 'start_money', s.start_money),
    'attempt', jsonb_build_object('day', a.day, 'money', a.money, 'happy', a.happy, 'team', a.team,
        'score', a.money + 4 * a.happy, 'morning', a.morning, 'history', a.history,
        'finished_at', a.finished_at),
    'today', v_today, 'teams', v_team);
end $$;

-- ---------- นักเรียน: รอบที่เปิดให้ห้องเรา ----------
create or replace function public.mg_my_games()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_uid uuid := auth.uid(); v_room text; v_open jsonb; v_done jsonb;
begin
  if v_uid is null then raise exception 'ต้องเข้าสู่ระบบก่อน'; end if;
  if public.get_my_role() <> 'student' then raise exception 'หน้านี้สำหรับนักเรียน'; end if;
  v_room := public.get_my_room();
  select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'title', s.title, 'team_count', s.team_count,
      'opened_at', s.opened_at, 'teacher', p.display_name, 'day', a.day, 'finished_at', a.finished_at,
      'days', jsonb_array_length(s.days)) order by s.opened_at desc), '[]'::jsonb)
    into v_open
    from public.mg_sessions s
    left join public.profiles p on p.id = s.created_by
    left join public.mg_attempts a on a.session_id = s.id and a.student_id = v_uid
   where s.status = 'open' and s.class_room = v_room;
  select coalesce(jsonb_agg(x order by (x->>'started_at') desc), '[]'::jsonb) into v_done from (
    select jsonb_build_object('id', s.id, 'title', s.title, 'score', a.money + 4 * a.happy, 'money', a.money,
           'happy', a.happy, 'finished_at', a.finished_at, 'started_at', a.started_at) x
      from public.mg_attempts a join public.mg_sessions s on s.id = a.session_id
     where a.student_id = v_uid and (s.status = 'closed' or s.class_room <> coalesce(v_room, ''))
     order by a.started_at desc limit 10) q;
  return jsonb_build_object('room', v_room, 'open', v_open, 'done', v_done);
end $$;

-- ---------- นักเรียน: เข้าเกม / เลือกทีม / โหลดสถานะ ----------
create or replace function public.mg_join(p_session uuid, p_team int default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_uid uuid := auth.uid(); s public.mg_sessions; a public.mg_attempts; st jsonb;
begin
  if v_uid is null then raise exception 'ต้องเข้าสู่ระบบก่อน'; end if;
  if public.get_my_role() <> 'student' then raise exception 'หน้านี้สำหรับนักเรียน'; end if;
  select * into s from public.mg_sessions where id = p_session;
  if not found then raise exception 'ไม่พบเกมนี้'; end if;
  select * into a from public.mg_attempts where session_id = p_session and student_id = v_uid;
  if not found then
    if s.status <> 'open' then raise exception 'ครูปิดเกมนี้แล้ว'; end if;
    if s.class_room is distinct from public.get_my_room() then raise exception 'เกมนี้ไม่ได้เปิดให้ห้องของเรา'; end if;
    if s.team_count > 0 and (p_team is null or p_team < 1 or p_team > s.team_count) then
      return jsonb_build_object('need_team', true, 'team_count', s.team_count, 'title', s.title);
    end if;
    st := public.mg_start_day(s.days, 0, s.start_money, 50, '[]'::jsonb);
    insert into public.mg_attempts (session_id, student_id, class_room, team, money, happy, morning)
    values (p_session, v_uid, s.class_room, case when s.team_count > 0 then p_team end,
            (st->>'money')::int, (st->>'happy')::int, st->'events')
    on conflict (session_id, student_id) do nothing;
    select * into a from public.mg_attempts where session_id = p_session and student_id = v_uid;
  elsif s.team_count > 0 and a.team is null then
    if p_team is null or p_team < 1 or p_team > s.team_count then
      return jsonb_build_object('need_team', true, 'team_count', s.team_count, 'title', s.title);
    end if;
    update public.mg_attempts set team = p_team, last_active_at = now() where id = a.id returning * into a;
  end if;
  return public.mg_state(s, a);
end $$;

-- ---------- นักเรียน: เลือกตัวเลือกของวัน (คิดเงิน/ความสุขฝั่งเซิร์ฟเวอร์) ----------
create or replace function public.mg_pick(p_session uuid, p_day int, p_choice int)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_uid uuid := auth.uid(); s public.mg_sessions; a public.mg_attempts; c jsonb; n int;
  m int; h int; v_cost int; v_pend jsonb; st jsonb; v_next int; v_hist jsonb;
begin
  if v_uid is null then raise exception 'ต้องเข้าสู่ระบบก่อน'; end if;
  select * into s from public.mg_sessions where id = p_session;
  if not found then raise exception 'ไม่พบเกมนี้'; end if;
  select * into a from public.mg_attempts where session_id = p_session and student_id = v_uid for update;
  if not found then raise exception 'ยังไม่ได้เข้าเกมนี้'; end if;
  n := jsonb_array_length(s.days);
  if a.finished_at is not null or a.day >= n then return jsonb_build_object('state', public.mg_state(s, a)); end if;
  if s.status <> 'open' then return jsonb_build_object('error', 'ครูปิดเกมนี้แล้ว', 'state', public.mg_state(s, a)); end if;
  if s.team_count > 0 and a.team is null then return jsonb_build_object('error', 'เลือกทีมก่อนนะ'); end if;
  if p_day is distinct from a.day then return jsonb_build_object('error', 'stale', 'state', public.mg_state(s, a)); end if;
  c := s.days -> a.day -> 'choices' -> p_choice;
  if p_choice is null or p_choice < 0 or c is null then return jsonb_build_object('error', 'ตัวเลือกไม่ถูกต้อง'); end if;
  v_cost := coalesce((c->>'cost')::int, 0);
  if v_cost > a.money then return jsonb_build_object('error', 'เงินไม่พอสำหรับตัวเลือกนี้', 'state', public.mg_state(s, a)); end if;

  m := a.money - v_cost;
  h := least(greatest(a.happy + coalesce((c->>'happy')::int, 0), 0), 100);
  v_pend := a.pending || case when c ? 'later' then jsonb_build_array(c->'later') else '[]'::jsonb end;
  v_hist := a.history || jsonb_build_array(jsonb_build_object('day', a.day, 'title', s.days->a.day->>'title',
     'morning', a.morning, 'choice', p_choice, 't', c->>'t', 'cost', v_cost,
     'happy', coalesce((c->>'happy')::int, 0), 'msg', c->>'msg', 'has_later', c ? 'later'));
  v_next := a.day + 1;
  st := public.mg_start_day(s.days, v_next, m, h, v_pend);

  update public.mg_attempts set
    day = v_next, money = (st->>'money')::int, happy = (st->>'happy')::int,
    picks = picks || to_jsonb(p_choice), pending = v_pend, history = v_hist, morning = st->'events',
    finished_at = case when v_next >= n then now() else null end,
    last_active_at = now()
  where id = a.id returning * into a;

  return jsonb_build_object('result', jsonb_build_object('t', c->>'t', 'cost', v_cost,
      'happy', coalesce((c->>'happy')::int, 0), 'msg', c->>'msg', 'has_later', c ? 'later'),
    'state', public.mg_state(s, a));
end $$;

-- ---------- ครู: กระดานผลสด ----------
create or replace function public.mg_board(p_session uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare s public.mg_sessions; v_rows jsonb;
begin
  if not public.iv_is_staff() then raise exception 'เฉพาะครูแนะแนว'; end if;
  select * into s from public.mg_sessions where id = p_session;
  if not found then raise exception 'ไม่พบรอบเล่นนี้'; end if;
  select coalesce(jsonb_agg(jsonb_build_object(
      'student_id', r.id, 'code', coalesce(r.student_id, r.username), 'name', r.display_name,
      'joined', a.id is not null, 'team', a.team, 'day', a.day, 'money', a.money, 'happy', a.happy,
      'score', a.money + 4 * a.happy, 'picks', a.picks,
      'last_active_at', a.last_active_at, 'finished_at', a.finished_at
    ) order by coalesce(r.student_id, r.username)), '[]'::jsonb)
    into v_rows
    from (
      select p.id, p.student_id, p.username, p.display_name from public.profiles p
       where p.role = 'student' and coalesce(p.status, 'active') = 'active' and p.class_room = s.class_room
      union
      select p.id, p.student_id, p.username, p.display_name from public.mg_attempts x
        join public.profiles p on p.id = x.student_id where x.session_id = p_session
    ) r
    left join public.mg_attempts a on a.session_id = p_session and a.student_id = r.id;
  return jsonb_build_object('session', jsonb_build_object('id', s.id, 'title', s.title, 'class_room', s.class_room,
      'team_count', s.team_count, 'status', s.status, 'opened_at', s.opened_at, 'closed_at', s.closed_at,
      'start_money', s.start_money, 'days', s.days),
    'rows', v_rows);
end $$;

revoke all on function public.mg_default_days(), public.mg_start_day(jsonb, int, int, int, jsonb),
  public.mg_state(public.mg_sessions, public.mg_attempts), public.mg_my_games(), public.mg_join(uuid, int),
  public.mg_pick(uuid, int, int), public.mg_board(uuid) from public, anon;
grant execute on function public.mg_default_days(), public.mg_start_day(jsonb, int, int, int, jsonb),
  public.mg_my_games(), public.mg_join(uuid, int), public.mg_pick(uuid, int, int), public.mg_board(uuid)
  to authenticated;
-- mg_state เรียกได้จากในฟังก์ชันเท่านั้น (ไม่ให้ authenticated เรียกตรง)
alter function public.mg_state(public.mg_sessions, public.mg_attempts) security invoker;
revoke all on function public.mg_state(public.mg_sessions, public.mg_attempts) from public, anon, authenticated;

-- ---------- การ์ดในเมนูระบบ ----------
insert into public.external_systems (title, description, url, icon, visible_to, sort_order, category, student_grades)
select 'เกมเงินค่าขนม 500 บาท', 'ฝึกใช้เงินให้พอทั้งสัปดาห์ แข่งกับเพื่อนเมื่อครูเปิดเกม', 'https://timemachine68.github.io/treasury/money-game.html', '💰', array['student'], 20, null, array['ม.1']
where not exists (select 1 from public.external_systems where url = 'https://timemachine68.github.io/treasury/money-game.html');
insert into public.external_systems (title, description, url, icon, visible_to, sort_order, category, student_grades)
select 'เกมเงินค่าขนม (หน้าครู)', 'เปิดเกมรายห้อง แบบเดี่ยวหรือแบบทีม ดูกระดานคะแนนสด และฉายขึ้นจอ', 'https://timemachine68.github.io/treasury/money-game-teacher.html', '💰', array['teacher'], 21, null, null
where not exists (select 1 from public.external_systems where url = 'https://timemachine68.github.io/treasury/money-game-teacher.html');
