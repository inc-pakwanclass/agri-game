-- Patch 3: ปุ่มล้างเกาะ 3 (Supabase API บล็อก delete ที่ไม่มี where) + ล้างข้อมูลทดสอบ
create or replace function gs_e_host_reset(p_pin text) returns boolean language plpgsql security definer set search_path = public as $$
begin
  if not gs_is_host(p_pin) then raise exception 'PIN ไม่ถูกต้อง'; end if;
  delete from gs_e_jury where true; delete from gs_e_court where true; delete from gs_e_audit where true; delete from gs_e_vote where true; delete from gs_e_exit where true; delete from gs_e_spin where true;
  delete from gs_e_member where true; delete from gs_e_team where true; delete from gs_e_pres where true;
  update gs_e_state set stage = 'lobby', batch = null, prep_until = null, winners = '{}' where id = 1; return true;
end $$;
-- ล้างข้อมูลเกาะ 3 ตอนนี้ + ลบทีม/สมาชิกทดสอบ (ไม่แตะนักศึกษาจริง)
delete from gs_e_jury where true; delete from gs_e_court where true; delete from gs_e_audit where true;
delete from gs_e_vote where true; delete from gs_e_exit where true; delete from gs_e_spin where true;
delete from gs_e_member where true; delete from gs_e_team where true; delete from gs_e_pres where true;
update gs_e_state set stage='lobby', batch=null, prep_until=null, winners='{}' where id=1;
delete from gs_b_members where tester = true;
delete from gs_b_teams where code in ('TSTA','TSTB','TSTC');
select (select count(*) from gs_b_teams where code like 'TST%') test_teams,
       (select count(*) from gs_b_members where tester) test_members,
       (select stage from gs_e_state) e_stage;
