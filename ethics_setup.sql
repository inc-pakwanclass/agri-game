-- =====================================================================
-- Agri Story Studio · เกาะที่ 3 "Agri Ethics Arena" (ศึกหัวใจจริยธรรม)
-- วางทั้งไฟล์ใน Supabase › SQL Editor แล้ว Run (รันซ้ำได้ ข้อมูลเดิมไม่หาย)
-- ต้องรัน supabase_setup.sql และ brand_setup.sql มาก่อน (ใช้ทีมจากเกาะ 2, gs_is_host, gs_class, gs_players)
-- ค่าเริ่มต้น: เกาะนี้ "ปิด" นักศึกษาเข้าไม่ได้ อาจารย์ทดลองได้ด้วย PIN
-- stage: lobby · spin · deal (แจกการ์ด+เตรียม 8 นาที) · court · audit · code · vote · exit · done
-- =====================================================================

create table if not exists gs_e_state (
  id int primary key default 1 check (id = 1),
  open boolean not null default false,
  stage text not null default 'lobby',
  round_id int,
  prep_until timestamptz,
  winners jsonb not null default '{}'
);
insert into gs_e_state (id) values (1) on conflict do nothing;

create table if not exists gs_e_team (
  team_id int primary key references gs_b_teams(id) on delete cascade,
  hearts int not null default 5 check (hearts between 0 and 5),
  shield int not null default 0 check (shield between 0 and 3),
  fixes int not null default 0,
  card int,
  prep text not null default '',
  code jsonb not null default '[]',
  proud int,
  recover text,
  recover_ok boolean not null default false
);

create table if not exists gs_e_member (pid text primary key, role int);

create unlogged table if not exists gs_e_pres (
  pid text primary key, hid text not null, x int not null, y int not null, d int not null default 1, at timestamptz not null default now()
);
create index if not exists gs_e_pres_at on gs_e_pres (at);

create table if not exists gs_e_spin (
  pid text not null, ad int not null check (ad between 1 and 5), color text not null check (color in ('g','y','r')),
  primary key (pid, ad)
);

create table if not exists gs_e_court (
  id serial primary key,
  sec int not null,
  card int not null,
  plaintiff int not null references gs_b_teams(id) on delete cascade,
  defense int not null references gs_b_teams(id) on delete cascade,
  status text not null default 'argue',        -- argue · vote · closed
  result jsonb,
  created_at timestamptz not null default now()
);

create table if not exists gs_e_jury (
  round_id int not null references gs_e_court(id) on delete cascade,
  pid text not null, side text not null check (side in ('p','d')), q int not null check (q between 1 and 4), reason text not null default '',
  primary key (round_id, pid)
);

create table if not exists gs_e_audit (
  auditor text not null, team_id int not null references gs_b_teams(id) on delete cascade,
  q1 int not null, q2 int not null, q3 int not null, q4 int not null, note text not null,
  reply text, reply_note text, verdict text, at timestamptz not null default now(),
  primary key (auditor, team_id)
);

create table if not exists gs_e_vote (pid text primary key, team_id int not null references gs_b_teams(id) on delete cascade);
create table if not exists gs_e_exit (pid text primary key, a text not null, q int not null, at timestamptz not null default now());

alter table gs_e_state  enable row level security;
alter table gs_e_team   enable row level security;
alter table gs_e_member enable row level security;
alter table gs_e_pres   enable row level security;
alter table gs_e_spin   enable row level security;
alter table gs_e_court  enable row level security;
alter table gs_e_jury   enable row level security;
alter table gs_e_audit  enable row level security;
alter table gs_e_vote   enable row level security;
alter table gs_e_exit   enable row level security;
revoke all on gs_e_state, gs_e_team, gs_e_member, gs_e_pres, gs_e_spin, gs_e_court, gs_e_jury, gs_e_audit, gs_e_vote, gs_e_exit from anon, authenticated;

-- ---------- helpers ----------
create or replace function gs_e_open() returns boolean language sql stable security definer set search_path = public as
$$ select coalesce((select open from gs_e_state where id = 1), false) $$;
create or replace function gs_e_stage() returns text language sql stable security definer set search_path = public as
$$ select coalesce((select stage from gs_e_state where id = 1), 'lobby') $$;

create or replace function gs_e_me_row(p_id text) returns gs_b_members language plpgsql stable security definer set search_path = public as $$
declare m gs_b_members;
begin
  select * into m from gs_b_members where pid = p_id;
  if not found then raise exception 'ยังไม่ได้เข้าเกม · เข้าสู่ระบบก่อนนะคะ'; end if;
  if not gs_e_open() and not m.tester then raise exception 'เกาะนี้ยังปิดอยู่ · รออาจารย์เปิดนะคะ'; end if;
  return m;
end $$;

create or replace function gs_e_team_row(p_tid int) returns gs_e_team language plpgsql security definer set search_path = public as $$
declare t gs_e_team;
begin
  insert into gs_e_team (team_id) values (p_tid) on conflict do nothing;
  select * into t from gs_e_team where team_id = p_tid; return t;
end $$;

create or replace function gs_e_tname(p_tid int) returns text language sql stable security definer set search_path = public as
$$ select coalesce(nullif(name,''), 'ทีม ' || code) from gs_b_teams where id = p_tid $$;

-- ความเสียหาย: โล่รับก่อน แล้วค่อยหักหัวใจ
create or replace function gs_e_hit(p_tid int, p_dmg int) returns void language plpgsql security definer set search_path = public as $$
declare t gs_e_team := gs_e_team_row(p_tid); s int; d int := greatest(p_dmg, 0);
begin
  s := least(t.shield, d); d := d - s;
  update gs_e_team set shield = shield - s, hearts = greatest(0, hearts - d) where team_id = p_tid;
end $$;

-- ---------- player API ----------
create or replace function gs_e_status() returns jsonb language sql stable security definer set search_path = public as
$$ select jsonb_build_object('open', gs_e_open(), 'stage', gs_e_stage()) $$;

