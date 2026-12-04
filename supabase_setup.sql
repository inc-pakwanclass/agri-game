-- =====================================================================
-- Agri Story Studio · Supabase setup (วางทั้งไฟล์ใน SQL Editor แล้วกด Run ครั้งเดียว)
-- วิชาการสื่อสารนวัตกรรมเพื่อการเกษตร (10801373) · บทที่ 3
-- ตารางทั้งหมดถูกล็อกด้วย RLS: หน้าเว็บแก้ข้อมูลได้ผ่านฟังก์ชันด้านล่างเท่านั้น
-- =====================================================================

-- ---------- tables ----------
create table if not exists gs_state (
  id int primary key default 1 check (id = 1),
  phase text not null default 'lobby',
  pin text not null default '2468'            -- ← เปลี่ยน PIN อาจารย์ได้ที่นี่ หรือรัน: update gs_state set pin='xxxx';
);
insert into gs_state (id) values (1) on conflict do nothing;
alter table gs_state add column if not exists chat boolean not null default true;   -- เปิด/ปิดแชทจากหน้า Host
alter table gs_state add column if not exists closed_secs int[] not null default '{}';  -- Section ที่อาจารย์ปิดแยก (เช่น {2})
alter table gs_state add column if not exists open boolean not null default false;  -- เปิด/ปิดเกมให้นักศึกษา (ค่าเริ่มต้น: ปิด · อาจารย์ยังเข้าได้ด้วย PIN)

-- รายชื่อนักศึกษา (นำเข้าด้วยไฟล์ roster.sql) · ถ้าตารางนี้ว่าง ระบบจะรับรหัส 10 หลักใดก็ได้
create table if not exists gs_class (
  id text primary key,
  full_name text not null,
  sec int not null
);

alter table if exists gs_class add column if not exists team text;   -- ชื่อทีม (ว่าง = เล่นเดี่ยว)

