-- =====================================================================
-- Agri Story Studio · เกาะที่ 2 "Brand Expo" (สร้างแบรนด์เป็นทีม)
-- วางทั้งไฟล์ใน Supabase › SQL Editor แล้ว Run (รันซ้ำได้ ข้อมูลเดิมไม่หาย)
-- ต้องรัน supabase_setup.sql มาก่อน (ใช้ gs_is_host และรายชื่อ gs_class)
-- ค่าเริ่มต้น: เกาะนี้ "ปิด" นักศึกษาเข้าไม่ได้ อาจารย์ทดลองได้ด้วย PIN
-- =====================================================================

-- ---------- tables ----------
create table if not exists gs_b_state (
  id int primary key default 1 check (id = 1),
  open boolean not null default false,
  stage text not null default 'team'          -- team (รวมทีมอย่างเดียว) · play (อุ่นเครื่อง + Station 1–2) · expo · results
);
insert into gs_b_state (id) values (1) on conflict do nothing;

create table if not exists gs_b_teams (
  id serial primary key,
  sec int not null,
  code text unique not null,
  name text,                                   -- ชื่อทีม (จากรายชื่อ หรือว่าง)
  brief int,                                   -- เลขโจทย์ลูกค้า
  kit jsonb not null default '{}',
  kit_by jsonb not null default '{}',          -- ช่องไหนใครเขียนล่าสุด
  submitted_at timestamptz,
  created_at timestamptz not null default now()
);

create table if not exists gs_b_members (
  pid text primary key,
  name text not null,
  full_name text not null default '',
  sec int not null,
  team_id int references gs_b_teams(id) on delete set null,
  role text,
  warm int,
  tester boolean not null default false,
  joined_at timestamptz not null default now()
);

create table if not exists gs_b_guesses (
  pid text not null, team_id int not null references gs_b_teams(id) on delete cascade,
  core text not null, correct boolean not null, at timestamptz not null default now(),
  primary key (pid, team_id)
);

create table if not exists gs_b_votes (
  pid text primary key, team_id int not null references gs_b_teams(id) on delete cascade, at timestamptz not null default now()
);

alter table gs_b_members add column if not exists claimed boolean not null default true;   -- false = เพื่อนเพิ่มชื่อให้ แต่เจ้าตัวยังไม่ได้เข้าเกม
alter table gs_b_state alter column stage set default 'team';
alter table gs_b_teams add column if not exists judge jsonb;   -- คะแนนจากอาจารย์ {a,b,c,d,note}

alter table gs_b_state   enable row level security;
alter table gs_b_teams   enable row level security;
alter table gs_b_members enable row level security;
alter table gs_b_guesses enable row level security;
create table if not exists gs_b_audio (   -- เสียงรถแห่ของทีม (Section 2) · แยกตาราง เพื่อไม่ให้ข้อมูลเสียงใหญ่ติดไปกับการรีเฟรชทุกครั้ง
  team_id int primary key references gs_b_teams(id) on delete cascade,
  data text not null, by text, at timestamptz not null default now()
);
alter table gs_b_audio   enable row level security;
alter table gs_b_votes   enable row level security;
revoke all on gs_b_state, gs_b_teams, gs_b_members, gs_b_guesses, gs_b_votes, gs_b_audio from anon, authenticated;

-- ---------- helpers ----------
create or replace function gs_b_open() returns boolean language sql stable security definer set search_path = public as
$$ select open from gs_b_state where id = 1 $$;
create or replace function gs_b_stage() returns text language sql stable security definer set search_path = public as
$$ select stage from gs_b_state where id = 1 $$;

-- ช่องข้อมูลของแต่ละบทบาท
create or replace function gs_b_fields(p_role text) returns text[] language sql immutable as $$
  select case p_role
    when 'strategist' then array['target','insight1','insight2','insight3','core','second','traits']
    when 'copywriter' then array['position','story1','story2','story3','bname','tagline','voice']
    when 'designer'   then array['colors','font','imagery','logo']
    when 'presenter'  then array['intro']
    else array[]::text[] end $$;
-- ช่องที่ต้องมีก่อนส่ง
create or replace function gs_b_required() returns text[] language sql immutable as $$
  select array['target','insight1','core','position','story1','story2','story3','bname','tagline','voice','colors','font','logo','intro'] $$;

create or replace function gs_b_filled(k jsonb, f text) returns boolean language sql immutable as $$
  select case jsonb_typeof(k->f)
    when 'string' then length(trim(k->>f)) > 0
    when 'array'  then jsonb_array_length(k->f) > 0
    else false end $$;