create or replace function gs_e_join(p_id text, p_pin text default '') returns jsonb language plpgsql security definer set search_path = public as $$
declare c gs_class; m gs_b_members; v_tester boolean := false; v_sec int; v_full text;
begin
  if p_id !~ '^\d{10}$' then raise exception 'รหัสนักศึกษาต้องเป็นตัวเลข 10 หลัก'; end if;
  if not gs_e_open() then
    if not gs_is_host(p_pin) then raise exception 'เกาะนี้ยังปิดอยู่ · รออาจารย์เปิดนะคะ'; end if;
    v_tester := true;
  end if;
  select * into m from gs_b_members where pid = p_id;
  if not found then
    select * into c from gs_class where id = p_id;
    if found then v_sec := c.sec; v_full := c.full_name;
    elsif p_id like '9999%' then v_sec := case when right(p_id,1)::int % 2 = 1 then 1 else 2 end; v_full := 'บัญชีทดสอบ';
    else raise exception 'ไม่พบรหัสนี้ในรายชื่อนักศึกษา'; end if;
    insert into gs_b_members (pid, name, full_name, sec, tester)
    values (p_id, left(coalesce((select name from gs_players where id = p_id), v_full), 20), v_full, v_sec, v_tester) returning * into m;
  elsif v_tester and not m.tester then null;
  end if;
  return jsonb_build_object('ok', true, 'stage', gs_e_stage(),
    'me', jsonb_build_object('id', m.pid, 'name', m.name, 'full', m.full_name, 'sec', m.sec, 'team', m.team_id, 'teamName', case when m.team_id is null then null else gs_e_tname(m.team_id) end),
    'av', (select av from gs_players where id = p_id));
end $$;

-- ตำแหน่ง + สถานะ ในครั้งเดียว (เรียกทุก ~8 วินาที)
create or replace function gs_e_beat(p_id text, p_x int, p_y int, p_d int) returns jsonb language plpgsql security definer set search_path = public as $$
declare m gs_b_members := gs_e_me_row(p_id); s gs_e_state; t gs_e_team; r gs_e_court; v_round jsonb := null; v_team jsonb := null; v_oth jsonb;
begin
  insert into gs_e_pres (pid, hid, x, y, d, at) values (p_id, gs_b_hid(p_id), greatest(0,least(p_x,3000)), greatest(0,least(p_y,2000)), case when p_d < 0 then -1 else 1 end, now())
  on conflict (pid) do update set x = excluded.x, y = excluded.y, d = excluded.d, at = excluded.at;
  select * into s from gs_e_state where id = 1;
  if m.team_id is not null then
    t := gs_e_team_row(m.team_id);
    v_team := jsonb_build_object('id', m.team_id, 'name', gs_e_tname(m.team_id), 'hearts', t.hearts, 'shield', t.shield, 'card', t.card,
      'role', (select role from gs_e_member where pid = p_id), 'recover', t.recover, 'recoverOk', t.recover_ok, 'winner', (s.winners->>(m.sec::text))::int = m.team_id);
  end if;
  if s.round_id is not null then
    select * into r from gs_e_court where id = s.round_id;
    if found then
      v_round := jsonb_build_object('id', r.id, 'status', r.status, 'card', r.card, 'p', r.plaintiff, 'd', r.defense, 'pn', gs_e_tname(r.plaintiff), 'dn', gs_e_tname(r.defense),
        'sec', r.sec, 'side', case when m.team_id = r.plaintiff then 'p' when m.team_id = r.defense then 'd' else 'j' end,
        'voted', (select side from gs_e_jury where round_id = r.id and pid = p_id), 'result', r.result);
    end if;
  end if;
  select coalesce(jsonb_agg(jsonb_build_array(hid, x, y, d)), '[]') into v_oth
    from (select hid, x, y, d from gs_e_pres where at > now() - interval '25 seconds' and pid <> p_id order by at desc limit 150) o;
  return jsonb_build_object('open', s.open, 'stage', s.stage, 'now', (extract(epoch from now()) * 1000)::bigint,
    'prep', case when s.prep_until is null then null else (extract(epoch from s.prep_until) * 1000)::bigint end,
    'team', v_team, 'round', v_round, 'others', v_oth, 'sec', m.sec, 'winners', s.winners);
end $$;

-- ชื่อ/อวตารของผู้เล่นที่เห็น (ขอเฉพาะรหัสย่อที่ยังไม่รู้จัก)
create or replace function gs_e_roster(p_id text, p_h text[]) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare m gs_b_members := gs_e_me_row(p_id);
begin
  return (select coalesce(jsonb_agg(jsonb_build_object('h', x.h, 'name', x.name, 'av', x.av, 'team', x.tn)), '[]') from (
    select gs_b_hid(b.pid) h, b.name, (select av from gs_players g where g.id = b.pid) av, case when b.team_id is null then null else gs_e_tname(b.team_id) end tn
    from gs_b_members b where gs_b_hid(b.pid) = any(p_h[1:60])) x);
end $$;

-- ---- Truth or Spin ----
create or replace function gs_e_spin_vote(p_id text, p_ad int, p_color text) returns jsonb language plpgsql security definer set search_path = public as $$
declare m gs_b_members := gs_e_me_row(p_id);
begin
  if gs_e_stage() <> 'spin' then raise exception 'ตอนนี้ไม่ใช่ช่วง Truth or Spin'; end if;
  insert into gs_e_spin (pid, ad, color) values (p_id, p_ad, p_color) on conflict (pid, ad) do update set color = excluded.color;
  return gs_e_spin_get(p_id);
end $$;

create or replace function gs_e_spin_get(p_id text) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare m gs_b_members := gs_e_me_row(p_id);
begin
  return jsonb_build_object('mine', (select coalesce(jsonb_object_agg(ad::text, color), '{}') from gs_e_spin where pid = p_id),
    'stats', (select coalesce(jsonb_object_agg(ad::text, jsonb_build_object('g', g, 'y', y, 'r', r)), '{}') from (
        select s.ad, count(*) filter (where s.color = 'g') g, count(*) filter (where s.color = 'y') y, count(*) filter (where s.color = 'r') r
        from gs_e_spin s join gs_b_members b on b.pid = s.pid and b.sec = m.sec
        where s.ad in (select ad from gs_e_spin where pid = p_id) group by s.ad) q));
end $$;

-- ---- ศาล ----
create or replace function gs_e_prep_set(p_id text, p_text text) returns boolean language plpgsql security definer set search_path = public as $$
declare m gs_b_members := gs_e_me_row(p_id);
begin
  if m.team_id is null then raise exception 'ยังไม่มีทีม'; end if;
  perform gs_e_team_row(m.team_id);
  update gs_e_team set prep = left(coalesce(p_text,''), 1500) where team_id = m.team_id; return true;
end $$;

create or replace function gs_e_team_get(p_id text) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare m gs_b_members := gs_e_me_row(p_id); t gs_e_team;
begin
  if m.team_id is null then return null; end if;
  select * into t from gs_e_team where team_id = m.team_id;
  if not found then return jsonb_build_object('prep', '', 'code', '[]'::jsonb, 'proud', null); end if;
  return jsonb_build_object('prep', t.prep, 'code', t.code, 'proud', t.proud, 'recover', t.recover, 'recoverOk', t.recover_ok);
end $$;