create table if not exists gs_players (
  id text primary key,
  slot serial unique,
  name text not null,
  full_name text not null default '',
  bonus int not null default 0,
  grp int not null,
  av jsonb not null default '{}',
  items jsonb not null default '{}',
  stages jsonb not null default '{}',
  points int not null default 0,
  joined_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
alter table gs_players add column if not exists team text;
-- ชิ้นงานออกแบบจริงที่อัปโหลด (1 ชิ้นต่อทีม หรือ 1 ชิ้นต่อคนที่เล่นเดี่ยว) · owner = 'T:ชื่อทีม' หรือรหัสนักศึกษา
create table if not exists gs_designs (
  owner text primary key,
  sec int, team text, by_name text, caption text,
  img text not null, thumb text not null,
  t timestamptz not null default now()
);
create unlogged table if not exists gs_pos (
  slot int primary key,
  x int not null, y int not null, d smallint not null default 1,
  t timestamptz not null default now()
);
-- แชทในเกม (แยกตาม Section) · เก็บข้อความไว้ให้อาจารย์ตรวจย้อนหลังได้
create table if not exists gs_chat (
  id bigserial primary key,
  slot int not null,
  sec int not null,
  msg text not null,
  t timestamptz not null default now()
);
create index if not exists gs_chat_sec_id on gs_chat (sec, id);
create table if not exists gs_pitches (
  pid text primary key,
  grp int,
  brand text, quad text, fmt text, plat text, hook text,
  story jsonb, score int, by_name text,
  t timestamptz not null default now()
);

alter table gs_state   enable row level security;
alter table gs_players enable row level security;
alter table gs_pos     enable row level security;
alter table gs_pitches enable row level security;
alter table gs_class   enable row level security;
alter table gs_chat    enable row level security;
alter table gs_designs enable row level security;
revoke all on gs_state, gs_class, gs_players, gs_pos, gs_pitches, gs_chat, gs_designs from anon, authenticated;

-- ---------- helpers ----------
create or replace function gs_phase() returns text language sql stable security definer set search_path = public as
$$ select phase from gs_state where id = 1 $$;

create or replace function gs_is_host(p_pin text) returns boolean language sql stable security definer set search_path = public as
$$ select exists(select 1 from gs_state where id = 1 and pin = coalesce(p_pin,'')) $$;

-- ---------- player API ----------
create or replace function gs_get_state() returns jsonb language sql stable security definer set search_path = public as
$$ select jsonb_build_object('phase', gs_phase(), 'open', (select open from gs_state where id = 1), 'closed_secs', (select closed_secs from gs_state where id = 1)) $$;

-- ใครเล่นได้บ้าง: ถ้าเกมปิดอยู่ เล่นได้เฉพาะอาจารย์ (id 'teacher' ที่เข้าด้วย PIN) · รหัสทดสอบ 9999 ก็เข้าไม่ได้
create or replace function gs_can_play(p_id text) returns boolean language sql stable security definer set search_path = public as
$$ select p_id = 'teacher' or (
     coalesce((select open from gs_state where id = 1), false)
     and not coalesce((select coalesce((select grp from gs_players where id = p_id), (select sec from gs_class where id = p_id)) = any(closed_secs) from gs_state where id = 1), false)) $$;

create or replace function gs_register(p_id text, p_name text, p_grp int, p_av jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare r gs_players; c gs_class; has_roster boolean; v_sec int; v_full text := ''; v_team text;
begin
  if not gs_can_play(p_id) then raise exception 'อาจารย์ยังไม่เปิดเกม'; end if;
  if p_id !~ '^\d{10}$' then raise exception 'รหัสนักศึกษาต้องเป็นตัวเลข 10 หลัก'; end if;
  select exists(select 1 from gs_class) into has_roster;
  select * into c from gs_class where id = p_id;
  if found then v_sec := c.sec; v_full := c.full_name; v_team := nullif(btrim(c.team), '');
  elsif p_id like '9999%' then v_sec := greatest(1, least(2, coalesce(p_grp,1))); v_full := 'บัญชีทดสอบ';   -- รหัสทดสอบของอาจารย์
  elsif has_roster then raise exception 'ไม่พบรหัสนี้ในรายชื่อนักศึกษา กรุณาตรวจสอบรหัสอีกครั้ง';
  else v_sec := greatest(1, least(2, coalesce(p_grp,1)));
  end if;
  insert into gs_players (id, name, full_name, grp, av, team)
  values (p_id, left(coalesce(nullif(trim(p_name),''),'นักเล่าเรื่อง'), 20), v_full, v_sec, coalesce(p_av, '{}'::jsonb) - 'role', v_team)
  on conflict (id) do update set name = excluded.name, full_name = excluded.full_name, grp = excluded.grp, av = excluded.av, team = excluded.team, updated_at = now()
  returning * into r;
  return jsonb_build_object('ok', true, 'phase', gs_phase(),
    'player', jsonb_build_object('id', r.id, 'slot', r.slot, 'name', r.name, 'full', r.full_name, 'group', r.grp, 'team', r.team, 'av', r.av, 'items', r.items, 'stages', r.stages, 'bonus', r.bonus, 'points', r.points));
end $$;

-- send my position, get everyone else's in one compact string: "phase#slot,x,y,d;slot,x,y,d;..."
drop function if exists gs_beat(int,int,int,int);
-- ส่งตำแหน่งตัวเอง → ได้สถานะเกม + ตำแหน่งเพื่อน + ข้อความแชทใหม่ใน Section เดียวกัน (ทุก ~2 วินาที)
create or replace function gs_beat(p_slot int, p_x int, p_y int, p_d int, p_since bigint default 0)
returns text language plpgsql security definer set search_path = public as $$
declare s text; c text; v_sec int; v_chat boolean; v_id text;
begin
  select grp, id into v_sec, v_id from gs_players where slot = p_slot;
  if not gs_can_play(coalesce(v_id,'')) then return 'closed#0##[]'; end if;   -- เกมปิด: ไม่ส่งข้อมูลเพื่อนหรือแชท
  select chat into v_chat from gs_state where id = 1;
  insert into gs_pos (slot, x, y, d, t) values (p_slot, greatest(0,least(3000,p_x)), greatest(0,least(2000,p_y)), case when p_d < 0 then -1 else 1 end, now())
  on conflict (slot) do update set x = excluded.x, y = excluded.y, d = excluded.d, t = now();
  select string_agg(slot || ',' || x || ',' || y || ',' || d, ';') into s
    from gs_pos where slot <> p_slot and t > now() - interval '45 seconds';
  if v_chat then
    select coalesce(jsonb_agg(jsonb_build_object('i', id, 's', slot, 'm', msg) order by id), '[]'::jsonb)::text into c
      from (select id, slot, msg from gs_chat where sec = v_sec and id > p_since and t > now() - interval '10 minutes'
            order by id desc limit 30) z;
  end if;
  return gs_phase() || '#' || case when v_chat then '1' else '0' end || '#' || coalesce(s, '') || '#' || coalesce(c, '[]');
end $$;

-- ---------- ทีม ----------
-- คะแนนทีม = ผลรวมคะแนนแคมเปญของสมาชิก ÷ จำนวนสมาชิกที่เข้าเกม (ไม่นับใน Quiz 2)
create or replace function gs_teams() returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(x order by (x->>'score')::int desc, (x->>'sub')::int desc), '[]'::jsonb) from (
    select jsonb_build_object('team', p.team, 'sec', max(p.grp), 'joined', count(*), 'sub', count(pt.pid),
      'roster', (select count(*) from gs_class c where c.team = p.team),
      'score', round(coalesce(sum(pt.score), 0)::numeric / count(*)),
      'design', exists(select 1 from gs_designs d where d.owner = 'T:' || p.team)) x
    from gs_players p left join gs_pitches pt on pt.pid = p.id
    where p.team is not null and p.id <> 'teacher' group by p.team) z
$$;

create or replace function gs_my_team(p_id text) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare r gs_players;
begin
  select * into r from gs_players where id = p_id;
  if not found or r.team is null then return null; end if;
  return jsonb_build_object('team', r.team,
    'roster', (select count(*) from gs_class c where c.team = r.team),
    'members', (select coalesce(jsonb_agg(jsonb_build_object('n', p.name, 's', pt.score) order by p.name), '[]'::jsonb)
                from gs_players p left join gs_pitches pt on pt.pid = p.id where p.team = r.team));
end $$;

-- ---------- ชิ้นงานออกแบบ ----------
create or replace function gs_submit_design(p_id text, p_img text, p_thumb text, p_caption text) returns jsonb language plpgsql security definer set search_path = public as $$
declare r gs_players; v_owner text;
begin
  if not gs_can_play(p_id) then raise exception 'อาจารย์ยังไม่เปิดเกม'; end if;
  if gs_phase() <> 'solo' then raise exception 'ปิดรับผลงานแล้ว'; end if;
  select * into r from gs_players where id = p_id;
  if not found then raise exception 'ไม่พบผู้เล่น'; end if;
  if p_img !~ '^data:image/(jpeg|png|webp);base64,' or p_thumb !~ '^data:image/(jpeg|png|webp);base64,' then raise exception 'ไฟล์ต้องเป็นรูปภาพ'; end if;
  if length(p_img) > 1200000 or length(p_thumb) > 120000 then raise exception 'ไฟล์ใหญ่เกินไป'; end if;
  v_owner := case when r.team is not null then 'T:' || r.team else r.id end;
  insert into gs_designs (owner, sec, team, by_name, caption, img, thumb, t)
  values (v_owner, r.grp, r.team, r.name, left(coalesce(p_caption,''), 200), p_img, p_thumb, now())
  on conflict (owner) do update set by_name = excluded.by_name, caption = excluded.caption, img = excluded.img, thumb = excluded.thumb, t = now();
  return jsonb_build_object('ok', true);
end $$;

create or replace function gs_my_design(p_id text) returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object('img', d.img, 'by', d.by_name, 'caption', d.caption, 't', to_char(d.t at time zone 'Asia/Bangkok', 'HH24:MI'))
  from gs_players r join gs_designs d on d.owner = case when r.team is not null then 'T:' || r.team else r.id end
  where r.id = p_id
$$;

create or replace function gs_host_designs(p_pin text) returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not gs_is_host(p_pin) then raise exception 'PIN ไม่ถูกต้อง'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('owner', d.owner, 'sec', d.sec, 'team', d.team, 'by', d.by_name,
      'full', (select full_name from gs_players p where p.id = d.owner), 'caption', d.caption, 'thumb', d.thumb,
      't', to_char(d.t at time zone 'Asia/Bangkok', 'HH24:MI')) order by d.sec, d.t), '[]'::jsonb) from gs_designs d);