create or replace function gs_b_me_row(p_id text) returns gs_b_members language plpgsql stable security definer set search_path = public as $$
declare m gs_b_members;
begin
  select * into m from gs_b_members where pid = p_id;
  if not found then raise exception 'ไม่พบผู้เล่น · กรุณาเข้าเกมใหม่'; end if;
  if not gs_b_open() and not m.tester then raise exception 'เกาะนี้ยังปิดอยู่ · รออาจารย์เปิดนะคะ'; end if;
  return m;
end $$;

-- ผ่านเกาะที่ 1 = ทำด่าน 1–3 ครบ
create or replace function gs_b_passed(p_id text) returns boolean language sql stable security definer set search_path = public as
$$ select coalesce((select stages ?& array['s1','s2','s3'] from gs_players where id = p_id), false) $$;
-- รหัสย่อแทนรหัสนักศึกษา (ไม่ส่งรหัสจริงของเพื่อนไปที่เครื่องนักศึกษา)
create or replace function gs_b_hid(p_id text) returns text language sql immutable as
$$ select substr(md5(p_id || 'asg-brand'), 1, 10) $$;
-- ช่วงรวมทีม: ยังทำด่านอื่นไม่ได้
create or replace function gs_b_need_play() returns void language plpgsql stable security definer set search_path = public as $$
begin if gs_b_stage() = 'team' then raise exception 'ตอนนี้เป็นช่วงรวมทีม · รออาจารย์เปิดด่านต่อไปนะคะ'; end if; end $$;

create or replace function gs_b_newcode() returns text language plpgsql volatile as $$
declare c text; a text := 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';
begin
  loop
    c := ''; for i in 1..4 loop c := c || substr(a, 1 + floor(random()*length(a))::int, 1); end loop;
    exit when not exists(select 1 from gs_b_teams where code = c);
  end loop; return c;
end $$;

-- ---------- player API ----------
create or replace function gs_b_status() returns jsonb language sql stable security definer set search_path = public as
$$ select jsonb_build_object('open', gs_b_open(), 'stage', gs_b_stage()) $$;

create or replace function gs_b_join(p_id text, p_name text, p_pin text default '') returns jsonb
language plpgsql security definer set search_path = public as $$
declare c gs_class; v_tester boolean := false; m gs_b_members; t gs_b_teams;
begin
  if p_id !~ '^\d{10}$' then raise exception 'รหัสนักศึกษาต้องเป็นตัวเลข 10 หลัก'; end if;
  if not gs_b_open() then
    if not gs_is_host(p_pin) then raise exception 'เกาะนี้ยังปิดอยู่ · รออาจารย์เปิดนะคะ'; end if;
    v_tester := true;
  end if;
  if gs_b_stage() = 'team' and not v_tester and not gs_b_passed(p_id) and p_id not like '9999%' then
    raise exception 'ช่วงนี้เปิดให้เฉพาะคนที่ผ่านเกาะที่ 1 แล้ว · ทำด่าน 1–3 ให้ครบก่อนนะคะ';
  end if;
  select * into c from gs_class where id = p_id;
  if not found then
    if p_id like '9999%' then c.full_name := 'บัญชีทดสอบ'; c.sec := case when right(p_id,1)::int % 2 = 1 then 1 else 2 end;   -- เลขท้ายคี่ = Sec 1, คู่ = Sec 2
    else raise exception 'ไม่พบรหัสนี้ในรายชื่อนักศึกษา'; end if;
  end if;
  insert into gs_b_members (pid, name, full_name, sec, tester)
  values (p_id, left(coalesce(nullif(trim(p_name),''),'นักสร้างแบรนด์'), 20), c.full_name, c.sec, v_tester)
  on conflict (pid) do update set name = excluded.name, tester = gs_b_members.tester or excluded.tester, claimed = true
  returning * into m;
  -- มีทีมในรายชื่ออยู่แล้ว (เช่น Section 2) → เข้าทีมนั้นอัตโนมัติ
  if m.team_id is null and coalesce(c.team,'') <> '' then
    select * into t from gs_b_teams where sec = c.sec and name = c.team;
    if not found then insert into gs_b_teams (sec, code, name) values (c.sec, gs_b_newcode(), c.team) returning * into t; end if;
    update gs_b_members set team_id = t.id where pid = p_id returning * into m;
  end if;
  return jsonb_build_object('ok', true, 'stage', gs_b_stage(), 'me', jsonb_build_object('id', m.pid, 'name', m.name, 'full', m.full_name, 'sec', m.sec, 'team', m.team_id, 'role', m.role, 'warm', m.warm));
end $$;