create or replace function gs_e_jury_vote(p_id text, p_round int, p_side text, p_q int, p_reason text default '') returns boolean language plpgsql security definer set search_path = public as $$
declare m gs_b_members := gs_e_me_row(p_id); r gs_e_court;
begin
  select * into r from gs_e_court where id = p_round;
  if not found or r.status <> 'vote' then raise exception 'ตอนนี้ยังไม่เปิดให้ลูกขุนโหวต'; end if;
  if m.sec <> r.sec then raise exception 'รอบนี้เป็นของอีก Section'; end if;
  if m.team_id in (r.plaintiff, r.defense) then raise exception 'ทีมที่ขึ้นศาลโหวตไม่ได้'; end if;
  if p_side not in ('p','d') then raise exception 'เลือกฝ่ายก่อนนะคะ'; end if;
  insert into gs_e_jury (round_id, pid, side, q, reason) values (p_round, p_id, p_side, greatest(1,least(4,p_q)), left(coalesce(p_reason,''), 160))
  on conflict (round_id, pid) do update set side = excluded.side, q = excluded.q, reason = excluded.reason;
  return true;
end $$;

create or replace function gs_e_recover_set(p_id text, p_text text) returns boolean language plpgsql security definer set search_path = public as $$
declare m gs_b_members := gs_e_me_row(p_id); t gs_e_team;
begin
  if m.team_id is null then raise exception 'ยังไม่มีทีม'; end if;
  t := gs_e_team_row(m.team_id);
  if t.hearts > 0 then raise exception 'ทีมยังมีหัวใจเหลือ'; end if;
  if length(trim(coalesce(p_text,''))) < 20 then raise exception 'เขียนแผนแก้ไขหรือคำขอโทษให้ยาวอีกนิดนะคะ (อย่างน้อย 20 ตัวอักษร)'; end if;
  update gs_e_team set recover = left(p_text, 600), recover_ok = false where team_id = m.team_id; return true;
end $$;

-- ---- Ethics Audit ----
create or replace function gs_e_audit_list(p_id text) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare m gs_b_members := gs_e_me_row(p_id);
begin
  return (select coalesce(jsonb_agg(jsonb_build_object('id', t.id, 'name', gs_e_tname(t.id), 'mine', t.id = m.team_id,
      'kit', t.kit - 'core' - 'second', 'brief', t.brief, 'submitted', t.submitted_at is not null,
      'my', (select jsonb_build_object('q', jsonb_build_array(a.q1,a.q2,a.q3,a.q4), 'note', a.note) from gs_e_audit a where a.auditor = p_id and a.team_id = t.id),
      'n', (select count(*) from gs_e_audit a where a.team_id = t.id)) order by t.id), '[]')
    from gs_b_teams t where t.sec = m.sec and (t.kit <> '{}'::jsonb or t.id = m.team_id));
end $$;

create or replace function gs_e_audit_set(p_id text, p_team int, p_q1 int, p_q2 int, p_q3 int, p_q4 int, p_note text) returns boolean language plpgsql security definer set search_path = public as $$
declare m gs_b_members := gs_e_me_row(p_id);
begin
  if gs_e_stage() <> 'audit' then raise exception 'ตอนนี้ยังไม่ใช่ช่วงตรวจบูธ'; end if;
  if m.team_id is null then raise exception 'ยังไม่มีทีม'; end if;
  if p_team = m.team_id then raise exception 'ตรวจบูธตัวเองไม่ได้'; end if;
  if not exists (select 1 from gs_b_teams where id = p_team and sec = m.sec) then raise exception 'ไม่พบบูธนี้'; end if;
  if least(p_q1,p_q2,p_q3,p_q4) < 1 or greatest(p_q1,p_q2,p_q3,p_q4) > 3 then raise exception 'ให้คะแนน 1–3'; end if;
  if length(trim(coalesce(p_note,''))) < 10 then raise exception 'เขียนข้อสังเกตอย่างน้อย 10 ตัวอักษร (บอกว่าเห็นอะไรและควรปรับอย่างไร)'; end if;
  insert into gs_e_audit (auditor, team_id, q1, q2, q3, q4, note) values (p_id, p_team, p_q1, p_q2, p_q3, p_q4, left(p_note, 400))
  on conflict (auditor, team_id) do update set q1 = excluded.q1, q2 = excluded.q2, q3 = excluded.q3, q4 = excluded.q4, note = excluded.note
  where gs_e_audit.reply is null;
  return true;
end $$;

create or replace function gs_e_audit_inbox(p_id text) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare m gs_b_members := gs_e_me_row(p_id);
begin
  if m.team_id is null then return '[]'::jsonb; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('h', gs_b_hid(a.auditor), 'q', jsonb_build_array(a.q1,a.q2,a.q3,a.q4), 'note', a.note,
      'reply', a.reply, 'rnote', a.reply_note, 'verdict', a.verdict) order by a.at), '[]') from gs_e_audit a where a.team_id = m.team_id);
end $$;

create or replace function gs_e_audit_reply(p_id text, p_h text, p_reply text, p_note text default '') returns jsonb language plpgsql security definer set search_path = public as $$
declare m gs_b_members := gs_e_me_row(p_id); a gs_e_audit; t gs_e_team;
begin
  if m.team_id is null then raise exception 'ยังไม่มีทีม'; end if;
  if p_reply not in ('fix','keep') then raise exception 'เลือก ปรับ หรือ คงไว้'; end if;
  select * into a from gs_e_audit where team_id = m.team_id and gs_b_hid(auditor) = p_h;
  if not found then raise exception 'ไม่พบข้อสังเกตนี้'; end if;
  if a.reply is not null then raise exception 'ตอบข้อนี้ไปแล้ว'; end if;
  if p_reply = 'keep' and length(trim(coalesce(p_note,''))) < 10 then raise exception 'เขียนเหตุผลที่คงไว้ให้ชัดอย่างน้อย 10 ตัวอักษร'; end if;
  update gs_e_audit set reply = p_reply, reply_note = left(coalesce(p_note,''), 400) where auditor = a.auditor and team_id = a.team_id;
  if p_reply = 'fix' then
    t := gs_e_team_row(m.team_id);
    update gs_e_team set shield = least(3, shield + 1),
      hearts = case when hearts < 5 and fixes < 2 and hearts > 0 then hearts + 1 else hearts end,
      fixes = fixes + 1 where team_id = m.team_id;
  end if;
  return jsonb_build_object('ok', true);
end $$;