end $$;

create or replace function gs_host_design(p_pin text, p_owner text) returns text language plpgsql stable security definer set search_path = public as $$
begin
  if not gs_is_host(p_pin) then raise exception 'PIN ไม่ถูกต้อง'; end if;
  return (select img from gs_designs where owner = p_owner);
end $$;

-- อาจารย์เข้าเกมเป็นตัวละคร (ต้องใช้ PIN) · ไม่ถูกนับในอันดับและ Quiz 2
create or replace function gs_host_join(p_pin text, p_name text, p_grp int, p_av jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare r gs_players;
begin
  if not gs_is_host(p_pin) then raise exception 'PIN ไม่ถูกต้อง'; end if;
  insert into gs_players (id, name, full_name, grp, av)
  values ('teacher', left(coalesce(nullif(trim(p_name),''),'อาจารย์'), 20), 'อาจารย์', greatest(1, least(2, coalesce(p_grp,1))),
          coalesce(p_av, '{}'::jsonb) || '{"role":"teacher"}'::jsonb)
  on conflict (id) do update set name = excluded.name, grp = excluded.grp, av = excluded.av, updated_at = now()
  returning * into r;
  return jsonb_build_object('ok', true, 'phase', gs_phase(),
    'player', jsonb_build_object('id', r.id, 'slot', r.slot, 'name', r.name, 'full', r.full_name, 'group', r.grp, 'av', r.av, 'items', r.items, 'stages', r.stages, 'bonus', r.bonus, 'points', r.points));
end $$;

-- พิมพ์แชท: จำกัด 120 ตัวอักษร · กันสแปม (ห่างกันอย่างน้อย 1.5 วินาที และไม่เกิน 6 ข้อความ/20 วินาที) · กรองคำหยาบ
drop function if exists gs_say(text,text);
create or replace function gs_say(p_id text, p_msg text, p_pin text default '') returns bigint language plpgsql security definer set search_path = public as $$
declare r gs_players; m text; nid bigint;
begin
  if not gs_can_play(p_id) then raise exception 'อาจารย์ยังไม่เปิดเกม'; end if;
  if not (select chat from gs_state where id = 1) then raise exception 'อาจารย์ปิดแชทอยู่'; end if;
  select * into r from gs_players where id = p_id;
  if not found then raise exception 'ไม่พบผู้เล่น'; end if;
  if r.id = 'teacher' and not gs_is_host(p_pin) then raise exception 'PIN ไม่ถูกต้อง'; end if;
  m := left(btrim(regexp_replace(coalesce(p_msg,''), '[[:cntrl:]]', ' ', 'g')), 120);
  if m = '' then raise exception 'ข้อความว่าง'; end if;
  m := regexp_replace(m, '(เหี้ย|สัส|ควย|เย็ด|สัตว์นรก|ชิบหาย|ไอ้สัตว์|อีสัตว์|fuck|shit|bitch)', '***', 'gi');
  if exists(select 1 from gs_chat where slot = r.slot and t > now() - interval '1.5 seconds')
     or (select count(*) from gs_chat where slot = r.slot and t > now() - interval '20 seconds') >= 6 then
    raise exception 'พิมพ์เร็วเกินไป รอสักครู่นะ'; end if;
  insert into gs_chat (slot, sec, msg) values (r.slot, r.grp, m) returning id into nid;
  return nid;
end $$;

-- who is who (names/groups/avatars of people active recently)
create or replace function gs_roster() returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object('s', p.slot, 'n', p.name, 'g', p.grp, 'a', p.av, 't', p.team)), '[]'::jsonb)
  from gs_players p join gs_pos q on q.slot = p.slot where q.t > now() - interval '120 seconds'