drop function if exists gs_b_team_create(text);
create or replace function gs_b_team_create(p_id text, p_name text default null) returns jsonb language plpgsql security definer set search_path = public as $$
declare m gs_b_members := gs_b_me_row(p_id); t gs_b_teams; n text := nullif(btrim(coalesce(p_name,'')), '');
begin
  if m.team_id is not null then raise exception 'คุณมีทีมอยู่แล้ว'; end if;
  if gs_b_stage() in ('expo','results') then raise exception 'ปิดการรวมทีมแล้ว'; end if;
  if n is not null then
    if length(n) > 24 then raise exception 'ชื่อทีมยาวเกินไป (ไม่เกิน 24 ตัวอักษร)'; end if;
    if exists(select 1 from gs_b_teams where sec = m.sec and lower(name) = lower(n)) then raise exception 'มีทีมใช้ชื่อนี้แล้ว ลองชื่ออื่นนะ'; end if;
  end if;
  insert into gs_b_teams (sec, code, name) values (m.sec, gs_b_newcode(), n) returning * into t;
  update gs_b_members set team_id = t.id where pid = p_id;
  return jsonb_build_object('team', t.id, 'code', t.code);
end $$;

create or replace function gs_b_team_rename(p_id text, p_name text) returns boolean language plpgsql security definer set search_path = public as $$
declare m gs_b_members := gs_b_me_row(p_id); n text := btrim(coalesce(p_name,''));
begin
  if m.team_id is null then raise exception 'ยังไม่มีทีม'; end if;
  if gs_b_stage() = 'results' then raise exception 'ปิดรับงานแล้ว'; end if;
  if n = '' then raise exception 'ใส่ชื่อทีมด้วยนะ'; end if;
  if length(n) > 24 then raise exception 'ชื่อทีมยาวเกินไป (ไม่เกิน 24 ตัวอักษร)'; end if;
  if exists(select 1 from gs_b_teams where sec = m.sec and lower(name) = lower(n) and id <> m.team_id) then raise exception 'มีทีมใช้ชื่อนี้แล้ว ลองชื่ออื่นนะ'; end if;
  update gs_b_teams set name = n where id = m.team_id; return true;
end $$;

-- รายชื่อเพื่อนใน Section เดียวกัน (ให้จิ้มเลือกเข้าทีม) · ไม่ส่งรหัสนักศึกษาจริง
create or replace function gs_b_roster(p_id text) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare m gs_b_members := gs_b_me_row(p_id);
begin
  return coalesce((select jsonb_agg(jsonb_build_object('h', gs_b_hid(c.id), 'name', c.full_name, 'team', x.team_id, 'tname', t.name,
           'me', c.id = p_id, 'passed', gs_b_passed(c.id)) order by c.full_name)
    from gs_class c left join gs_b_members x on x.pid = c.id left join gs_b_teams t on t.id = x.team_id
    where c.sec = m.sec), '[]'::jsonb);
end $$;

create or replace function gs_b_team_add(p_id text, p_h text) returns boolean language plpgsql security definer set search_path = public as $$
declare m gs_b_members := gs_b_me_row(p_id); t gs_b_teams; c gs_class; x gs_b_members;
begin
  if gs_b_stage() in ('expo','results') then raise exception 'ปิดการรวมทีมแล้ว'; end if;
  if m.team_id is null then raise exception 'สร้างทีมก่อนนะ'; end if;
  select * into t from gs_b_teams where id = m.team_id for update;
  if t.submitted_at is not null then raise exception 'ทีมส่งแบรนด์ไปแล้ว เพิ่มคนไม่ได้'; end if;
  select * into c from gs_class where gs_b_hid(id) = p_h and sec = m.sec;
  if not found then raise exception 'ไม่พบชื่อนี้ใน Section ของคุณ'; end if;
  select * into x from gs_b_members where pid = c.id;
  if found and x.team_id is not null then
    if x.team_id = t.id then return true; end if;
    raise exception 'คนนี้มีทีมอยู่แล้ว · ให้เพื่อนกด “ออกจากทีม” ก่อนนะ';
  end if;
  if (select count(*) from gs_b_members where team_id = t.id) >= 15 then raise exception 'ทีมเต็มแล้ว (15 คน)'; end if;
  if found then update gs_b_members set team_id = t.id, role = null where pid = c.id;
  else insert into gs_b_members (pid, name, full_name, sec, team_id, claimed) values (c.id, left(c.full_name, 20), c.full_name, c.sec, t.id, false);
  end if;
  return true;
end $$;

