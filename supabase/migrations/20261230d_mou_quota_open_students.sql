-- รันเมื่อครูอนุมัติเปิดให้นักเรียน ม.6 เห็นเท่านั้น (ต้องเปิดรับสมัครในแท็บตั้งค่าด้วย) รันซ้ำได้
insert into public.external_systems (title, description, url, icon, visible_to, sort_order, category, student_grades)
select 'สมัครโควตาเครือข่าย MOU', 'สมัครเรียนต่อ มทร.กรุงเทพ ผ่านโควตาของโรงเรียน (ม.6)',
       'https://timemachine68.github.io/treasury/mou-quota-apply.html', '🤝', array['student'], 6, 'โควตา', array['ม.6']
where not exists (select 1 from public.external_systems where url = 'https://timemachine68.github.io/treasury/mou-quota-apply.html');
