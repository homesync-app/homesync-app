-- Run in a transaction that is ALWAYS rolled back. QA fixtures only.
-- Splits, dates, planned payments, notifications and summaries (20261225130000).
-- Every check runs; the script fails at the end listing the ones that did not hold.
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
  c_friends constant uuid := '33333333-3333-3333-3333-333333333333';
  c_nico constant uuid := '33330000-0000-0000-0000-000000000001';
  c_cami constant uuid := '33330000-0000-0000-0000-000000000002';
  c_family constant uuid := '44444444-4444-4444-4444-444444444444';
  c_blas constant uuid := '44440000-0000-0000-0000-000000000001';
  c_couple constant uuid := '22222222-2222-2222-2222-222222222222';
  c_alex constant uuid := '22220000-0000-0000-0000-000000000001';
  c_mora constant uuid := '22220000-0000-0000-0000-000000000002';
  v_failed text[] := '{}';
  v_id uuid;
  v_other uuid;
  v_pool uuid;
  v_template uuid;
  v_planned uuid;
  v_text text;
  v_num numeric;
  v_n integer;
  r jsonb;
begin
  -- 1. The call the published 1.5.4 app makes still works (14 named arguments).
  perform pg_temp.act_as(c_nico);
  begin
    v_id := public.save_expense_v4(
      p_id := null, p_household_id := c_friends, p_title := 'QA solo Cami',
      p_amount := 1000, p_category := 'other', p_paid_by := c_nico,
      p_paid_at := now(), p_description := null, p_split_type := 'equal',
      p_is_shared := true, p_type := 'expense',
      p_splits := jsonb_build_array(jsonb_build_object('user_id', c_cami, 'amount', 1000)),
      p_receipt_path := null, p_pool_id := null);
    -- 2. Choosing one person means that person, not the whole household.
    select count(*) into v_n from public.expense_splits where expense_id = v_id;
    if v_n <> 1 then v_failed := v_failed || format('single split went to %s people', v_n); end if;
  exception when others then v_failed := v_failed || ('published app call: ' || sqlerrm); end;

  -- 3. Without explicit splits a family divides between adults only.
  perform pg_temp.act_as(c_blas);
  v_id := public.save_expense_v4(
    p_household_id := c_family, p_title := 'QA familia', p_amount := 100,
    p_category := 'other', p_paid_by := c_blas, p_split_type := 'equal');
  select count(*) into v_n from public.expense_splits s
  join public.household_members m on m.user_id = s.user_id and m.household_id = c_family
  where s.expense_id = v_id and m.member_type in ('child', 'teen');
  if v_n > 0 then v_failed := v_failed || format('%s children owe a family expense', v_n); end if;

  -- 4. Parts that do not add up to the total are rejected.
  perform pg_temp.act_as(c_nico);
  begin
    perform public.save_expense_v4(
      p_household_id := c_friends, p_title := 'QA no cierra', p_amount := 1000,
      p_category := 'other', p_paid_by := c_nico, p_split_type := 'fixed',
      p_splits := jsonb_build_array(jsonb_build_object('user_id', c_cami, 'amount', 300)));
    v_failed := v_failed || 'splits that do not add up were accepted'::text;
  exception when others then null; end;

  -- 5. Saving twice with the same request id keeps one expense, with the last values.
  begin
    execute $q$select public.save_expense_v4(p_household_id := $1, p_title := 'QA reintento',
      p_amount := 10, p_category := 'other', p_paid_by := $2, p_split_type := 'personal',
      p_request_id := 'qa-smoke-retry')$q$ into v_id using c_friends, c_nico;
    execute $q$select public.save_expense_v4(p_household_id := $1, p_title := 'QA reintento',
      p_amount := 20, p_category := 'other', p_paid_by := $2, p_split_type := 'personal',
      p_request_id := 'qa-smoke-retry')$q$ into v_other using c_friends, c_nico;
    select amount into v_num from public.expenses where id = v_id;
    if v_id <> v_other or v_num <> 20 then
      v_failed := v_failed || 'a retried save duplicated the expense'::text; end if;
  exception when others then v_failed := v_failed || ('retry: ' || sqlerrm); end;

  -- 6. Renaming an expense drops the translated title it had.
  v_id := public.save_expense_v4(p_household_id := c_friends, p_title := 'Netflix',
    p_amount := 10, p_category := 'entertainment', p_paid_by := c_nico, p_split_type := 'personal');
  perform public.save_expense_v4(p_id := v_id, p_household_id := c_friends, p_title := 'Cine',
    p_amount := 10, p_category := 'entertainment', p_paid_by := c_nico, p_split_type := 'personal');
  select title_key into v_text from public.expenses where id = v_id;
  if v_text is not null then v_failed := v_failed || ('renamed expense still shows ' || v_text); end if;

  -- 7. A day picked in the calendar stays on that day in the household's month.
  v_id := public.save_expense_v4(p_household_id := c_friends, p_title := 'QA dia uno',
    p_amount := 10, p_category := 'other', p_paid_by := c_nico, p_split_type := 'personal',
    p_paid_at := '2026-11-01T00:00:00Z');
  select to_char(paid_at at time zone 'America/Argentina/Buenos_Aires', 'YYYY-MM-DD')
  into v_text from public.expenses where id = v_id;
  if v_text <> '2026-11-01' then v_failed := v_failed || ('picked Nov 1, counted on ' || v_text); end if;

  -- 8. Settling: balance goes to zero and the other person reads it as a payment.
  perform pg_temp.act_as(c_alex);
  r := public.settle_debt_v1('qa-smoke-settle', c_couple, c_alex, c_mora, 50);
  if r->>'success' is distinct from 'true' then v_failed := v_failed || ('settle: ' || r::text); end if;
  select params->>'kind' into v_text from public.notifications
  where related_entity_id = (r->>'expense_id')::uuid and user_id = c_mora;
  if v_text is distinct from 'settlement' then
    v_failed := v_failed || format('settlement notified as %s', v_text); end if;

  -- 9. A shared income is not announced as spending, an allowance is not announced twice.
  v_id := public.save_expense_v4(p_household_id := c_couple, p_title := 'QA ingreso',
    p_amount := 50, p_category := 'salary', p_paid_by := c_alex, p_split_type := 'equal', p_type := 'income');
  select params->>'kind' into v_text from public.notifications
  where related_entity_id = v_id and user_id = c_mora;
  if v_text is distinct from 'income' then v_failed := v_failed || format('income notified as %s', v_text); end if;
  insert into public.expenses(household_id, created_by_id, title, category, amount, paid_by, type, split_type, is_shared)
  values (c_couple, c_alex, 'Mesada de QA', 'allowance', 10, c_mora, 'income', 'personal', false) returning id into v_id;
  if exists (select 1 from public.notifications where related_entity_id = v_id) then
    v_failed := v_failed || 'allowance announced twice'::text; end if;

  -- 10. Deleting the payment of a bill makes the bill due again.
  insert into public.expense_templates(household_id, title, default_amount, category, day_of_month, split_type, payer_default, next_execution_date)
  values (c_couple, 'QA alquiler', 500, 'rent', 10, 'equal', c_alex, date_trunc('month', current_date) + interval '9 days')
  returning id into v_template;
  perform public.process_recurring_expenses(c_couple);
  select id into v_planned from public.planned_expenses where template_id = v_template order by due_date limit 1;
  r := public.pay_planned_expense(v_planned, 500, now(), c_alex::text);
  if r->>'success' is distinct from 'true' then v_failed := v_failed || ('pay planned: ' || r::text); end if;
  perform public.delete_expense_v1((r->>'expense_id')::uuid);
  select status into v_text from public.planned_expenses where id = v_planned;
  if v_text <> 'pending' then v_failed := v_failed || format('bill stays %s after deleting its payment', v_text); end if;

  -- 11. Changing the amount keeps what is overdue, and a month never gets two bills.
  update public.planned_expenses set due_date = current_date - 40 where id = v_planned;
  update public.expense_templates set default_amount = 600 where id = v_template;
  if not exists (select 1 from public.planned_expenses where id = v_planned) then
    v_failed := v_failed || 'editing a bill erased the overdue one'::text; end if;
  delete from public.planned_expenses where template_id = v_template;
  insert into public.planned_expenses(household_id, template_id, title, amount, category, split_type, payer_default, due_date, status)
  values (c_couple, v_template, 'QA alquiler', 500, 'rent', 'equal', c_alex, date_trunc('month', current_date)::date, 'paid');
  update public.expense_templates set day_of_month = 28, next_execution_date = date_trunc('month', current_date) + interval '27 days'
  where id = v_template;
  perform public.process_recurring_expenses(c_couple);
  select max(c) into v_n from (select count(*) c from public.planned_expenses
    where template_id = v_template group by date_trunc('month', due_date)) x;
  if v_n > 1 then v_failed := v_failed || format('%s bills in the same month', v_n); end if;
  if (select count(*) from public.planned_expenses where template_id = v_template and status = 'pending') = 0 then
    v_failed := v_failed || 'the next bill was not created'::text; end if;

  -- 12. Pools keep the cents.
  perform pg_temp.act_as(c_nico);
  insert into public.expense_pools(household_id, name, created_by) values (c_friends, 'QA fondo', c_nico) returning id into v_pool;
  perform public.save_expense_v4(p_household_id := c_friends, p_title := 'QA fondo', p_amount := 10.55,
    p_category := 'other', p_paid_by := c_nico, p_split_type := 'fixed', p_pool_id := v_pool,
    p_splits := jsonb_build_array(jsonb_build_object('user_id', c_cami, 'amount', 10.55)));
  r := public.get_pool_summary_v1(v_pool);
  if (r->>'total')::numeric <> 10.55 then v_failed := v_failed || format('pool total %s instead of 10.55', r->>'total'); end if;

  -- 13. The trend cuts months on the household's calendar, like the summary.
  select coalesce(sum(spent), 0) into v_num from public.get_monthly_spend_trend_v1(c_friends, 6)
  where month_start = date_trunc('month', current_date)::date;
  perform public.save_expense_v4(p_household_id := c_friends, p_title := 'QA borde', p_amount := 777,
    p_category := 'other', p_paid_by := c_nico, p_split_type := 'personal',
    p_paid_at := date_trunc('month', current_date) + interval '1 hour');
  if (select coalesce(sum(spent), 0) from public.get_monthly_spend_trend_v1(c_friends, 6)
      where month_start = date_trunc('month', current_date)::date) <> v_num then
    v_failed := v_failed || 'last night of the month counted in the next one'::text; end if;

  -- 14. A 100/0 agreement can be saved.
  perform pg_temp.act_as(c_alex);
  begin
    v_id := public.save_expense_v4(p_household_id := c_couple, p_title := 'QA todo Alex', p_amount := 100,
      p_category := 'other', p_paid_by := c_alex, p_split_type := 'equal',
      p_splits := jsonb_build_array(
        jsonb_build_object('user_id', c_alex, 'amount', 100),
        jsonb_build_object('user_id', c_mora, 'amount', 0)));
  exception when others then v_failed := v_failed || ('100/0 split: ' || sqlerrm); end;

  -- 15. Nobody without a session can touch money.
  if has_function_privilege('anon', 'public.delete_expense_v1(uuid)', 'execute') then
    v_failed := v_failed || 'anon can delete'::text; end if;
  for v_text in select p.oid::regprocedure::text from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname in ('save_expense_v4', 'settle_debt_v1',
      'get_monthly_spend_trend_v1', 'get_pool_summary_v1', 'get_month_recap_v1', 'pay_planned_expense')
    and (has_function_privilege('anon', p.oid, 'execute')
      or not has_function_privilege('authenticated', p.oid, 'execute')
      or not has_function_privilege('service_role', p.oid, 'execute'))
  loop v_failed := v_failed || ('wrong grants on ' || v_text); end loop;
  select count(*) into v_n from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public' and p.proname = 'save_expense_v4';
  if v_n <> 1 then v_failed := v_failed || format('%s versions of save_expense_v4', v_n); end if;

  if cardinality(v_failed) > 0 then
    raise exception E'% finance checks failed:\n - %', cardinality(v_failed), array_to_string(v_failed, E'\n - ');
  end if;
end;
$$;

select 'PASS: splits, retries, dates, bills, settlements, notifications, pools, trend, grants' as result;
rollback;