-- เอาออกจากทีม: ออกเองได้เสมอ · เอาคนที่เจ้าตัวยังไม่ได้เข้าเกมออกได้ (เพิ่มผิดคน) · ทีมที่ส่งแล้วแก้ไม่ได้
create or replace function gs_b_team_remove(p_id text, p_h text) returns boolean language plpgsql security definer set search_path = public as $$
declare m gs_b_members := gs_b_me_row(p_id); x gs_b_members; t gs_b_teams;
begin
  if m.team_id is null then return true; end if;
  select * into t from gs_b_teams where id = m.team_id for update;
  if t.submitted_at is not null then raise exception 'ทีมส่งแบรนด์ไปแล้ว แก้สมาชิกไม่ได้'; end if;
  select * into x from gs_b_members where team_id = m.team_id and gs_b_hid(pid) = p_h;
  if not found then return true; end if;
  if x.pid <> p_id and x.claimed then raise exception 'ให้เจ้าตัวกด “ออกจากทีม” เองนะ'; end if;
  if x.claimed then update gs_b_members set team_id = null, role = null where pid = x.pid;
  else delete from gs_b_members where pid = x.pid; end if;
  if not exists(select 1 from gs_b_members where team_id = t.id) then delete from gs_b_teams where id = t.id; end if;
  return true;
end $$;

create or replace function gs_b_team_join(p_id text, p_code text) returns jsonb language plpgsql security definer set search_path = public as $$
declare m gs_b_members := gs_b_me_row(p_id); t gs_b_teams; old gs_b_teams;
begin
  select * into t from gs_b_teams where code = upper(trim(p_code));
  if not found then raise exception 'ไม่พบรหัสทีมนี้'; end if;
  if t.sec <> m.sec then raise exception 'ทีมนี้อยู่คนละ Section'; end if;
  if t.submitted_at is not null then raise exception 'ทีมนี้ส่งแบรนด์ไปแล้ว'; end if;
  if (select count(*) from gs_b_members where team_id = t.id) >= 15 then raise exception 'ทีมนี้เต็มแล้ว (15 คน)'; end if;
  if m.team_id is not null then
    select * into old from gs_b_teams where id = m.team_id;
    if old.submitted_at is not null then raise exception 'ทีมเดิมของคุณส่งแบรนด์ไปแล้ว ย้ายทีมไม่ได้'; end if;
  end if;
  update gs_b_members set team_id = t.id, role = null where pid = p_id;
  return jsonb_build_object('team', t.id, 'code', t.code);
end $$;

create or replace function gs_b_role(p_id text, p_role text) returns boolean language plpgsql security definer set search_path = public as $$
declare m gs_b_members := gs_b_me_row(p_id);
begin
  perform gs_b_need_play();
  if p_role not in ('strategist','copywriter','designer','presenter','researcher','storyteller','logomaker') then raise exception 'บทบาทไม่ถูกต้อง'; end if;
  if p_role in ('researcher','storyteller','logomaker') and m.sec <> 2 then raise exception 'บทบาทนี้ยังไม่เปิดใน Section นี้'; end if;   -- 3 บทบาทใหม่ใช้เฉพาะ Section 2
  update gs_b_members set role = p_role where pid = p_id; return true;
end $$;

create or replace function gs_b_draw(p_id text, p_n int) returns int language plpgsql security definer set search_path = public as $$
declare m gs_b_members := gs_b_me_row(p_id); t gs_b_teams; b int;
begin
  perform gs_b_need_play();
  if m.team_id is null then raise exception 'ยังไม่มีทีม'; end if;
  select * into t from gs_b_teams where id = m.team_id for update;
  if t.brief is not null then return t.brief; end if;
  select x into b from generate_series(1, greatest(1,p_n)) x
   where x not in (select brief from gs_b_teams where sec = t.sec and brief is not null)
   order by random() limit 1;
  if b is null then b := 1 + floor(random()*greatest(1,p_n))::int; end if;
  update gs_b_teams set brief = b where id = t.id; return b;
end $$;

create or replace function gs_b_team(p_id text) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare m gs_b_members := gs_b_me_row(p_id); t gs_b_teams;
begin
  if m.team_id is null then return jsonb_build_object('team', null, 'stage', gs_b_stage(), 'open', gs_b_open(),
    'me', jsonb_build_object('id', m.pid, 'name', m.name, 'sec', m.sec, 'role', m.role, 'warm', m.warm)); end if;
  select * into t from gs_b_teams where id = m.team_id;
  return jsonb_build_object('stage', gs_b_stage(), 'open', gs_b_open(),
    'team', jsonb_build_object('id', t.id, 'code', t.code, 'name', t.name, 'brief', t.brief, 'kit', t.kit, 'by', t.kit_by, 'submitted', t.submitted_at is not null, 'audio', exists(select 1 from gs_b_audio a where a.team_id = t.id)),
    'members', (select coalesce(jsonb_agg(jsonb_build_object('id', pid, 'h', gs_b_hid(pid), 'name', name, 'role', role, 'claimed', claimed) order by joined_at), '[]') from gs_b_members where team_id = t.id),
    'me', jsonb_build_object('id', m.pid, 'name', m.name, 'sec', m.sec, 'role', m.role, 'warm', m.warm, 'warmkey', case when m.warm is not null then to_jsonb(gs_b_warmkey()) end));
