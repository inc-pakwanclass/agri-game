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

create table if not exists gs_players (
  id text primary key,
  slot serial unique,
  name text not null,
  grp int not null,
  av jsonb not null default '{}',
  items jsonb not null default '{}',
  stages jsonb not null default '{}',
  points int not null default 0,
  joined_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create unlogged table if not exists gs_pos (
  slot int primary key,
  x int not null, y int not null, d smallint not null default 1,
  t timestamptz not null default now()
);
create table if not exists gs_pitches (
  grp int primary key,
  brand text, quad text, fmt text, plat text, hook text,
  story jsonb, score int, by_name text,
  t timestamptz not null default now()
);
create table if not exists gs_votes (
  voter_id text primary key,
  grp int not null,
  t timestamptz not null default now()
);

alter table gs_state   enable row level security;
alter table gs_players enable row level security;
alter table gs_pos     enable row level security;
alter table gs_pitches enable row level security;
alter table gs_votes   enable row level security;
revoke all on gs_state, gs_players, gs_pos, gs_pitches, gs_votes from anon, authenticated;

-- ---------- helpers ----------
create or replace function gs_phase() returns text language sql stable security definer set search_path = public as
$$ select phase from gs_state where id = 1 $$;

create or replace function gs_is_host(p_pin text) returns boolean language sql stable security definer set search_path = public as
$$ select exists(select 1 from gs_state where id = 1 and pin = coalesce(p_pin,'')) $$;

-- ---------- player API ----------
create or replace function gs_get_state() returns jsonb language sql stable security definer set search_path = public as
$$ select jsonb_build_object('phase', gs_phase()) $$;

create or replace function gs_register(p_id text, p_name text, p_grp int, p_av jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare r gs_players;
begin
  if p_id !~ '^\d{10}$' then raise exception 'รหัสนักศึกษาไม่ถูกต้อง'; end if;
  if p_grp < 1 or p_grp > 12 then raise exception 'กลุ่มไม่ถูกต้อง'; end if;
  insert into gs_players (id, name, grp, av)
  values (p_id, left(coalesce(p_name,''), 80), p_grp, coalesce(p_av, '{}'::jsonb))
  on conflict (id) do update set name = excluded.name, grp = excluded.grp, av = excluded.av, updated_at = now()
  returning * into r;
  return jsonb_build_object('ok', true, 'phase', gs_phase(),
    'player', jsonb_build_object('id', r.id, 'slot', r.slot, 'name', r.name, 'group', r.grp, 'av', r.av, 'items', r.items, 'stages', r.stages, 'points', r.points));
end $$;

-- send my position, get everyone else's in one compact string: "phase#slot,x,y,d;slot,x,y,d;..."
create or replace function gs_beat(p_slot int, p_x int, p_y int, p_d int)
returns text language plpgsql security definer set search_path = public as $$
declare s text;
begin
  insert into gs_pos (slot, x, y, d, t) values (p_slot, greatest(0,least(2000,p_x)), greatest(0,least(1250,p_y)), case when p_d < 0 then -1 else 1 end, now())
  on conflict (slot) do update set x = excluded.x, y = excluded.y, d = excluded.d, t = now();
  select string_agg(slot || ',' || x || ',' || y || ',' || d, ';') into s
    from gs_pos where slot <> p_slot and t > now() - interval '45 seconds';
  return gs_phase() || '#' || coalesce(s, '');
end $$;

-- who is who (names/groups/avatars of people active recently)
create or replace function gs_roster() returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object('s', p.slot, 'n', p.name, 'g', p.grp, 'a', p.av)), '[]'::jsonb)
  from gs_players p join gs_pos q on q.slot = p.slot where q.t > now() - interval '120 seconds'
$$;

