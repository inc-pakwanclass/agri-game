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