end $$;

create or replace function gs_b_set(p_id text, p_field text, p_value jsonb) returns boolean language plpgsql security definer set search_path = public as $$
declare m gs_b_members := gs_b_me_row(p_id); t gs_b_teams; allowed text[] := array['target','insight1','insight2','insight3','core','second','traits','position','story1','story2','story3','bname','tagline','voice','colors','font','imagery','logo','intro'];
begin
  perform gs_b_need_play();
  if gs_b_stage() = 'results' then raise exception 'ปิดรับงานแล้ว'; end if;
  if not (p_field = any(allowed)) then raise exception 'ช่องข้อมูลไม่ถูกต้อง'; end if;
  if m.team_id is null then raise exception 'ยังไม่มีทีม'; end if;
  if length(p_value::text) > (case when p_field = 'logo' then 400000 else 1500 end) then raise exception 'ข้อมูลยาวเกินไป'; end if;
  select * into t from gs_b_teams where id = m.team_id for update;
  if t.submitted_at is not null then raise exception 'ทีมส่งแบรนด์ไปแล้ว แก้ไม่ได้'; end if;
  update gs_b_teams set kit = kit || jsonb_build_object(p_field, p_value),
                        kit_by = kit_by || jsonb_build_object(p_field, p_id) where id = t.id;
  return true;
end $$;

create or replace function gs_b_submit(p_id text) returns boolean language plpgsql security definer set search_path = public as $$
declare m gs_b_members := gs_b_me_row(p_id); t gs_b_teams; miss text[];
begin
  perform gs_b_need_play();
  if gs_b_stage() = 'results' then raise exception 'ปิดรับงานแล้ว'; end if;
  select * into t from gs_b_teams where id = m.team_id for update;
  if not found then raise exception 'ยังไม่มีทีม'; end if;
  if t.submitted_at is not null then return true; end if;
  if coalesce(btrim(t.name),'') = '' then raise exception 'ทีมยังไม่ได้ตั้งชื่อ · ไปตั้งที่แท็บ “ทีม” ก่อนนะ'; end if;
  select array_agg(f) into miss from unnest(gs_b_required()) f where not gs_b_filled(t.kit, f);
  if miss is not null then raise exception 'ยังขาด %', array_to_string(miss, ', '); end if;
  update gs_b_teams set submitted_at = now() where id = t.id; return true;
end $$;

create or replace function gs_b_warmkey() returns text[] language sql immutable as
$$ select array['hero','innocent','explorer','sage','creator','jester','caregiver','ruler','everyman','magician'] $$;

drop function if exists gs_b_warm(text,jsonb);
create or replace function gs_b_warm(p_id text, p_ans jsonb) returns jsonb language plpgsql security definer set search_path = public as $$
declare m gs_b_members := gs_b_me_row(p_id); k text[] := gs_b_warmkey(); s int := 0;
begin
  -- อุ่นเครื่องทำได้ตั้งแต่ก่อนรวมทีม (ไม่ต้องรอขั้น play) · ปิดเมื่อเปิด Expo แล้วก็ยังดูผลเดิมได้
  if m.warm is null then
    for i in 1..array_length(k,1) loop if (p_ans->>(i-1)) = k[i] then s := s + 10; end if; end loop;
    update gs_b_members set warm = s where pid = p_id;
  else s := m.warm; end if;
  return jsonb_build_object('score', s, 'key', to_jsonb(k));
end $$;

-- บูธใน Expo (ซ่อน Archetype ที่ทีมเลือก จนกว่าจะทายแล้ว)
create or replace function gs_b_booths(p_id text) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare m gs_b_members := gs_b_me_row(p_id);
begin
  return jsonb_build_object('stage', gs_b_stage(),
    'vote', (select team_id from gs_b_votes where pid = p_id),
    'booths', (select coalesce(jsonb_agg(jsonb_build_object(
        'id', t.id, 'brief', t.brief, 'mine', t.id = m.team_id,
        'kit', t.kit - 'core' - 'second', 'audio', exists(select 1 from gs_b_audio a where a.team_id = t.id),
        'guess', g.core, 'correct', g.correct,
        'core', case when g.pid is not null or t.id = m.team_id then t.kit->>'core' end
      ) order by t.submitted_at), '[]')
      from gs_b_teams t left join gs_b_guesses g on g.team_id = t.id and g.pid = p_id
      where t.sec = m.sec and t.submitted_at is not null),
    'guessed', (select count(*) from gs_b_guesses where pid = p_id));