create or replace function gs_submit_stage(p_id text, p_stage text, p_items jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare r gs_players; qs int[]; q int; pts int := 0; v int; newitems jsonb;
begin
  qs := case p_stage when 's1' then array[1,2,3] when 's2' then array[4,5,6] when 's3' then array[7,8,9,10] else null end;
  if qs is null then raise exception 'ด่านไม่ถูกต้อง'; end if;
  select * into r from gs_players where id = p_id for update;
  if not found then raise exception 'ไม่พบผู้เล่น'; end if;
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

create or replace function gs_submit_pitch(p jsonb) returns jsonb language plpgsql security definer set search_path = public as $$
declare g int := (p->>'group')::int; ex gs_pitches;
begin
  if gs_phase() <> 'team' then raise exception 'ภารกิจทีมปิดรับแล้ว'; end if;
  if g < 1 or g > 12 then raise exception 'กลุ่มไม่ถูกต้อง'; end if;
  insert into gs_pitches (grp, brand, quad, fmt, plat, hook, story, score, by_name)
  values (g, left(p->>'brand',60), left(p->>'quad',20), left(p->>'fmt',20), left(p->>'plat',20), left(p->>'hook',100),
          coalesce(p->'story','[]'::jsonb), greatest(0, least(100, coalesce((p->>'score')::int,0))), left(p->>'by',80))
  on conflict (grp) do nothing;
  if not found then
    select * into ex from gs_pitches where grp = g;
    return jsonb_build_object('ok', false, 'existing', gs_pitch_json(ex));
  end if;
  return jsonb_build_object('ok', true);
end $$;

create or replace function gs_get_pitches() returns jsonb language sql stable security definer set search_path = public as
$$ select coalesce(jsonb_agg(gs_pitch_json(p) order by p.grp), '[]'::jsonb) from gs_pitches p $$;

create or replace function gs_vote(p_voter text, p_grp int) returns jsonb language plpgsql security definer set search_path = public as $$
declare mg int; ex int;
begin
  if gs_phase() <> 'vote' then raise exception 'ยังไม่เปิดโหวต'; end if;
  select grp into mg from gs_players where id = p_voter;
  if mg is null then raise exception 'ไม่พบผู้เล่น'; end if;
  if mg = p_grp then raise exception 'โหวตทีมตัวเองไม่ได้'; end if;
  insert into gs_votes (voter_id, grp) values (p_voter, p_grp) on conflict (voter_id) do nothing;
  if not found then select grp into ex from gs_votes where voter_id = p_voter; return jsonb_build_object('ok', false, 'already', ex); end if;
  return jsonb_build_object('ok', true);
end $$;

-- leaderboard: host (correct PIN) gets everything; students get names/groups/points only
create or replace function gs_board(p_pin text) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare host boolean := gs_is_host(p_pin); res jsonb;
begin
  res := jsonb_build_object('phase', gs_phase(), 'pitches', gs_get_pitches());
  if host then
    res := res || jsonb_build_object(
      'players', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'slot', slot, 'name', name, 'group', grp, 'av', av, 'items', items, 'stages', stages, 'points', points)), '[]'::jsonb) from gs_players),
      'votes',   (select coalesce(jsonb_object_agg(voter_id, grp), '{}'::jsonb) from gs_votes),
      'pos',     (select coalesce(jsonb_agg(jsonb_build_object('id', q.slot, 'x', q.x, 'y', q.y, 'name', p.name, 'group', p.grp, 'av', p.av)), '[]'::jsonb)
                    from gs_pos q join gs_players p on p.slot = q.slot where q.t > now() - interval '45 seconds'));
  else
    res := res || jsonb_build_object(
      'players', (select coalesce(jsonb_agg(jsonb_build_object('id', 'p'||slot, 'name', name, 'group', grp, 'points', points)), '[]'::jsonb) from gs_players),
      'votes',   (select coalesce(jsonb_object_agg('v'||row_number, grp), '{}'::jsonb) from (select grp, row_number() over () from gs_votes) v));
  end if;
  return res;
end $$;

-- ---------- host API ----------
create or replace function gs_host_check(p_pin text) returns boolean language sql stable security definer set search_path = public as
$$ select gs_is_host(p_pin) $$;

create or replace function gs_host_phase(p_pin text, p_phase text) returns boolean language plpgsql security definer set search_path = public as $$
begin
  if not gs_is_host(p_pin) then raise exception 'PIN ไม่ถูกต้อง'; end if;
  if p_phase not in ('lobby','solo','team','vote','results') then raise exception 'phase ไม่ถูกต้อง'; end if;
  update gs_state set phase = p_phase where id = 1; return true;
end $$;

create or replace function gs_host_reset(p_pin text) returns boolean language plpgsql security definer set search_path = public as $$
begin
  if not gs_is_host(p_pin) then raise exception 'PIN ไม่ถูกต้อง'; end if;
  delete from gs_votes where true; delete from gs_pitches where true; delete from gs_pos where true; delete from gs_players where true;
  update gs_state set phase = 'lobby' where id = 1; return true;
end $$;

-- ---------- permissions: the web page (anon key) may only call these functions ----------
revoke execute on all functions in schema public from public, anon, authenticated;
grant execute on function gs_get_state(), gs_register(text,text,int,jsonb), gs_beat(int,int,int,int), gs_roster(),
  gs_submit_stage(text,text,jsonb), gs_submit_pitch(jsonb), gs_get_pitches(), gs_vote(text,int), gs_board(text),
  gs_host_check(text), gs_host_phase(text,text), gs_host_reset(text) to anon, authenticated;
grant execute on function gs_phase(), gs_is_host(text), gs_pitch_json(gs_pitches) to anon, authenticated;
