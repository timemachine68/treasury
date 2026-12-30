-- การ์ดโควตา MOU สำหรับครูแนะแนวเท่านั้น รันหลังหน้าเว็บขึ้นแล้ว รันซ้ำได้
insert into public.external_systems (title, description, url, icon, visible_to, sort_order, category)
select 'โควตาเครือข่าย MOU: จัดการ', 'ตรวจใบสมัคร คัดเลือก และส่งรายชื่อให้ มทร.กรุงเทพ',
       'https://timemachine68.github.io/treasury/mou-quota-teacher.html', '🤝', array['guidance'], 5, 'โควตา'
where not exists (select 1 from public.external_systems where url = 'https://timemachine68.github.io/treasury/mou-quota-teacher.html');

update public.profiles p
set menu_permissions = jsonb_set(p.menu_permissions, '{appsOnly}', (p.menu_permissions->'appsOnly') || to_jsonb(e.id::text))
from public.external_systems e
where e.url = 'https://timemachine68.github.io/treasury/mou-quota-teacher.html'
  and p.role = 'teacher' and p.is_guidance
  and jsonb_typeof(p.menu_permissions->'appsOnly') = 'array'
  and not (p.menu_permissions->'appsOnly') ? e.id::text;