end $$;

create or replace function gs_b_guess(p_id text, p_team int, p_core text) returns jsonb language plpgsql security definer set search_path = public as $$
declare m gs_b_members := gs_b_me_row(p_id); t gs_b_teams; g gs_b_guesses;
begin
  if gs_b_stage() <> 'expo' then raise exception 'Brand Expo ยังไม่เปิด'; end if;
  select * into t from gs_b_teams where id = p_team and submitted_at is not null;
  if not found or t.sec <> m.sec then raise exception 'ไม่พบบูธนี้'; end if;
  if t.id = m.team_id then raise exception 'ทายบูธทีมตัวเองไม่ได้นะ'; end if;
  insert into gs_b_guesses (pid, team_id, core, correct) values (p_id, t.id, p_core, p_core = t.kit->>'core')
  on conflict (pid, team_id) do nothing;
  select * into g from gs_b_guesses where pid = p_id and team_id = t.id;
  return jsonb_build_object('correct', g.correct, 'core', t.kit->>'core', 'second', t.kit->>'second');
end $$;

create or replace function gs_b_vote(p_id text, p_team int) returns boolean language plpgsql security definer set search_path = public as $$
declare m gs_b_members := gs_b_me_row(p_id); t gs_b_teams;
begin
  if gs_b_stage() <> 'expo' then raise exception 'Brand Expo ยังไม่เปิด'; end if;
  select * into t from gs_b_teams where id = p_team and submitted_at is not null;
  if not found or t.sec <> m.sec then raise exception 'ไม่พบบูธนี้'; end if;
  if t.id = m.team_id then raise exception 'โหวตทีมตัวเองไม่ได้นะ'; end if;
  insert into gs_b_votes (pid, team_id) values (p_id, t.id) on conflict (pid) do update set team_id = excluded.team_id, at = now();
  return true;
end $$;

-- ---------- host API ----------
create or replace function gs_b_host_open(p_pin text, p_on boolean) returns boolean language plpgsql security definer set search_path = public as $$
begin
  if not gs_is_host(p_pin) then raise exception 'PIN ไม่ถูกต้อง'; end if;
  update gs_b_state set open = p_on where id = 1; return p_on;
end $$;

create or replace function gs_b_host_stage(p_pin text, p_stage text) returns text language plpgsql security definer set search_path = public as $$
begin
  if not gs_is_host(p_pin) then raise exception 'PIN ไม่ถูกต้อง'; end if;
  if p_stage not in ('team','play','expo','results') then raise exception 'ขั้นไม่ถูกต้อง'; end if;
  update gs_b_state set stage = p_stage where id = 1; return p_stage;
end $$;

create or replace function gs_b_host_move(p_pin text, p_pid text, p_team int) returns boolean language plpgsql security definer set search_path = public as $$
declare c gs_class; t gs_b_teams; x gs_b_members; old int;
begin
  if not gs_is_host(p_pin) then raise exception 'PIN ไม่ถูกต้อง'; end if;
  select * into x from gs_b_members where pid = p_pid;
  if found then old := x.team_id; end if;
  if p_team is null then
    if found then if x.claimed then update gs_b_members set team_id = null, role = null where pid = p_pid; else delete from gs_b_members where pid = p_pid; end if; end if;
  else
    select * into t from gs_b_teams where id = p_team; if not found then raise exception 'ไม่พบทีม'; end if;
    select * into c from gs_class where id = p_pid; if not found then raise exception 'ไม่พบนักศึกษา'; end if;
    if c.sec <> t.sec then raise exception 'คนละ Section'; end if;
    if (select count(*) from gs_b_members where team_id = t.id and pid <> p_pid) >= 15 then raise exception 'ทีมเต็มแล้ว (15 คน)'; end if;
    if found and x.pid is not null then update gs_b_members set team_id = t.id, role = null where pid = p_pid;
    else insert into gs_b_members (pid, name, full_name, sec, team_id, claimed) values (c.id, left(c.full_name, 20), c.full_name, c.sec, t.id, false); end if;
  end if;
  if old is not null then delete from gs_b_teams where id = old and not exists(select 1 from gs_b_members where team_id = old); end if;
  return true;
end $$;