-- ---- จรรยาบรรณ + โหวต ----
create or replace function gs_e_code_set(p_id text, p_rules jsonb, p_proud int default null) returns boolean language plpgsql security definer set search_path = public as $$
declare m gs_b_members := gs_e_me_row(p_id); i int; r jsonb := '[]';
begin
  if m.team_id is null then raise exception 'ยังไม่มีทีม'; end if;
  if gs_e_stage() not in ('audit','code','vote') then raise exception 'ยังไม่ใช่ช่วงเขียนจรรยาบรรณ'; end if;
  if jsonb_typeof(p_rules) <> 'array' then raise exception 'รูปแบบไม่ถูกต้อง'; end if;
  for i in 0..least(jsonb_array_length(p_rules), 3) - 1 loop r := r || to_jsonb(left(coalesce(p_rules->>i, ''), 220)); end loop;
  perform gs_e_team_row(m.team_id);
  update gs_e_team set code = r, proud = case when gs_e_stage() = 'vote' then proud else case when p_proud between 0 and 2 then p_proud else proud end end where team_id = m.team_id;
  return true;
end $$;

create or replace function gs_e_codes(p_id text) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare m gs_b_members := gs_e_me_row(p_id);
begin
  return jsonb_build_object('vote', (select team_id from gs_e_vote where pid = p_id), 'mine', m.team_id,
    'items', (select coalesce(jsonb_agg(jsonb_build_object('team', t.id, 'name', gs_e_tname(t.id), 'text', e.code->>coalesce(e.proud, 0), 'idx', coalesce(e.proud, 0)) order by t.id), '[]')
      from gs_b_teams t join gs_e_team e on e.team_id = t.id where t.sec = m.sec and jsonb_array_length(e.code) > 0 and length(trim(coalesce(e.code->>coalesce(e.proud,0), ''))) > 0));
end $$;

create or replace function gs_e_vote_set(p_id text, p_team int) returns boolean language plpgsql security definer set search_path = public as $$
declare m gs_b_members := gs_e_me_row(p_id);
begin
  if gs_e_stage() <> 'vote' then raise exception 'ตอนนี้ยังไม่ใช่ช่วงโหวต'; end if;
  if p_team = m.team_id then raise exception 'โหวตให้ทีมตัวเองไม่ได้'; end if;
  if not exists (select 1 from gs_b_teams where id = p_team and sec = m.sec) then raise exception 'ไม่พบทีม'; end if;
  insert into gs_e_vote (pid, team_id) values (p_id, p_team) on conflict (pid) do update set team_id = excluded.team_id; return true;
end $$;

create or replace function gs_e_exit_set(p_id text, p_a text, p_q int) returns boolean language plpgsql security definer set search_path = public as $$
declare m gs_b_members := gs_e_me_row(p_id);
begin
  if length(trim(coalesce(p_a,''))) < 8 then raise exception 'เขียนให้ครบอย่างน้อย 8 ตัวอักษรนะคะ'; end if;
  insert into gs_e_exit (pid, a, q) values (p_id, left(p_a, 400), greatest(1, least(4, p_q))) on conflict (pid) do update set a = excluded.a, q = excluded.q, at = now();
  return true;
end $$;
create or replace function gs_e_exit_get(p_id text) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare m gs_b_members := gs_e_me_row(p_id);
begin return (select jsonb_build_object('a', a, 'q', q) from gs_e_exit where pid = p_id); end $$;

-- ---------- host API ----------
create or replace function gs_e_host_open(p_pin text, p_on boolean) returns boolean language plpgsql security definer set search_path = public as $$
begin if not gs_is_host(p_pin) then raise exception 'PIN ไม่ถูกต้อง'; end if;
  update gs_e_state set open = p_on where id = 1; return p_on; end $$;

create or replace function gs_e_host_stage(p_pin text, p_stage text) returns text language plpgsql security definer set search_path = public as $$
begin
  if not gs_is_host(p_pin) then raise exception 'PIN ไม่ถูกต้อง'; end if;
  if p_stage not in ('lobby','spin','deal','court','audit','code','vote','exit','done') then raise exception 'ไม่รู้จักช่วงนี้'; end if;
  update gs_e_state set stage = p_stage, prep_until = case when p_stage = 'deal' then prep_until else null end where id = 1; return p_stage;
end $$;

-- แจกการ์ด 12 ใบ ไม่ซ้ำภายใน Section + บทบาทของสมาชิก · เริ่มเวลาเตรียม p_min นาที
create or replace function gs_e_host_deal(p_pin text, p_min int default 8) returns jsonb language plpgsql security definer set search_path = public as $$
declare t record; n int := 0; s int := -1; rk int := 0;
begin
  if not gs_is_host(p_pin) then raise exception 'PIN ไม่ถูกต้อง'; end if;
  for t in select id, sec from gs_b_teams where exists (select 1 from gs_b_members m where m.team_id = gs_b_teams.id) order by sec, random() loop
    if t.sec <> s then s := t.sec; rk := 0; end if;
    perform gs_e_team_row(t.id);
    update gs_e_team set card = 1 + (rk % 12) where team_id = t.id; rk := rk + 1; n := n + 1;
    insert into gs_e_member (pid, role)
      select pid, 1 + ((row_number() over (order by random()) - 1) % 5)::int from gs_b_members where team_id = t.id
    on conflict (pid) do update set role = excluded.role;
  end loop;
  update gs_e_state set stage = 'deal', prep_until = now() + make_interval(mins => greatest(1, least(p_min, 30))) where id = 1;
  return jsonb_build_object('teams', n);
end $$;

create or replace function gs_e_host_round(p_pin text, p_card int, p_plaintiff int, p_defense int) returns int language plpgsql security definer set search_path = public as $$
declare v_sec int; v_id int;
begin
  if not gs_is_host(p_pin) then raise exception 'PIN ไม่ถูกต้อง'; end if;
  if p_plaintiff = p_defense then raise exception 'เลือกสองทีมที่ต่างกัน'; end if;
  select sec into v_sec from gs_b_teams where id = p_plaintiff;
  if not exists (select 1 from gs_b_teams where id = p_defense and sec = v_sec) then raise exception 'สองทีมต้องอยู่ Section เดียวกัน'; end if;
  insert into gs_e_court (sec, card, plaintiff, defense) values (v_sec, p_card, p_plaintiff, p_defense) returning id into v_id;
  update gs_e_state set stage = 'court', round_id = v_id, prep_until = null where id = 1; return v_id;
end $$;

