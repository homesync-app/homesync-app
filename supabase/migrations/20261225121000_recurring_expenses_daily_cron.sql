-- Los gastos recurrentes de cada mes se generaban solo cuando alguien abría
-- Finanzas. Si nadie entraba, el vencimiento no existía y
-- generate_planned_payment_reminders_v1 no tenía qué avisar: el recordatorio
-- faltaba justo cuando más servía.
--
-- Alcanza a los hogares Premium, que son los que reciben recordatorios. En los
-- demás, la app los sigue generando al entrar, sin llenar de vencimientos
-- viejos a hogares que ya no la usan.
create or replace function public.process_due_recurring_expenses_v1()
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  v_household_id uuid;
  v_processed integer := 0;
  v_failed integer := 0;
begin
  for v_household_id in
    select distinct t.household_id
    from public.expense_templates t
    where t.is_active = true
      and t.household_id in (
        select h.id
        from public.households h
        where h.plan_tier <> 'free'
          and (h.premium_until is null or h.premium_until > now())
        union
        select hm.household_id
        from public.household_members hm
        join public.users u on u.id = hm.user_id
        where coalesce(u.is_premium, false) = true
          and (u.premium_until is null or u.premium_until > now())
      )
  loop
    begin
      perform public.finance_process_recurring_expenses_internal(v_household_id);
      v_processed := v_processed + 1;
    exception when others then
      -- Un hogar con datos raros no deja sin vencimientos a los demás.
      v_failed := v_failed + 1;
      raise warning 'process_due_recurring_expenses_v1: household % failed: %',
        v_household_id, sqlerrm;
    end;
  end loop;

  return jsonb_build_object(
    'success', v_failed = 0,
    'processed', v_processed,
    'failed', v_failed,
    'run_date', current_date
  );
end;
$function$;

revoke all on function public.process_due_recurring_expenses_v1()
  from public, anon, authenticated;
grant execute on function public.process_due_recurring_expenses_v1()
  to service_role;

-- 11:45 UTC: antes de planned-payment-reminders-daily (12:00 UTC).
select cron.schedule(
  'process-recurring-expenses-daily',
  '45 11 * * *',
  'select public.process_due_recurring_expenses_v1();'
);