$$;

create or replace function gs_submit_stage(p_id text, p_stage text, p_items jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare r gs_players; qs int[]; q int; pts int := 0; v int; newitems jsonb;
begin
  qs := case p_stage when 's1' then array[1,2,3] when 's2' then array[4,5,6] when 's3' then array[7,8,9,10] else null end;
  if not gs_can_play(p_id) then raise exception 'อาจารย์ยังไม่เปิดเกม'; end if;
  if qs is null then raise exception 'ด่านไม่ถูกต้อง'; end if;
  select * into r from gs_players where id = p_id for update;
  if not found then raise exception 'ไม่พบผู้เล่น'; end if;
  if gs_phase() not in ('solo','results') then raise exception 'ยังไม่เปิดด่าน'; end if;
  if r.stages ? p_stage then return jsonb_build_object('ok', true, 'dup', true); end if;
  newitems := r.items;
  foreach q in array qs loop
    v := case when coalesce((p_items->>('q'||q))::int, 0) = 1 then 1 else 0 end;
    newitems := newitems || jsonb_build_object('q'||q, v);
    pts := pts + v * 100;
  end loop;
  update gs_players set items = newitems, stages = stages || jsonb_build_object(p_stage, pts),
    points = points + pts, updated_at = now() where id = p_id;
  return jsonb_build_object('ok', true, 'points', pts);
end $$;

create or replace function gs_pitch_json(p gs_pitches) returns jsonb language sql immutable as $$
  select jsonb_build_object('group', p.grp, 'brand', p.brand, 'quad', p.quad, 'fmt', p.fmt, 'plat', p.plat, 'hook', p.hook, 'story', p.story, 'score', p.score, 'by', p.by_name)
$$;

-- ภารกิจโบนัสรายบุคคล: ส่งได้ครั้งเดียว · โบนัส = คะแนนแคมเปญ × 3
create or replace function gs_submit_pitch(p_id text, p jsonb) returns jsonb language plpgsql security definer set search_path = public as $$
declare r gs_players; ex gs_pitches; sc int := greatest(0, least(100, coalesce((p->>'score')::int,0)));
begin
  if not gs_can_play(p_id) then raise exception 'อาจารย์ยังไม่เปิดเกม'; end if;
  if gs_phase() <> 'solo' then raise exception 'ภารกิจปิดรับแล้ว'; end if;
  select * into r from gs_players where id = p_id for update;
  if not found then raise exception 'ไม่พบผู้เล่น'; end if;
  insert into gs_pitches (pid, grp, brand, quad, fmt, plat, hook, story, score, by_name)
  values (p_id, r.grp, left(p->>'brand',60), left(p->>'quad',20), left(p->>'fmt',20), left(p->>'plat',20), left(p->>'hook',100),
          coalesce(p->'story','[]'::jsonb), sc, r.name)
  on conflict (pid) do nothing;
  if not found then
    select * into ex from gs_pitches where pid = p_id;
    return jsonb_build_object('ok', false, 'existing', gs_pitch_json(ex));
  end if;
  update gs_players set bonus = sc * 3, points = points + sc * 3, updated_at = now() where id = p_id;
  return jsonb_build_object('ok', true, 'bonus', sc * 3);
end $$;

create or replace function gs_my_pitch(p_id text) returns jsonb language sql stable security definer set search_path = public as
$$ select gs_pitch_json(p) from gs_pitches p where p.pid = p_id $$;

-- leaderboard: host (correct PIN) gets everything incl. roster; students get nickname/section/points only
create or replace function gs_board(p_pin text) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare host boolean := gs_is_host(p_pin); res jsonb;
begin
  res := jsonb_build_object('phase', gs_phase(), 'open', (select open from gs_state where id = 1), 'closed_secs', (select closed_secs from gs_state where id = 1));
  if host then
    res := res || jsonb_build_object(
      'players', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'slot', slot, 'name', name, 'full', full_name, 'group', grp, 'team', team, 'av', av, 'items', items, 'stages', stages, 'bonus', bonus, 'points', points)), '[]'::jsonb) from gs_players),
      'roster',  (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'name', full_name, 'sec', sec) order by sec, id), '[]'::jsonb) from gs_class),
      'pos',     (select coalesce(jsonb_agg(jsonb_build_object('id', q.slot, 'x', q.x, 'y', q.y, 'name', p.name, 'group', p.grp, 'av', p.av)), '[]'::jsonb)
                    from gs_pos q join gs_players p on p.slot = q.slot where q.t > now() - interval '45 seconds'));
  else
    res := res || jsonb_build_object(
      'players', (select coalesce(jsonb_agg(jsonb_build_object('id', 'p'||slot, 'name', name, 'group', grp, 'team', team, 'points', points)), '[]'::jsonb) from gs_players where id <> 'teacher'));
  end if;
  return res;
