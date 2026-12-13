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
