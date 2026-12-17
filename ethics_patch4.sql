-- ===== เกาะ 3 · patch 4 =====
-- 1) ทีมจำเลยเขียน "คำตอบ" ต่อการ์ดของโจทก์ หลังจับคู่ (แก้ปัญหาแก้ต่างไม่ตรงโจทย์)
-- 2) จับคู่แล้วเริ่มนับเวลา 4 นาทีให้จำเลยเขียนคำตอบ (host เปิดโหวตเมื่อไหร่ก็ได้)
-- 3) ลดจำนวน query ใน gs_e_beat (ลดภาระฐานข้อมูลตอนเด็กเล่นพร้อมกันเยอะ)
-- รันได้ซ้ำ ไม่ลบข้อมูล

alter table gs_e_court add column if not exists reply text not null default '';
create index if not exists gs_e_court_batch_sec on gs_e_court(batch, sec);
create index if not exists gs_e_pres_at on gs_e_pres(at desc);

create or replace function gs_e_reply_set(p_id text, p_round int, p_text text) returns boolean language plpgsql security definer set search_path = public as $$
declare m gs_b_members := gs_e_me_row(p_id); c gs_e_court;
begin
  select * into c from gs_e_court where id = p_round;
  if not found then raise exception 'ไม่พบรอบศาล'; end if;
  if m.team_id is distinct from c.defense then raise exception 'เฉพาะทีมจำเลยของคู่นี้เท่านั้น'; end if;
  if c.status <> 'argue' then raise exception 'ช่วงเขียนคำตอบปิดแล้ว'; end if;
  update gs_e_court set reply = left(coalesce(p_text,''), 1500) where id = p_round; return true;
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
  update gs_e_state set stage = 'court', batch = v_b, prep_until = case when prep_until is null or prep_until < now() then now() + interval '4 minutes' else prep_until end where id = 1; return v_id;
end $$;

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
  update gs_e_state set stage = 'court', batch = v_b, prep_until = case when prep_until is null or prep_until < now() then now() + interval '4 minutes' else prep_until end where id = 1;
  return jsonb_build_object('pairs', n, 'sitout', v_left);
end $$;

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
    select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'status', c.status, 'card', c.card, 'p', c.plaintiff, 'd', c.defense,
        'pn', coalesce(nullif(tp.name,''), 'ทีม ' || tp.code), 'dn', coalesce(nullif(td.name,''), 'ทีม ' || td.code),
        'side', case when m.team_id = c.plaintiff then 'p' when m.team_id = c.defense then 'd' else 'j' end,
        'voted', (select side from gs_e_jury where round_id = c.id and pid = p_id), 'result', c.result) order by c.id), '[]') into v_round
      from gs_e_court c join gs_b_teams tp on tp.id = c.plaintiff join gs_b_teams td on td.id = c.defense where c.batch = s.batch and c.sec = m.sec;
  end if;
  select coalesce(jsonb_agg(jsonb_build_array(hid, x, y, d)), '[]') into v_oth
    from (select hid, x, y, d from gs_e_pres where at > now() - interval '25 seconds' and pid <> p_id order by at desc limit 150) o;
  return jsonb_build_object('open', s.open, 'stage', s.stage, 'now', (extract(epoch from now()) * 1000)::bigint,
    'prep', case when s.prep_until is null then null else (extract(epoch from s.prep_until) * 1000)::bigint end,
    'team', v_team, 'rounds', v_round, 'others', v_oth, 'sec', m.sec, 'winners', s.winners);
end $$;

create or replace function gs_e_rounds_prep(p_id text) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare m gs_b_members := gs_e_me_row(p_id); s gs_e_state;
begin
  select * into s from gs_e_state where id = 1;
  if s.batch is null then return '{}'::jsonb; end if;
  return (select coalesce(jsonb_object_agg(c.id::text, jsonb_build_object(
      'p', coalesce((select prep from gs_e_team where team_id = c.plaintiff), ''), 'd', coalesce(c.reply, ''))), '{}')
    from gs_e_court c where c.batch = s.batch and c.sec = m.sec);
end $$;

revoke all on function gs_e_reply_set(text,int,text), gs_e_beat(text,int,int,int), gs_e_host_round(text,int,int,int), gs_e_host_pair(text), gs_e_rounds_prep(text) from public;
grant execute on function gs_e_reply_set(text,int,text), gs_e_beat(text,int,int,int), gs_e_host_round(text,int,int,int), gs_e_host_pair(text), gs_e_rounds_prep(text) to anon, authenticated;

select 'ok' as patch4, (select count(*) from information_schema.columns where table_name='gs_e_court' and column_name='reply') as reply_col;