create or replace function gs_e_host_round_status(p_pin text, p_status text) returns jsonb language plpgsql security definer set search_path = public as $$
declare s gs_e_state; r gs_e_court; np int; nd int; tot int; loser int := null; dmg int := 0; byq jsonb; res jsonb;
begin
  if not gs_is_host(p_pin) then raise exception 'PIN ไม่ถูกต้อง'; end if;
  select * into s from gs_e_state where id = 1; if s.round_id is null then raise exception 'ยังไม่มีรอบศาล'; end if;
  select * into r from gs_e_court where id = s.round_id;
  if p_status not in ('argue','vote','closed') then raise exception 'สถานะไม่ถูกต้อง'; end if;
  if p_status = 'closed' and r.status <> 'closed' then
    select count(*) filter (where side = 'p'), count(*) filter (where side = 'd') into np, nd from gs_e_jury where round_id = r.id; tot := np + nd;
    if tot > 0 and np <> nd then
      loser := case when np < nd then r.plaintiff else r.defense end;
      dmg := case when abs(np - nd) * 100 / tot < 30 then 1 else 2 end;
      perform gs_e_hit(loser, dmg);
    end if;
    select coalesce(jsonb_object_agg(q::text, c), '{}') into byq from (select q, count(*) c from gs_e_jury where round_id = r.id group by q) z;
    res := jsonb_build_object('p', np, 'd', nd, 'loser', loser, 'dmg', dmg, 'byq', byq);
    update gs_e_court set status = 'closed', result = res where id = r.id; return res;
  end if;
  if r.status = 'closed' then raise exception 'รอบนี้ปิดแล้ว · เปิดรอบใหม่แทนนะคะ'; end if;
  update gs_e_court set status = p_status where id = r.id; return jsonb_build_object('status', p_status);
end $$;

create or replace function gs_e_host_heart(p_pin text, p_team int, p_hearts int, p_shield int default 0) returns boolean language plpgsql security definer set search_path = public as $$
begin
  if not gs_is_host(p_pin) then raise exception 'PIN ไม่ถูกต้อง'; end if;
  perform gs_e_team_row(p_team);
  update gs_e_team set hearts = greatest(0, least(5, hearts + p_hearts)), shield = greatest(0, least(3, shield + p_shield)) where team_id = p_team; return true;
end $$;

create or replace function gs_e_host_recover(p_pin text, p_team int) returns boolean language plpgsql security definer set search_path = public as $$
begin
  if not gs_is_host(p_pin) then raise exception 'PIN ไม่ถูกต้อง'; end if;
  update gs_e_team set hearts = 1, recover_ok = true where team_id = p_team and hearts = 0; return true;
end $$;

-- ตัดสินข้อสังเกตที่เจ้าของบูธ "คงไว้": issue = มีปัญหาจริง (ทีมเสีย 1) · ok = ยอมรับเหตุผล
create or replace function gs_e_host_verdict(p_pin text, p_h text, p_team int, p_verdict text) returns boolean language plpgsql security definer set search_path = public as $$
declare a gs_e_audit;
begin
  if not gs_is_host(p_pin) then raise exception 'PIN ไม่ถูกต้อง'; end if;
  select * into a from gs_e_audit where team_id = p_team and gs_b_hid(auditor) = p_h;
  if not found then raise exception 'ไม่พบรายการ'; end if;
  if a.verdict is not null or a.reply <> 'keep' then return false; end if;
  update gs_e_audit set verdict = p_verdict where auditor = a.auditor and team_id = a.team_id;
  if p_verdict = 'issue' then perform gs_e_hit(p_team, 1); end if;
  return true;
end $$;

create or replace function gs_e_host_winners(p_pin text) returns jsonb language plpgsql security definer set search_path = public as $$
declare w jsonb := '{}'; r record;
begin
  if not gs_is_host(p_pin) then raise exception 'PIN ไม่ถูกต้อง'; end if;
  for r in select distinct on (t.sec) t.sec, v.team_id from (select team_id, count(*) c from gs_e_vote group by team_id) v join gs_b_teams t on t.id = v.team_id order by t.sec, v.c desc, v.team_id loop
    w := w || jsonb_build_object(r.sec::text, r.team_id);
  end loop;
  update gs_e_state set winners = w where id = 1; return w;
end $$;

create or replace function gs_e_host_board(p_pin text) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare s gs_e_state; r gs_e_court;
begin
  if not gs_is_host(p_pin) then raise exception 'PIN ไม่ถูกต้อง'; end if;
  select * into s from gs_e_state where id = 1;
  if s.round_id is not null then select * into r from gs_e_court where id = s.round_id; end if;
  return jsonb_build_object('open', s.open, 'stage', s.stage, 'now', (extract(epoch from now()) * 1000)::bigint,
    'prep', case when s.prep_until is null then null else (extract(epoch from s.prep_until) * 1000)::bigint end, 'winners', s.winners,
    'online', (select count(*) from gs_e_pres where at > now() - interval '25 seconds'),
    'teams', (select coalesce(jsonb_agg(jsonb_build_object('id', t.id, 'sec', t.sec, 'name', gs_e_tname(t.id), 'n', (select count(*) from gs_b_members m where m.team_id = t.id),
        'hearts', coalesce(e.hearts, 5), 'shield', coalesce(e.shield, 0), 'card', e.card, 'recover', e.recover, 'recoverOk', coalesce(e.recover_ok, false),
        'code', coalesce(e.code, '[]'), 'proud', e.proud, 'prep', length(coalesce(e.prep, '')),
        'audits', (select count(*) from gs_e_audit a where a.team_id = t.id), 'replied', (select count(*) from gs_e_audit a where a.team_id = t.id and a.reply is not null),
        'votes', (select count(*) from gs_e_vote v where v.team_id = t.id)) order by t.sec, t.id), '[]')
      from gs_b_teams t left join gs_e_team e on e.team_id = t.id where exists (select 1 from gs_b_members m where m.team_id = t.id)),
    'spin', (select coalesce(jsonb_object_agg(ad::text, jsonb_build_object('g', g, 'y', y, 'r', rd)), '{}') from (
        select ad, count(*) filter (where color = 'g') g, count(*) filter (where color = 'y') y, count(*) filter (where color = 'r') rd from gs_e_spin group by ad) q),
    'round', case when r.id is null then null else jsonb_build_object('id', r.id, 'status', r.status, 'card', r.card, 'p', r.plaintiff, 'd', r.defense, 'pn', gs_e_tname(r.plaintiff), 'dn', gs_e_tname(r.defense), 'sec', r.sec, 'result', r.result,
        'np', (select count(*) from gs_e_jury where round_id = r.id and side = 'p'), 'nd', (select count(*) from gs_e_jury where round_id = r.id and side = 'd'),
        'eligible', (select count(*) from gs_b_members m where m.sec = r.sec and m.team_id is not null and m.team_id not in (r.plaintiff, r.defense))) end,
    'rounds', (select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'card', c.card, 'pn', gs_e_tname(c.plaintiff), 'dn', gs_e_tname(c.defense), 'status', c.status, 'result', c.result) order by c.id), '[]') from gs_e_court c),
    'contested', (select coalesce(jsonb_agg(jsonb_build_object('h', gs_b_hid(a.auditor), 'team', a.team_id, 'tn', gs_e_tname(a.team_id), 'q', jsonb_build_array(a.q1,a.q2,a.q3,a.q4), 'note', a.note, 'rnote', a.reply_note) order by a.at), '[]')
      from gs_e_audit a where a.reply = 'keep' and a.verdict is null),
    'audits', (select count(*) from gs_e_audit), 'fixes', (select count(*) from gs_e_audit where reply = 'fix'),
    'exits', (select count(*) from gs_e_exit), 'voted', (select count(*) from gs_e_vote));
