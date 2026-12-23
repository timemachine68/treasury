-- การ์ดเมนู 3 เกมแข่งขันอาชีพ Open House ป.6 (เห็นเฉพาะครู) · ไม่มีตารางใหม่ เกมไม่เก็บข้อมูลลงฐานข้อมูล
insert into public.external_systems (title, description, url, icon, visible_to, sort_order, category, student_grades)
select v.title, v.description, v.url, v.icon, array['teacher'], v.sort_order, 'Open House ป.6', null
from (values
  ('เกม 1 ทายซิฉันคือใคร', 'ผลัดกันถามใช่หรือไม่ใช่ ทายตัวละครลับของอีกทีมจาก 24 อาชีพ', 'https://timemachine68.github.io/treasury/career-who.html', '🙋', 30),
  ('เกม 2 จิ๊กซอว์อาชีพ', 'ช่วยกันต่อภาพ แล้วตอบว่าเป็นอาชีพอะไร จำกัดเวลาไม่เกิน 10 นาที', 'https://timemachine68.github.io/treasury/career-jigsaw.html', '🧩', 31),
  ('เกม 3 ทายอาชีพจากรูปภาพ', 'ตัวแทนดูรูปแล้วใบ้ให้เพื่อนทาย ทีมละ 2 นาที ระบบรวมคะแนนให้', 'https://timemachine68.github.io/treasury/career-charade.html', '🎭', 32)
) as v(title, description, url, icon, sort_order)
where not exists (select 1 from public.external_systems e where e.url = v.url);