end $$;

-- ---------- host API ----------
create or replace function gs_host_check(p_pin text) returns boolean language sql stable security definer set search_path = public as
$$ select gs_is_host(p_pin) $$;

create or replace function gs_host_phase(p_pin text, p_phase text) returns boolean language plpgsql security definer set search_path = public as $$
begin
  if not gs_is_host(p_pin) then raise exception 'PIN ไม่ถูกต้อง'; end if;
  if p_phase not in ('lobby','solo','results') then raise exception 'phase ไม่ถูกต้อง'; end if;
  update gs_state set phase = p_phase where id = 1; return true;
end $$;

-- เปิด/ปิดเกมให้นักศึกษา (อาจารย์เท่านั้น)
create or replace function gs_host_open(p_pin text, p_on boolean) returns boolean language plpgsql security definer set search_path = public as $$
begin
  if not gs_is_host(p_pin) then raise exception 'PIN ไม่ถูกต้อง'; end if;
  update gs_state set open = p_on where id = 1; return p_on;
end $$;

-- ปิด/เปิดเกมแยกรายกลุ่ม Section (อาจารย์เท่านั้น)
create or replace function gs_host_sec(p_pin text, p_sec int, p_on boolean) returns int[] language plpgsql security definer set search_path = public as $$
declare r int[];
begin
  if not gs_is_host(p_pin) then raise exception 'PIN ไม่ถูกต้อง'; end if;
  update gs_state set closed_secs = case when p_on then array_remove(closed_secs, p_sec)
    else (select array(select distinct x from unnest(array_append(closed_secs, p_sec)) x)) end
  where id = 1 returning closed_secs into r;
  return r;
