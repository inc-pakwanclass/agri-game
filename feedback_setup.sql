-- =====================================================================
-- Agri Story Studio · แบบสอบถาม Feedback (ไม่ระบุชื่อ)
-- วางทั้งไฟล์ใน Supabase › SQL Editor แล้ว Run (รันซ้ำได้ ข้อมูลเดิมไม่หาย)
-- ต้องรัน supabase_setup.sql มาก่อน (ใช้ gs_is_host)
-- =====================================================================
create table if not exists gs_feedback (
  id bigserial primary key,
  at timestamptz not null default now(),
  sec int, device text,
  fun int, ease int, learn int,
  diff text, issues text[] not null default '{}',
  liked text, improve text
);
alter table gs_feedback enable row level security;   -- ไม่มี policy = อ่าน/เขียนตรงไม่ได้ ต้องผ่านฟังก์ชันด้านล่างเท่านั้น
revoke all on gs_feedback from anon, authenticated;

-- นักศึกษาส่งคำตอบ (ไม่เก็บชื่อ รหัส หรืออีเมล)
create or replace function gs_feedback_submit(p jsonb) returns boolean
language plpgsql security definer set search_path = public as $$
declare s int := (p->>'sec')::int; f int := (p->>'fun')::int; e int := (p->>'ease')::int; l int := (p->>'learn')::int;
begin
  if s not in (1,2) then raise exception 'กรุณาเลือก Section'; end if;
  if f not between 1 and 5 or e not between 1 and 5 or l not between 1 and 5 then raise exception 'กรุณาตอบให้ครบทุกข้อ'; end if;
  if coalesce(p->>'diff','') not in ('ง่ายไป','พอดี','ยากไป') then raise exception 'กรุณาเลือกระดับความยาก'; end if;
  if (select count(*) from gs_feedback where at > now() - interval '1 minute') > 300 then raise exception 'ระบบไม่ว่าง ลองใหม่อีกครั้ง'; end if;
  insert into gs_feedback (sec, device, fun, ease, learn, diff, issues, liked, improve)
  values (s, left(p->>'device', 40), f, e, l, p->>'diff',
          coalesce((select array_agg(left(x, 60)) from (select jsonb_array_elements_text(coalesce(p->'issues','[]'::jsonb)) x limit 10) t), '{}'),
          left(nullif(trim(p->>'liked'),''), 1000), left(nullif(trim(p->>'improve'),''), 1000));
  return true;
end $$;

-- อาจารย์ดูคำตอบทั้งหมด (ต้องใช้ PIN อาจารย์)
create or replace function gs_feedback_list(p_pin text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not gs_is_host(p_pin) then raise exception 'PIN ไม่ถูกต้อง'; end if;
  return coalesce((select jsonb_agg(to_jsonb(f) order by f.id) from gs_feedback f), '[]'::jsonb);
end $$;

revoke all on function gs_feedback_submit(jsonb), gs_feedback_list(text) from public;
grant execute on function gs_feedback_submit(jsonb), gs_feedback_list(text) to anon, authenticated;