create or replace function gs_b_host_rename(p_pin text, p_team int, p_name text) returns boolean language plpgsql security definer set search_path = public as $$
declare n text := btrim(coalesce(p_name,'')); t gs_b_teams;
begin
  if not gs_is_host(p_pin) then raise exception 'PIN ไม่ถูกต้อง'; end if;
  select * into t from gs_b_teams where id = p_team; if not found then raise exception 'ไม่พบทีม'; end if;
  if n = '' or length(n) > 24 then raise exception 'ชื่อทีมต้องมี 1–24 ตัวอักษร'; end if;
  if exists(select 1 from gs_b_teams where sec = t.sec and lower(name) = lower(n) and id <> t.id) then raise exception 'มีทีมใช้ชื่อนี้แล้ว'; end if;
  update gs_b_teams set name = n where id = t.id; return true;
end $$;

create or replace function gs_b_board(p_pin text) returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not gs_is_host(p_pin) then raise exception 'PIN ไม่ถูกต้อง'; end if;
  return jsonb_build_object('open', gs_b_open(), 'stage', gs_b_stage(),
    'teams', (select coalesce(jsonb_agg(jsonb_build_object(
        'id', t.id, 'sec', t.sec, 'code', t.code, 'name', t.name, 'brief', t.brief, 'kit', t.kit, 'by', t.kit_by,
        'submitted', t.submitted_at, 'judge', t.judge, 'audio', exists(select 1 from gs_b_audio a where a.team_id = t.id),
        'filled', (select count(*) from unnest(gs_b_required()) f where gs_b_filled(t.kit, f)),
        'required', array_length(gs_b_required(), 1),
        'guesses', (select count(*) from gs_b_guesses g where g.team_id = t.id),
        'right', (select count(*) from gs_b_guesses g where g.team_id = t.id and g.correct),
        'votes', (select count(*) from gs_b_votes v where v.team_id = t.id)
      ) order by t.id), '[]') from gs_b_teams t),
    'unassigned', (select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'full', c.full_name, 'sec', c.sec, 'passed', gs_b_passed(c.id)) order by c.sec, c.id), '[]')
      from gs_class c where not exists(select 1 from gs_b_members x where x.pid = c.id and x.team_id is not null)),
    'members', (select coalesce(jsonb_agg(jsonb_build_object(
        'id', m.pid, 'claimed', m.claimed, 'name', m.name, 'full', m.full_name, 'sec', m.sec, 'team', m.team_id, 'role', m.role, 'warm', m.warm, 'tester', m.tester,
        'guesses', (select count(*) from gs_b_guesses g where g.pid = m.pid),
        'right', (select count(*) from gs_b_guesses g where g.pid = m.pid and g.correct),
        'voted', exists(select 1 from gs_b_votes v where v.pid = m.pid)
      ) order by m.sec, m.team_id, m.pid), '[]') from gs_b_members m));
end $$;

-- อาจารย์ให้คะแนนงานทีม: a=กลยุทธ์ /30 · b=แนวคิดและเรื่องเล่า /30 · c=งานออกแบบ /30 · d=การนำเสนอ /10
create or replace function gs_b_host_judge(p_pin text, p_team int, p_a int, p_b int, p_c int, p_d int, p_note text default '') returns boolean language plpgsql security definer set search_path = public as $$
begin
  if not gs_is_host(p_pin) then raise exception 'PIN ไม่ถูกต้อง'; end if;
  if p_a not between 0 and 30 or p_b not between 0 and 30 or p_c not between 0 and 30 or p_d not between 0 and 10 then raise exception 'คะแนนเกินช่วงที่กำหนด'; end if;
  update gs_b_teams set judge = jsonb_build_object('a', p_a, 'b', p_b, 'c', p_c, 'd', p_d, 'note', left(coalesce(p_note,''), 500)) where id = p_team;
  if not found then raise exception 'ไม่พบทีม'; end if; return true;
end $$;

create or replace function gs_b_host_reset(p_pin text) returns boolean language plpgsql security definer set search_path = public as $$
begin
  if not gs_is_host(p_pin) then raise exception 'PIN ไม่ถูกต้อง'; end if;
  delete from gs_b_votes; delete from gs_b_guesses; delete from gs_b_members; delete from gs_b_teams;
  update gs_b_state set stage = 'team' where id = 1; return true;
end $$;