end $$;

-- รายงานสำหรับให้คะแนน: การตรวจทั้งหมด / ลูกขุน / exit ticket
create or replace function gs_e_host_report(p_pin text, p_kind text) returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not gs_is_host(p_pin) then raise exception 'PIN ไม่ถูกต้อง'; end if;
  if p_kind = 'audit' then
    return (select coalesce(jsonb_agg(jsonb_build_object('by', b.name, 'byTeam', gs_e_tname(b.team_id), 'team', gs_e_tname(a.team_id), 'q', jsonb_build_array(a.q1,a.q2,a.q3,a.q4), 'note', a.note, 'reply', a.reply, 'rnote', a.reply_note, 'verdict', a.verdict) order by a.team_id, a.at), '[]')
      from gs_e_audit a join gs_b_members b on b.pid = a.auditor);
  elsif p_kind = 'jury' then
    return (select coalesce(jsonb_agg(jsonb_build_object('round', j.round_id, 'by', b.name, 'team', gs_e_tname(b.team_id), 'side', j.side, 'q', j.q, 'reason', j.reason) order by j.round_id, b.team_id), '[]')
      from gs_e_jury j join gs_b_members b on b.pid = j.pid);
  elsif p_kind = 'exit' then
    return (select coalesce(jsonb_agg(jsonb_build_object('by', b.name, 'full', b.full_name, 'sec', b.sec, 'team', case when b.team_id is null then null else gs_e_tname(b.team_id) end, 'a', x.a, 'q', x.q) order by b.sec, b.team_id, b.pid), '[]')
      from gs_e_exit x join gs_b_members b on b.pid = x.pid);
  elsif p_kind = 'prep' then
    return (select coalesce(jsonb_agg(jsonb_build_object('team', gs_e_tname(e.team_id), 'card', e.card, 'prep', e.prep) order by e.team_id), '[]') from gs_e_team e where length(e.prep) > 0);
  end if;
  raise exception 'ไม่รู้จักรายงานนี้';
end $$;

create or replace function gs_e_host_reset(p_pin text) returns boolean language plpgsql security definer set search_path = public as $$
begin
  if not gs_is_host(p_pin) then raise exception 'PIN ไม่ถูกต้อง'; end if;
  delete from gs_e_jury where true; delete from gs_e_court where true; delete from gs_e_audit where true; delete from gs_e_vote where true; delete from gs_e_exit where true; delete from gs_e_spin where true;
  delete from gs_e_member where true; delete from gs_e_team where true; delete from gs_e_pres where true;
  update gs_e_state set stage = 'lobby', round_id = null, prep_until = null, winners = '{}' where id = 1; return true;
end $$;

-- ---------- grants ----------
revoke all on function gs_e_open(), gs_e_stage(), gs_e_me_row(text), gs_e_team_row(int), gs_e_tname(int), gs_e_hit(int,int),
  gs_e_status(), gs_e_join(text,text), gs_e_beat(text,int,int,int), gs_e_roster(text,text[]), gs_e_spin_vote(text,int,text), gs_e_spin_get(text),
  gs_e_prep_set(text,text), gs_e_team_get(text), gs_e_jury_vote(text,int,text,int,text), gs_e_recover_set(text,text),
  gs_e_audit_list(text), gs_e_audit_set(text,int,int,int,int,int,text), gs_e_audit_inbox(text), gs_e_audit_reply(text,text,text,text),
  gs_e_code_set(text,jsonb,int), gs_e_codes(text), gs_e_vote_set(text,int), gs_e_exit_set(text,text,int), gs_e_exit_get(text),
  gs_e_host_open(text,boolean), gs_e_host_stage(text,text), gs_e_host_deal(text,int), gs_e_host_round(text,int,int,int), gs_e_host_round_status(text,text),
  gs_e_host_heart(text,int,int,int), gs_e_host_recover(text,int), gs_e_host_verdict(text,text,int,text), gs_e_host_winners(text), gs_e_host_board(text),
  gs_e_host_report(text,text), gs_e_host_reset(text) from public;
grant execute on function gs_e_status(), gs_e_join(text,text), gs_e_beat(text,int,int,int), gs_e_roster(text,text[]), gs_e_spin_vote(text,int,text), gs_e_spin_get(text),
  gs_e_prep_set(text,text), gs_e_team_get(text), gs_e_jury_vote(text,int,text,int,text), gs_e_recover_set(text,text),
  gs_e_audit_list(text), gs_e_audit_set(text,int,int,int,int,int,text), gs_e_audit_inbox(text), gs_e_audit_reply(text,text,text,text),
  gs_e_code_set(text,jsonb,int), gs_e_codes(text), gs_e_vote_set(text,int), gs_e_exit_set(text,text,int), gs_e_exit_get(text),
  gs_e_host_open(text,boolean), gs_e_host_stage(text,text), gs_e_host_deal(text,int), gs_e_host_round(text,int,int,int), gs_e_host_round_status(text,text),
  gs_e_host_heart(text,int,int,int), gs_e_host_recover(text,int), gs_e_host_verdict(text,text,int,text), gs_e_host_winners(text), gs_e_host_board(text),
  gs_e_host_report(text,text), gs_e_host_reset(text) to anon, authenticated;
-- Patch 1: ศาลแบบเขียน (ไม่ต้องขึ้นพูด) — ลูกขุนอ่านเหตุผลที่สองทีมเขียนไว้
create or replace function gs_e_round_prep(p_id text, p_round int) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare m gs_b_members := gs_e_me_row(p_id); r gs_e_court;
begin
  select * into r from gs_e_court where id = p_round;
  if not found then raise exception 'ไม่พบรอบนี้'; end if;
  if r.sec <> m.sec then raise exception 'รอบนี้เป็นของอีก Section'; end if;
  return jsonb_build_object(
    'p', coalesce((select prep from gs_e_team where team_id = r.plaintiff), ''),
    'd', coalesce((select prep from gs_e_team where team_id = r.defense), ''));
end $$;
revoke all on function gs_e_round_prep(text,int) from public;
grant execute on function gs_e_round_prep(text,int) to anon, authenticated;

