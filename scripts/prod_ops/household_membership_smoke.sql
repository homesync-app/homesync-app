-- Run in a transaction that is ALWAYS rolled back. QA fixtures only.
-- Membership, invitations, recurring cron and account deletion (20261225*).
begin;

create function pg_temp.act_as(p_user uuid) returns void language sql as $$
  select set_config('request.jwt.claims', jsonb_build_object(
    'sub', coalesce(firebase_uid, id::text), 'role', 'authenticated',
    'iss', 'https://securetoken.google.com/homesync-prod-r7-123',
    'aud', 'homesync-prod-r7-123')::text, true)
  from public.users where id = p_user;
$$;

do $$
declare
  c_home constant uuid := '33333333-3333-3333-3333-333333333333';
  c_nico constant uuid := '33330000-0000-0000-0000-000000000001';
  c_cami constant uuid := '33330000-0000-0000-0000-000000000002';
  c_juli constant uuid := '33330000-0000-0000-0000-000000000003';
  c_luna constant uuid := '11110000-0000-0000-0000-000000000001';
  c_solo constant uuid := '11111111-1111-1111-1111-111111111111';
  v_code text;
  v_rows integer;
  r jsonb;
begin
  if exists (
    select 1 from public.household_members m
    where coalesce(m.member_type, 'parent') in ('parent', 'guardian')
      and not exists (
        select 1 from public.household_members o
        where o.household_id = m.household_id and o.role = 'owner'
      )
  ) then raise exception 'A household with adults has no owner'; end if;

  -- A member cannot remove anyone; the owner can.
  perform pg_temp.act_as(c_juli);
  set local role authenticated;
  r := public.remove_household_member_v1(c_home, c_cami);
  if r->>'error' is distinct from 'not_allowed' then
    raise exception 'A plain member could remove: %', r; end if;
  reset role;

  perform pg_temp.act_as(c_nico);
  set local role authenticated;
  v_code := public.generate_household_invitation(c_home);
  r := public.remove_household_member_v1(c_home, c_nico);
  if r->>'success' = 'true' then raise exception 'Owner removed themselves'; end if;
  r := public.remove_household_member_v1(c_home, c_cami);
  if r->>'success' is distinct from 'true' then raise exception 'Remove failed: %', r; end if;
  reset role;
  if exists (select 1 from public.household_members where household_id = c_home and user_id = c_cami)
  then raise exception 'The removed member is still there'; end if;

  -- The removed person cannot walk back in: not directly, not with the old code.
  perform pg_temp.act_as(c_cami);
  set local role authenticated;
  begin
    insert into public.household_members(household_id, user_id, role)
    values (c_home, c_cami, 'member');
    raise exception 'SELF_INSERT_ALLOWED';
  exception
    when insufficient_privilege then null;
  end;
  r := public.join_household_by_code(v_code);
  if r->>'error' is distinct from 'invalid_code' then
    raise exception 'The old code still works: %', r; end if;
  reset role;

  -- With a new code, someone alone moves in and their empty household goes away.
  perform pg_temp.act_as(c_nico);
  set local role authenticated;
  v_code := public.generate_household_invitation(c_home);
  reset role;
  perform pg_temp.act_as(c_luna);
  set local role authenticated;
  r := public.join_household_by_code(v_code);
  if r->>'success' is distinct from 'true' then raise exception 'Join failed: %', r; end if;
  reset role;
  if exists (select 1 from public.households where id = c_solo)
  then raise exception 'The empty household was not deleted'; end if;

  -- The owner deletes the account: data is anonymized and someone inherits.
  insert into public.user_feedback(user_id, email, type, title, description, platform, wants_email_response)
  values (c_nico::text, 'smoke@homesync.local', 'suggestion', 'QA rollback only', 'Membership smoke', 'unknown', false);
  perform pg_temp.act_as(c_nico);
  set local role authenticated;
  r := public.delete_account();
  if r->>'success' is distinct from 'true' then raise exception 'Delete account failed: %', r; end if;
  reset role;
  if exists (select 1 from public.user_feedback where email = 'smoke@homesync.local' or user_id = c_nico::text)
  then raise exception 'Feedback still identifies the person'; end if;
  select count(*) into v_rows from public.household_members
  where household_id = c_home and role = 'owner';
  if v_rows <> 1 then raise exception 'Expected one owner, found %', v_rows; end if;

  -- Cron entry points work and are not callable from the app.
  r := public.process_due_recurring_expenses_v1();
  if r->>'success' is distinct from 'true' then raise exception 'Recurring failed: %', r; end if;
  raise notice 'recurring: %', r;
  r := public.generate_partner_invite_reminders_v1();
  if r->>'success' is distinct from 'true' then raise exception 'Reminders failed: %', r; end if;
  raise notice 'invite reminders: %', r;
  if has_function_privilege('authenticated', 'public.process_due_recurring_expenses_v1()', 'execute')
    or has_function_privilege('authenticated', 'public.generate_partner_invite_reminders_v1()', 'execute')
    or has_function_privilege('anon', 'public.remove_household_member_v1(uuid,uuid)', 'execute')
    or has_function_privilege('anon', 'public.delete_account()', 'execute')
  then raise exception 'Unexpected execute grant'; end if;
  if (select count(*) from cron.job where active and jobname in
      ('partner-invite-reminders-daily', 'process-recurring-expenses-daily')) <> 2
  then raise exception 'Missing cron jobs'; end if;
end;
$$;

select 'PASS: remove member, self-insert denied, old code dead, join, account deletion, owner inherited, crons' as result;
rollback;