end $$;

create or replace function gs_host_chat(p_pin text, p_on boolean) returns boolean language plpgsql security definer set search_path = public as $$
begin
  if not gs_is_host(p_pin) then raise exception 'PIN ไม่ถูกต้อง'; end if;
  update gs_state set chat = p_on where id = 1; return p_on;
end $$;

-- อาจารย์ดูแชทย้อนหลังพร้อมชื่อจริง และลบข้อความที่ไม่เหมาะสมได้
create or replace function gs_host_chatlog(p_pin text) returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not gs_is_host(p_pin) then raise exception 'PIN ไม่ถูกต้อง'; end if;
  return jsonb_build_object('on', (select chat from gs_state where id = 1), 'msgs', coalesce((select jsonb_agg(x order by (x->>'i')::bigint) from (
    select jsonb_build_object('i', c.id, 'sec', c.sec, 'm', c.msg, 't', to_char(c.t at time zone 'Asia/Bangkok', 'HH24:MI'),
      'n', p.name, 'full', p.full_name, 'pid', p.id) x
    from gs_chat c left join gs_players p on p.slot = c.slot order by c.id desc limit 200) z), '[]'::jsonb));
end $$;

create or replace function gs_host_chatdel(p_pin text, p_id bigint) returns boolean language plpgsql security definer set search_path = public as $$
begin
  if not gs_is_host(p_pin) then raise exception 'PIN ไม่ถูกต้อง'; end if;
  delete from gs_chat where id = p_id; return true;
end $$;

create or replace function gs_host_reset(p_pin text) returns boolean language plpgsql security definer set search_path = public as $$
begin
  if not gs_is_host(p_pin) then raise exception 'PIN ไม่ถูกต้อง'; end if;
  delete from gs_pitches where true; delete from gs_pos where true; delete from gs_chat where true; delete from gs_designs where true; delete from gs_players where true;
  update gs_state set phase = 'lobby' where id = 1; return true;
end $$;

-- ---------- permissions: the web page (anon key) may only call these functions ----------
revoke execute on all functions in schema public from public, anon, authenticated;
grant execute on function gs_get_state(), gs_register(text,text,int,jsonb), gs_beat(int,int,int,int,bigint), gs_roster(), gs_say(text,text,text), gs_host_join(text,text,int,jsonb),
  gs_teams(), gs_my_team(text), gs_submit_design(text,text,text,text), gs_my_design(text), gs_host_designs(text), gs_host_design(text,text),
  gs_submit_stage(text,text,jsonb), gs_submit_pitch(text,jsonb), gs_my_pitch(text), gs_board(text),
  gs_host_check(text), gs_host_phase(text,text), gs_host_reset(text),
  gs_host_chat(text,boolean), gs_host_chatlog(text), gs_host_chatdel(text,bigint), gs_host_open(text,boolean), gs_host_sec(text,int,boolean) to anon, authenticated;
grant execute on function gs_phase(), gs_is_host(text), gs_can_play(text), gs_pitch_json(gs_pitches) to anon, authenticated;