-- Patch 2: จับคู่ศาลหลายคู่พร้อมกัน (ชุดรอบ)
alter table gs_e_state add column if not exists batch int;
alter table gs_e_court add column if not exists batch int;
update gs_e_court set batch = id where batch is null;

create or replace function gs_e_beat(p_id text, p_x int, p_y int, p_d int) returns jsonb language plpgsql security definer set search_path = public as $$
declare m gs_b_members := gs_e_me_row(p_id); s gs_e_state; t gs_e_team; r gs_e_court; v_round jsonb := '[]'::jsonb; v_team jsonb := null; v_oth jsonb;
begin
  insert into gs_e_pres (pid, hid, x, y, d, at) values (p_id, gs_b_hid(p_id), greatest(0,least(p_x,3000)), greatest(0,least(p_y,2000)), case when p_d < 0 then -1 else 1 end, now())
  on conflict (pid) do update set x = excluded.x, y = excluded.y, d = excluded.d, at = excluded.at;
  select * into s from gs_e_state where id = 1;
  if m.team_id is not null then
    t := gs_e_team_row(m.team_id);
    v_team := jsonb_build_object('id', m.team_id, 'name', gs_e_tname(m.team_id), 'hearts', t.hearts, 'shield', t.shield, 'card', t.card,
      'role', (select role from gs_e_member where pid = p_id), 'recover', t.recover, 'recoverOk', t.recover_ok, 'winner', (s.winners->>(m.sec::text))::int = m.team_id);
  end if;
  if s.batch is not null then
    select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'status', c.status, 'card', c.card, 'p', c.plaintiff, 'd', c.defense, 'pn', gs_e_tname(c.plaintiff), 'dn', gs_e_tname(c.defense),
        'side', case when m.team_id = c.plaintiff then 'p' when m.team_id = c.defense then 'd' else 'j' end,
        'voted', (select side from gs_e_jury where round_id = c.id and pid = p_id), 'result', c.result) order by c.id), '[]') into v_round
      from gs_e_court c where c.batch = s.batch and c.sec = m.sec;
  end if;
  select coalesce(jsonb_agg(jsonb_build_array(hid, x, y, d)), '[]') into v_oth
    from (select hid, x, y, d from gs_e_pres where at > now() - interval '25 seconds' and pid <> p_id order by at desc limit 150) o;
  return jsonb_build_object('open', s.open, 'stage', s.stage, 'now', (extract(epoch from now()) * 1000)::bigint,
    'prep', case when s.prep_until is null then null else (extract(epoch from s.prep_until) * 1000)::bigint end,
    'team', v_team, 'rounds', v_round, 'others', v_oth, 'sec', m.sec, 'winners', s.winners);
end $$;

create or replace function gs_e_host_round(p_pin text, p_card int, p_plaintiff int, p_defense int) returns int language plpgsql security definer set search_path = public as $$
declare v_sec int; v_id int; v_b int;
begin
  if not gs_is_host(p_pin) then raise exception 'PIN ไม่ถูกต้อง'; end if;
  if p_plaintiff = p_defense then raise exception 'เลือกสองทีมที่ต่างกัน'; end if;
  select sec into v_sec from gs_b_teams where id = p_plaintiff;
  if not exists (select 1 from gs_b_teams where id = p_defense and sec = v_sec) then raise exception 'สองทีมต้องอยู่ Section เดียวกัน'; end if;
  select batch into v_b from gs_e_state where id = 1;
  if v_b is null then v_b := 1 + coalesce((select max(batch) from gs_e_court), 0); end if;
  if exists (select 1 from gs_e_court where batch = v_b and (plaintiff in (p_plaintiff, p_defense) or defense in (p_plaintiff, p_defense))) then raise exception 'ทีมนี้อยู่ในรอบปัจจุบันแล้ว'; end if;
  insert into gs_e_court (sec, card, plaintiff, defense, batch) values (v_sec, p_card, p_plaintiff, p_defense, v_b) returning id into v_id;
  update gs_e_state set stage = 'court', batch = v_b, prep_until = null where id = 1; return v_id;
end $$;

-- จับคู่ทุกทีมพร้อมกัน (ต่อ Section) เปิดเป็นชุดใหม่
create or replace function gs_e_host_pair(p_pin text) returns jsonb language plpgsql security definer set search_path = public as $$
declare v_b int; sc record; arr int[]; i int; n int := 0; v_card int; v_left jsonb := '[]'::jsonb;
begin
  if not gs_is_host(p_pin) then raise exception 'PIN ไม่ถูกต้อง'; end if;
  v_b := 1 + coalesce((select max(batch) from gs_e_court), 0);
  for sc in select distinct t.sec from gs_b_teams t where exists (select 1 from gs_b_members m where m.team_id = t.id) loop
    select array_agg(t.id order by random()) into arr from gs_b_teams t where t.sec = sc.sec and exists (select 1 from gs_b_members m where m.team_id = t.id);
    i := 1;
    while i + 1 <= coalesce(array_length(arr,1),0) loop
      select coalesce((select card from gs_e_team where team_id = arr[i]), 1 + (arr[i] % 12)) into v_card;
      insert into gs_e_court (sec, card, plaintiff, defense, batch) values (sc.sec, v_card, arr[i], arr[i+1], v_b);
      n := n + 1; i := i + 2;
    end loop;
    if i = array_length(arr,1) then v_left := v_left || to_jsonb(arr[i]); end if;
  end loop;
  if n = 0 then raise exception 'ต้องมีอย่างน้อย 2 ทีมใน Section เดียวกัน'; end if;
  update gs_e_state set stage = 'court', batch = v_b, prep_until = null where id = 1;
  return jsonb_build_object('pairs', n, 'sitout', v_left);
end $$;

create or replace function gs_e_host_round_status(p_pin text, p_status text) returns jsonb language plpgsql security definer set search_path = public as $$
declare s gs_e_state; r gs_e_court; np int; nd int; tot int; loser int; dmg int; byq jsonb; res jsonb; k int := 0;
begin
  if not gs_is_host(p_pin) then raise exception 'PIN ไม่ถูกต้อง'; end if;
  select * into s from gs_e_state where id = 1; if s.batch is null then raise exception 'ยังไม่มีรอบศาล'; end if;
  if p_status not in ('argue','vote','closed') then raise exception 'สถานะไม่ถูกต้อง'; end if;
  for r in select * from gs_e_court where batch = s.batch and status <> 'closed' order by id loop
    k := k + 1;
    if p_status = 'closed' then
      loser := null; dmg := 0;
      select count(*) filter (where side = 'p'), count(*) filter (where side = 'd') into np, nd from gs_e_jury where round_id = r.id; tot := np + nd;
      if tot > 0 and np <> nd then
        loser := case when np < nd then r.plaintiff else r.defense end;
        dmg := case when abs(np - nd) * 100 / tot < 30 then 1 else 2 end;
        perform gs_e_hit(loser, dmg);
      end if;
      select coalesce(jsonb_object_agg(q::text, c), '{}') into byq from (select q, count(*) c from gs_e_jury where round_id = r.id group by q) z;
      res := jsonb_build_object('p', np, 'd', nd, 'loser', loser, 'dmg', dmg, 'byq', byq);
      update gs_e_court set status = 'closed', result = res where id = r.id;
    else
      update gs_e_court set status = p_status where id = r.id;
    end if;
  end loop;
  if k = 0 then raise exception 'รอบนี้ปิดแล้ว · จับคู่ชุดใหม่แทนนะคะ'; end if;
  return jsonb_build_object('status', p_status, 'rounds', k);
