-- การ์ด "ห้องเรียน" ในแท็บระบบของเรา (ครูแนะแนว + admin; ครูกลุ่มสาระถูกจำกัดด้วย appsOnly อยู่แล้ว และฐานข้อมูลปฏิเสธด้วย iv_is_staff)
insert into public.external_systems (id, title, description, url, icon, visible_to, sort_order, category)
values ('5a7e0c11-9a2b-4c3d-8e4f-2026121400c1', 'ห้องเรียน',
        'ดูแต่ละห้องครบในหน้าเดียว: ทำเนียบ งานค้าง ทุน จุดแข็ง ซ้อมสัมภาษณ์ เรียนต่อ ผลงาน และภาพรวมทุกห้อง',
        'https://timemachine68.github.io/treasury/classroom.html', '🏫', array['teacher'], 2, null)
on conflict (id) do nothing;

update public.profiles
   set menu_permissions = jsonb_set(menu_permissions, '{appsOnly}', (menu_permissions->'appsOnly') || '"5a7e0c11-9a2b-4c3d-8e4f-2026121400c1"'::jsonb)
 where is_guidance and jsonb_typeof(menu_permissions->'appsOnly') = 'array'
   and not (menu_permissions->'appsOnly') ? '5a7e0c11-9a2b-4c3d-8e4f-2026121400c1';