-- ---------- เสียงรถแห่ (ทุก Section · ไม่บังคับ) ----------
create or replace function gs_b_audio_set(p_id text, p_data text) returns boolean language plpgsql security definer set search_path = public as $$
declare m gs_b_members := gs_b_me_row(p_id); t gs_b_teams;
begin
  perform gs_b_need_play();
  if gs_b_stage() = 'results' then raise exception 'ปิดรับงานแล้ว'; end if;
  if m.team_id is null then raise exception 'ยังไม่มีทีม'; end if;
  select * into t from gs_b_teams where id = m.team_id for update;   -- เพิ่ม/เปลี่ยนเสียงได้แม้ส่งแบรนด์แล้ว (เป็นส่วนเสริม ไม่กระทบงานหลัก) จนกว่าจะปิดงาน
  if coalesce(p_data,'') = '' then delete from gs_b_audio where team_id = t.id; return true; end if;
  if p_data !~ '^data:audio/(wav|x-wav|wave);base64,' then raise exception 'รูปแบบเสียงไม่ถูกต้อง'; end if;
  if length(p_data) > 320000 then raise exception 'เสียงยาวเกินไป (ไม่เกิน 12 วินาที)'; end if;
  insert into gs_b_audio (team_id, data, by) values (t.id, p_data, p_id)
  on conflict (team_id) do update set data = excluded.data, by = excluded.by, at = now();
  return true;
end $$;

-- ฟังเสียง: ทีมตัวเองฟังได้ตลอด · บูธอื่นฟังได้เมื่อส่งแล้ว + เปิด Expo + Section เดียวกัน
create or replace function gs_b_audio_get(p_id text, p_team int) returns text language plpgsql stable security definer set search_path = public as $$
declare m gs_b_members := gs_b_me_row(p_id); t gs_b_teams; d text;
begin
  select * into t from gs_b_teams where id = p_team;
  if not found then raise exception 'ไม่พบบูธนี้'; end if;
  if t.id <> m.team_id and not (t.sec = m.sec and t.submitted_at is not null and gs_b_stage() in ('expo','results')) then raise exception 'ยังฟังเสียงนี้ไม่ได้'; end if;
  select data into d from gs_b_audio where team_id = t.id;
  return d;
end $$;

create or replace function gs_b_host_audio(p_pin text, p_team int) returns text language plpgsql stable security definer set search_path = public as $$
begin
  if not gs_is_host(p_pin) then raise exception 'PIN ไม่ถูกต้อง'; end if;
  return (select data from gs_b_audio where team_id = p_team);
end $$;

-- อวตารของตัวเองจากเกาะ 1 (ใช้เดินในลานงาน Expo)
create or replace function gs_b_my_av(p_id text) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare m gs_b_members := gs_b_me_row(p_id);
begin return (select av from gs_players where id = m.pid); end $$;

-- ---------- grants ----------
revoke all on function gs_b_open(), gs_b_stage(), gs_b_fields(text), gs_b_required(), gs_b_filled(jsonb,text), gs_b_me_row(text), gs_b_newcode(), gs_b_warmkey(),
  gs_b_status(), gs_b_join(text,text,text), gs_b_team_join(text,text), gs_b_role(text,text), gs_b_draw(text,int),
  gs_b_team(text), gs_b_set(text,text,jsonb), gs_b_submit(text), gs_b_warm(text,jsonb), gs_b_booths(text), gs_b_guess(text,int,text),
  gs_b_vote(text,int), gs_b_host_open(text,boolean), gs_b_host_stage(text,text), gs_b_board(text), gs_b_host_reset(text),
  gs_b_passed(text), gs_b_hid(text), gs_b_need_play(), gs_b_team_create(text,text), gs_b_team_rename(text,text), gs_b_roster(text), gs_b_team_add(text,text), gs_b_team_remove(text,text),
  gs_b_host_move(text,text,int), gs_b_host_rename(text,int,text), gs_b_host_judge(text,int,int,int,int,int,text),
  gs_b_audio_set(text,text), gs_b_audio_get(text,int), gs_b_host_audio(text,int), gs_b_my_av(text) from public;
grant execute on function gs_b_status(), gs_b_join(text,text,text), gs_b_team_create(text,text), gs_b_team_rename(text,text), gs_b_roster(text), gs_b_team_add(text,text), gs_b_team_remove(text,text), gs_b_host_move(text,text,int), gs_b_host_rename(text,int,text), gs_b_host_judge(text,int,int,int,int,int,text), gs_b_team_join(text,text), gs_b_role(text,text),
  gs_b_draw(text,int), gs_b_team(text), gs_b_set(text,text,jsonb), gs_b_submit(text), gs_b_warm(text,jsonb), gs_b_booths(text),
  gs_b_guess(text,int,text), gs_b_vote(text,int), gs_b_host_open(text,boolean), gs_b_host_stage(text,text), gs_b_board(text),
  gs_b_host_reset(text), gs_b_audio_set(text,text), gs_b_audio_get(text,int), gs_b_host_audio(text,int), gs_b_my_av(text) to anon, authenticated;