end $$;

-- ปิดชุดนี้ (ล้างออกจากหน้าจอ เพื่อจับคู่ชุดใหม่)
create or replace function gs_e_host_batch_end(p_pin text) returns boolean language plpgsql security definer set search_path = public as $$
begin
  if not gs_is_host(p_pin) then raise exception 'PIN ไม่ถูกต้อง'; end if;
  if exists (select 1 from gs_e_court c join gs_e_state s on s.id = 1 where c.batch = s.batch and c.status <> 'closed') then raise exception 'ยังมีรอบที่ไม่ได้ปิดโหวต'; end if;
  update gs_e_state set batch = null where id = 1; return true;
end $$;

-- เหตุผลที่ทุกทีมเขียน ของทุกรอบในชุดปัจจุบัน (Section เดียวกัน)
create or replace function gs_e_rounds_prep(p_id text) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare m gs_b_members := gs_e_me_row(p_id); s gs_e_state;
begin
  select * into s from gs_e_state where id = 1;
  if s.batch is null then return '{}'::jsonb; end if;
  return (select coalesce(jsonb_object_agg(c.id::text, jsonb_build_object(
      'p', coalesce((select prep from gs_e_team where team_id = c.plaintiff), ''), 'd', coalesce((select prep from gs_e_team where team_id = c.defense), ''))), '{}')
    from gs_e_court c where c.batch = s.batch and c.sec = m.sec);
end $$;

create or replace function gs_e_host_board(p_pin text) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare s gs_e_state;
begin
  if not gs_is_host(p_pin) then raise exception 'PIN ไม่ถูกต้อง'; end if;
  select * into s from gs_e_state where id = 1;
  return jsonb_build_object('open', s.open, 'stage', s.stage, 'now', (extract(epoch from now()) * 1000)::bigint,
    'prep', case when s.prep_until is null then null else (extract(epoch from s.prep_until) * 1000)::bigint end, 'winners', s.winners,
    'online', (select count(*) from gs_e_pres where at > now() - interval '25 seconds'),
    'teams', (select coalesce(jsonb_agg(jsonb_build_object('id', t.id, 'sec', t.sec, 'name', gs_e_tname(t.id), 'n', (select count(*) from gs_b_members m where m.team_id = t.id),
        'hearts', coalesce(e.hearts, 5), 'shield', coalesce(e.shield, 0), 'card', e.card, 'recover', e.recover, 'recoverOk', coalesce(e.recover_ok, false),
        'code', coalesce(e.code, '[]'), 'proud', e.proud, 'prep', length(coalesce(e.prep, '')),
        'audits', (select count(*) from gs_e_audit a where a.team_id = t.id), 'replied', (select count(*) from gs_e_audit a where a.team_id = t.id and a.reply is not null),
        'votes', (select count(*) from gs_e_vote v where v.team_id = t.id)) order by t.sec, t.id), '[]')
      from gs_b_teams t left join gs_e_team e on e.team_id = t.id where exists (select 1 from gs_b_members m where m.team_id = t.id)),
    'spin', (select coalesce(jsonb_object_agg(ad::text, jsonb_build_object('g', g, 'y', y, 'r', rd)), '{}') from (
        select ad, count(*) filter (where color = 'g') g, count(*) filter (where color = 'y') y, count(*) filter (where color = 'r') rd from gs_e_spin group by ad) q),
    'rounds', (select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'sec', c.sec, 'status', c.status, 'card', c.card, 'p', c.plaintiff, 'd', c.defense, 'pn', gs_e_tname(c.plaintiff), 'dn', gs_e_tname(c.defense), 'result', c.result,
        'np', (select count(*) from gs_e_jury where round_id = c.id and side = 'p'), 'nd', (select count(*) from gs_e_jury where round_id = c.id and side = 'd'),
        'eligible', (select count(*) from gs_b_members m where m.sec = c.sec and m.team_id is not null and m.team_id not in (c.plaintiff, c.defense))) order by c.id), '[]')
      from gs_e_court c where c.batch is not distinct from s.batch and s.batch is not null),
    'contested', (select coalesce(jsonb_agg(jsonb_build_object('h', gs_b_hid(a.auditor), 'team', a.team_id, 'tn', gs_e_tname(a.team_id), 'q', jsonb_build_array(a.q1,a.q2,a.q3,a.q4), 'note', a.note, 'rnote', a.reply_note) order by a.at), '[]')
      from gs_e_audit a where a.reply = 'keep' and a.verdict is null),
    'audits', (select count(*) from gs_e_audit), 'fixes', (select count(*) from gs_e_audit where reply = 'fix'),
    'exits', (select count(*) from gs_e_exit), 'voted', (select count(*) from gs_e_vote));
end $$;

create or replace function gs_e_host_reset(p_pin text) returns boolean language plpgsql security definer set search_path = public as $$
begin
  if not gs_is_host(p_pin) then raise exception 'PIN ไม่ถูกต้อง'; end if;
  delete from gs_e_jury where true; delete from gs_e_court where true; delete from gs_e_audit where true; delete from gs_e_vote where true; delete from gs_e_exit where true; delete from gs_e_spin where true;
  delete from gs_e_member where true; delete from gs_e_team where true; delete from gs_e_pres where true;
  update gs_e_state set stage = 'lobby', batch = null, prep_until = null, winners = '{}' where id = 1; return true;
end $$;

revoke all on function gs_e_beat(text,int,int,int), gs_e_host_round(text,int,int,int), gs_e_host_pair(text), gs_e_host_round_status(text,text), gs_e_host_batch_end(text), gs_e_rounds_prep(text), gs_e_host_board(text), gs_e_host_reset(text) from public;
grant execute on function gs_e_beat(text,int,int,int), gs_e_host_round(text,int,int,int), gs_e_host_pair(text), gs_e_host_round_status(text,text), gs_e_host_batch_end(text), gs_e_rounds_prep(text), gs_e_host_board(text), gs_e_host_reset(text) to anon, authenticated;
