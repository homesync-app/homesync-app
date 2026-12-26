-- Finanzas: que lo que se carga sea lo que se cuenta.
-- Verificación: scripts/prod_ops/finance_accuracy_smoke.sql

create schema if not exists private;

-- Monto para los textos que arma la base ("$ 14.514", "$ 12,50").
create or replace function private.finance_amount_label(p_amount numeric)
returns text
language sql
immutable
set search_path to 'public'
as $function$
  select '$ ' || translate(
    case
      when round(p_amount, 2) = trunc(p_amount)
        then to_char(p_amount, 'FM999G999G999G990')
      else to_char(round(p_amount, 2), 'FM999G999G999G990D00')
    end,
    ',.', '.,'
  );
$function$;
revoke all on function private.finance_amount_label(numeric) from public, anon, authenticated;

-- 1. Fechas ---------------------------------------------------------------
-- La app publicada manda el día elegido como medianoche sin zona horaria. Leído
-- en UTC cae la noche anterior en América: un gasto del día 1 contaba en el mes
-- pasado. El mediodía UTC es el mismo día en todas las zonas que usa la app.
create or replace function public.normalize_expense_paid_at()
returns trigger
language plpgsql
set search_path to 'public'
as $function$
begin
  if new.paid_at = date_trunc('day', new.paid_at at time zone 'UTC') at time zone 'UTC' then
    new.paid_at := new.paid_at + interval '12 hours';
  end if;
  return new;
end;
$function$;
revoke all on function public.normalize_expense_paid_at() from public, anon, authenticated;

drop trigger if exists trg_normalize_expense_paid_at on public.expenses;
create trigger trg_normalize_expense_paid_at
  before insert or update of paid_at on public.expenses
  for each row execute function public.normalize_expense_paid_at();

update public.expenses
set paid_at = paid_at + interval '12 hours'
where paid_at = date_trunc('day', paid_at at time zone 'UTC') at time zone 'UTC';

-- 2. Guardar un gasto ------------------------------------------------------
drop function if exists public.save_expense_v4(
  uuid, uuid, text, numeric, text, uuid, timestamptz, text, text, boolean, text, jsonb, text, uuid
);

CREATE OR REPLACE FUNCTION public.save_expense_v4(p_id uuid DEFAULT NULL::uuid, p_household_id uuid DEFAULT NULL::uuid, p_title text DEFAULT NULL::text, p_amount numeric DEFAULT NULL::numeric, p_category text DEFAULT NULL::text, p_paid_by uuid DEFAULT NULL::uuid, p_paid_at timestamp with time zone DEFAULT now(), p_description text DEFAULT NULL::text, p_split_type text DEFAULT 'equal'::text, p_is_shared boolean DEFAULT true, p_type text DEFAULT 'expense'::text, p_splits jsonb DEFAULT NULL::jsonb, p_receipt_path text DEFAULT NULL::text, p_pool_id uuid DEFAULT NULL::uuid, p_request_id text DEFAULT NULL::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_uid UUID := public.current_app_user_id();
    v_expense_id UUID := p_id;
    v_is_shared BOOLEAN := p_is_shared;
    v_split_type TEXT := lower(coalesce(p_split_type, 'equal'));
    v_request_id TEXT := NULLIF(btrim(p_request_id), '');
    v_split_total NUMERIC;
    v_household_id UUID := p_household_id;
    v_rows_updated INT := 0;
BEGIN
    IF v_uid IS NULL THEN
      RAISE EXCEPTION 'Not authenticated';
    END IF;

    IF v_household_id IS NULL THEN
      SELECT household_id INTO v_household_id
      FROM public.household_members
      WHERE user_id = v_uid
      LIMIT 1;
    END IF;

    IF v_household_id IS NULL THEN
      RAISE EXCEPTION 'Household not found for user';
    END IF;

    IF NOT EXISTS (
      SELECT 1 FROM public.household_members hm
      WHERE hm.household_id = v_household_id AND hm.user_id = v_uid
    ) THEN
      RAISE EXCEPTION 'User is not member of household';
    END IF;

    IF p_paid_by IS NULL OR NOT EXISTS (
      SELECT 1 FROM public.household_members hm
      WHERE hm.household_id = v_household_id AND hm.user_id = p_paid_by
    ) THEN
      RAISE EXCEPTION 'paid_by must be a member of the household';
    END IF;

    IF p_pool_id IS NOT NULL AND NOT EXISTS (
      SELECT 1 FROM public.expense_pools ep
      WHERE ep.id = p_pool_id
        AND ep.household_id = v_household_id
        AND ep.status = 'active'
    ) THEN
      RAISE EXCEPTION 'Pool not found or not active in this household';
    END IF;

    IF v_split_type IN ('personal', 'gift') THEN
      v_is_shared := false;
    END IF;

    -- Un reintento (timeout, cola sin conexión) cae sobre el gasto que ya se
    -- guardó y lo deja con los últimos datos, en vez de duplicarlo.
    IF v_expense_id IS NULL AND v_request_id IS NOT NULL THEN
      SELECT e.id INTO v_expense_id
      FROM public.expenses e
      WHERE e.request_id = v_request_id
        AND e.household_id = v_household_id
        AND e.created_by_id = v_uid;
    END IF;

    IF v_expense_id IS NULL THEN
      INSERT INTO public.expenses (
        household_id, created_by_id, title, description, category,
        amount, paid_by, paid_at, split_type, is_shared, type, receipt_path,
        pool_id, request_id
      ) VALUES (
        v_household_id, v_uid, p_title, p_description, p_category,
        p_amount, p_paid_by, COALESCE(p_paid_at, now()), v_split_type, v_is_shared,
        p_type::transaction_type, p_receipt_path, p_pool_id, v_request_id
      ) RETURNING id INTO v_expense_id;
    ELSE
      UPDATE public.expenses
      SET
        title        = p_title,
        -- Se recalcula con el título nuevo; si quedaba la anterior, la app
        -- seguía mostrando el nombre viejo.
        title_key    = NULL,
        description  = p_description,
        category     = p_category,
        amount       = p_amount,
        paid_by      = p_paid_by,
        paid_at      = COALESCE(p_paid_at, paid_at),
        split_type   = v_split_type,
        is_shared    = v_is_shared,
        type         = p_type::transaction_type,
        receipt_path = p_receipt_path,
        pool_id      = p_pool_id,
        updated_at   = NOW()
      WHERE id = v_expense_id
        AND household_id = v_household_id
        AND created_by_id = v_uid;

      GET DIAGNOSTICS v_rows_updated = ROW_COUNT;
      IF v_rows_updated = 0 THEN
        RAISE EXCEPTION 'Expense not found or not owned by user';
      END IF;

      DELETE FROM public.expense_splits WHERE expense_id = v_expense_id;
    END IF;

    IF v_split_type IN ('gift', 'personal') THEN
      INSERT INTO public.expense_splits (expense_id, user_id, amount)
      VALUES (v_expense_id, p_paid_by, p_amount);

    ELSIF p_splits IS NOT NULL AND jsonb_array_length(p_splits) > 0 THEN
      IF EXISTS (
        SELECT 1 FROM jsonb_array_elements(p_splits) s
        WHERE NOT EXISTS (
          SELECT 1 FROM public.household_members hm
          WHERE hm.household_id = v_household_id
            AND hm.user_id = (s->>'user_id')::UUID
        )
      ) THEN
        RAISE EXCEPTION 'One or more split users are not household members';
      END IF;

      SELECT COALESCE(SUM((s->>'amount')::NUMERIC), 0) INTO v_split_total
      FROM jsonb_array_elements(p_splits) s;
      IF abs(v_split_total - p_amount) > 0.05 THEN
        RAISE EXCEPTION 'Splits add up to % but the expense is %',
          v_split_total, p_amount;
      END IF;

      -- Una parte en cero (acuerdo 100/0) no es una fila: la restricción de la
      -- tabla la rechaza y el gasto no se podía guardar.
      INSERT INTO public.expense_splits (expense_id, user_id, amount)
      SELECT v_expense_id, (s->>'user_id')::UUID, (s->>'amount')::NUMERIC
      FROM jsonb_array_elements(p_splits) AS s
      WHERE (s->>'amount')::NUMERIC > 0;

    ELSIF v_split_type = 'equal' THEN
      -- Sin detalle: entre quienes reparten gastos. En familia, solo adultos.
      WITH eligible AS (
        SELECT hm.user_id
        FROM public.household_members hm
        JOIN public.households h ON h.id = hm.household_id
        WHERE hm.household_id = v_household_id
          AND (
            lower(coalesce(h.household_type, 'couple')) IN ('friends', 'roommates')
            OR coalesce(hm.member_type, 'parent') IN ('parent', 'guardian', 'adult')
          )
      )
      INSERT INTO public.expense_splits (expense_id, user_id, amount)
      SELECT v_expense_id, e.user_id, p_amount / count(*) OVER ()
      FROM eligible e;

    ELSE
      RAISE EXCEPTION 'A % split needs the amount of each member', v_split_type;
    END IF;

    RETURN v_expense_id;
END;
$function$
;

revoke all on function public.save_expense_v4(
  uuid, uuid, text, numeric, text, uuid, timestamptz, text, text, boolean, text, jsonb, text, uuid, text
) from public, anon;
grant execute on function public.save_expense_v4(
  uuid, uuid, text, numeric, text, uuid, timestamptz, text, text, boolean, text, jsonb, text, uuid, text
) to authenticated, service_role;

CREATE OR REPLACE FUNCTION public.pay_planned_expense(p_planned_id uuid, p_amount numeric, p_paid_at timestamp with time zone, p_paid_by text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_uid UUID := public.current_app_user_id();
  v_payer_uuid UUID;
  v_expense_id UUID;
  v_household_id UUID;
  v_household_type TEXT;
  v_title TEXT;
  v_title_key TEXT;
  v_category TEXT;
  v_split_type TEXT;
  v_type TEXT;
  v_status TEXT;
  v_template_id UUID;
  v_goal_id UUID;
  v_is_shared BOOLEAN;
  v_ratio NUMERIC;
  v_anchor UUID;
  v_split_member_count INT;
BEGIN
  IF v_uid IS NULL THEN
    RETURN jsonb_build_object('success', false, 'message', 'Not authenticated');
  END IF;

  IF p_amount IS NULL OR p_amount <= 0 THEN
    RETURN jsonb_build_object('success', false, 'message', 'Amount must be greater than 0');
  END IF;

  SELECT pe.household_id, h.household_type, pe.title, pe.title_key, pe.category,
         pe.split_type, coalesce(pe.type, 'expense'), pe.status, pe.template_id
  INTO v_household_id, v_household_type, v_title, v_title_key, v_category,
       v_split_type, v_type, v_status, v_template_id
  FROM public.planned_expenses pe
  JOIN public.households h ON h.id = pe.household_id
  WHERE pe.id = p_planned_id
  FOR UPDATE OF pe;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('success', false, 'message', 'Planned expense not found');
  END IF;

  IF v_status <> 'pending' THEN
    RETURN jsonb_build_object('success', false, 'message', 'Planned expense already processed');
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM public.household_members hm
    WHERE hm.household_id = v_household_id
      AND hm.user_id = v_uid
  ) THEN
    RETURN jsonb_build_object('success', false, 'message', 'User is not a member of this household');
  END IF;

  SELECT hm.user_id
  INTO v_payer_uuid
  FROM public.household_members hm
  JOIN public.users u ON u.id = hm.user_id
  WHERE hm.household_id = v_household_id
    AND (u.id::text = p_paid_by OR u.firebase_uid = p_paid_by)
    AND (
      lower(coalesce(v_household_type, 'couple')) IN ('friends', 'roommates')
      OR coalesce(hm.member_type, 'parent') IN ('parent', 'guardian', 'adult')
    )
  LIMIT 1;

  IF v_payer_uuid IS NULL THEN
    RETURN jsonb_build_object('success', false, 'message', 'Payer is not an eligible adult member of this household');
  END IF;

  v_is_shared := CASE
    WHEN lower(coalesce(v_split_type, 'equal')) IN ('personal', 'gift') THEN false
    ELSE true
  END;

  INSERT INTO public.expenses (
    household_id, created_by_id, title, title_key, amount, category, paid_by,
    paid_at, type, split_type, is_shared, planned_expense_id
  ) VALUES (
    v_household_id, v_uid, v_title, v_title_key, p_amount, v_category,
    v_payer_uuid, p_paid_at, v_type::public.transaction_type,
    coalesce(v_split_type, 'equal'), v_is_shared, p_planned_id
  ) RETURNING id INTO v_expense_id;

  UPDATE public.planned_expenses
  SET status = 'paid',
      expense_id = v_expense_id
  WHERE id = p_planned_id;

  IF lower(coalesce(v_split_type, 'equal')) IN ('personal', 'gift') THEN
    INSERT INTO public.expense_splits (expense_id, user_id, amount)
    VALUES (v_expense_id, v_payer_uuid, p_amount);
  ELSE
    SELECT default_split_ratio, split_ratio_anchor_id
    INTO v_ratio, v_anchor
    FROM public.households
    WHERE id = v_household_id;

    WITH split_members AS (
      SELECT hm.user_id
      FROM public.household_members hm
      WHERE hm.household_id = v_household_id
        AND (
          lower(coalesce(v_household_type, 'couple')) IN ('friends', 'roommates')
          OR coalesce(hm.member_type, 'parent') IN ('parent', 'guardian', 'adult')
        )
    )
    SELECT count(*) INTO v_split_member_count
    FROM split_members;

    IF v_split_member_count = 2
       AND v_anchor IS NOT NULL
       AND v_ratio IS NOT NULL
       AND v_ratio <> 0.5
       AND EXISTS (
         SELECT 1
         FROM public.household_members hm
         WHERE hm.household_id = v_household_id
           AND hm.user_id = v_anchor
           AND (
             lower(coalesce(v_household_type, 'couple')) IN ('friends', 'roommates')
             OR coalesce(hm.member_type, 'parent') IN ('parent', 'guardian', 'adult')
           )
       ) THEN
      INSERT INTO public.expense_splits (expense_id, user_id, amount)
      SELECT
        v_expense_id,
        hm.user_id,
        CASE WHEN hm.user_id = v_anchor
             THEN p_amount * v_ratio
             ELSE p_amount * (1 - v_ratio)
        END
      FROM public.household_members hm
      WHERE hm.household_id = v_household_id
        AND CASE WHEN hm.user_id = v_anchor THEN v_ratio ELSE 1 - v_ratio END > 0
        AND (
          lower(coalesce(v_household_type, 'couple')) IN ('friends', 'roommates')
          OR coalesce(hm.member_type, 'parent') IN ('parent', 'guardian', 'adult')
        );
    ELSE
      INSERT INTO public.expense_splits (expense_id, user_id, amount)
      SELECT
        v_expense_id,
        hm.user_id,
        p_amount / NULLIF(v_split_member_count, 0)
      FROM public.household_members hm
      WHERE hm.household_id = v_household_id
        AND (
          lower(coalesce(v_household_type, 'couple')) IN ('friends', 'roommates')
          OR coalesce(hm.member_type, 'parent') IN ('parent', 'guardian', 'adult')
        );
    END IF;
  END IF;

  IF v_template_id IS NOT NULL AND v_type = 'expense' THEN
    SELECT et.goal_id INTO v_goal_id
    FROM public.expense_templates et
    JOIN public.savings_goals sg ON sg.id = et.goal_id
    WHERE et.id = v_template_id
      AND sg.archived_at IS NULL
      AND sg.completed_at IS NULL;

    IF v_goal_id IS NOT NULL THEN
      INSERT INTO public.savings_contributions (
        goal_id, user_id, amount, note, split_type, participants
      ) VALUES (
        v_goal_id, v_payer_uuid, p_amount, v_title, 'personal', '[]'::jsonb
      );
    END IF;
  END IF;

  RETURN jsonb_build_object(
    'success', true,
    'expense_id', v_expense_id,
    'goal_id', v_goal_id,
    'message', 'Planned expense paid successfully'
  );
END;
$function$
;

-- 3. Avisos ----------------------------------------------------------------
create or replace function public.handle_expense_notifications()
returns trigger
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  v_creator text;
  v_payer text;
  v_member uuid;
  v_kind text;
  v_member_kind text;
  v_actor text;
  v_amount text := private.finance_amount_label(new.amount);
begin
  -- La mesada ya tiene su propio aviso ("Te llegó la mesada").
  if new.category = 'allowance' then
    return new;
  end if;

  select nullif(split_part(btrim(full_name), ' ', 1), '') into v_creator
  from public.users where id = new.created_by_id;
  select nullif(split_part(btrim(full_name), ' ', 1), '') into v_payer
  from public.users where id = new.paid_by;
  v_creator := coalesce(v_creator, 'Alguien');
  v_payer := coalesce(v_payer, v_creator);

  v_kind := case
    when new.type::text = 'settlement' then 'settlement'
    when new.type::text = 'income' then 'income'
    when new.category = 'groceries' then 'groceries'
    else 'expense'
  end;

  for v_member in
    select user_id
    from public.household_members
    where household_id = new.household_id
      and user_id <> new.created_by_id
  loop
    -- Lo privado solo lo ve quien lo pagó.
    if not (coalesce(new.is_shared, true) or v_member = new.paid_by) then
      continue;
    end if;

    if v_member = new.paid_by and v_kind <> 'settlement' then
      v_member_kind := 'on_behalf';
      v_actor := v_creator;
    else
      v_member_kind := v_kind;
      v_actor := v_payer;
    end if;

    insert into public.notifications (
      household_id, user_id, created_by_id, title, body, type,
      related_entity_type, related_entity_id, params
    ) values (
      new.household_id,
      v_member,
      new.created_by_id,
      case when v_kind = 'settlement' then '¡Deuda saldada!' else 'Nuevo movimiento' end,
      case v_member_kind
        when 'settlement' then v_actor || ' saldó su deuda de ' || v_amount
        when 'income' then v_actor || ' registró el ingreso ' || new.title || ' (' || v_amount || ')'
        when 'on_behalf' then v_actor || ' cargó a tu nombre ' || new.title || ' (' || v_amount || ')'
        when 'groceries' then v_actor || ' compró en ' || new.title || ' (' || v_amount || ')'
        else v_actor || ' gastó en ' || new.title || ' (' || v_amount || ')'
      end,
      'expense_added',
      'expense',
      new.id,
      jsonb_build_object(
        'actor_name', v_actor,
        'expense_title', new.title,
        'amount', new.amount,
        'kind', v_member_kind
      )
    );
  end loop;

  return new;
end;
$function$;

CREATE OR REPLACE FUNCTION public.generate_settlement_reminders_v1()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_count integer := 0;
begin
  with premium_households as (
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
  ),
  divided as (
    select h.id
    from public.households h
    join premium_households ph on ph.id = h.id
    where coalesce(h.finance_mode, 'divided') <> 'shared'
  ),
  paid as (
    select e.household_id, e.paid_by as user_id, sum(e.amount) as amt
    from public.expenses e
    where e.household_id in (select id from divided)
      and e.type::text in ('expense', 'settlement')
      and coalesce(
        e.is_shared,
        case
          when lower(coalesce(e.split_type, 'equal')) in ('personal', 'gift')
            then false
          else true
        end
      ) = true
    group by 1, 2
  ),
  owed as (
    select e.household_id, es.user_id, sum(es.amount) as amt
    from public.expense_splits es
    join public.expenses e on e.id = es.expense_id
    where e.household_id in (select id from divided)
      and e.type::text in ('expense', 'settlement')
      and coalesce(
        e.is_shared,
        case
          when lower(coalesce(e.split_type, 'equal')) in ('personal', 'gift')
            then false
          else true
        end
      ) = true
    group by 1, 2
  ),
  net as (
    select
      coalesce(p.household_id, o.household_id) as household_id,
      coalesce(p.user_id, o.user_id) as user_id,
      coalesce(p.amt, 0) - coalesce(o.amt, 0) as balance
    from paid p
    full join owed o
      on o.household_id = p.household_id and o.user_id = p.user_id
  ),
  -- 1000 vale para pesos; en un hogar que carga en dólares nunca se alcanzaba.
  scale as (
    select e.household_id,
      least(1000, greatest(5, 0.25 * avg(e.amount))) as minimum
    from public.expenses e
    where e.household_id in (select id from divided)
      and e.type::text = 'expense'
      and coalesce(e.is_shared, true)
    group by 1
  ),
  debtors as (
    select n.household_id, n.user_id, -n.balance as debt
    from net n
    join public.household_members hm
      on hm.household_id = n.household_id and hm.user_id = n.user_id
    join scale s on s.household_id = n.household_id
    where n.balance <= -s.minimum
      and coalesce(hm.member_type, 'parent') in ('parent', 'guardian', 'adult')
  ),
  inserted as (
    insert into public.notifications (
      household_id, user_id, title, body, type,
      related_entity_type, related_entity_id, params
    )
    select
      d.household_id,
      d.user_id,
      'Cuentas pendientes',
      'Tenés ' || private.finance_amount_label(d.debt)
        || ' por saldar en tu hogar. Equilibralo desde Inicio.',
      'settlement_reminder',
      'household',
      d.household_id,
      jsonb_build_object('amount', round(d.debt, 2))
    from debtors d
    where not exists (
      select 1
      from public.notifications n
      where n.type = 'settlement_reminder'
        and n.user_id = d.user_id
        and n.household_id = d.household_id
        and n.created_at > now() - interval '6 days'
    )
    returning 1
  )
  select count(*) into v_count from inserted;

  return jsonb_build_object(
    'success', true,
    'reminders', v_count,
    'run_date', current_date
  );
end;
$function$
;

-- 4. Vencimientos ----------------------------------------------------------
-- Borrar el pago de un vencimiento lo deja otra vez pendiente. Antes quedaba
-- "pagado" sin gasto y desaparecía de la lista.
create or replace function public.trg_on_expense_delete_cleanup()
returns trigger
language plpgsql
security definer
set search_path to 'public'
as $function$
begin
  delete from public.household_activities
  where metadata->>'expense_id' = old.id::text;

  if old.planned_expense_id is not null then
    update public.planned_expenses pe
    set status = 'pending',
        expense_id = null
    where pe.id = old.planned_expense_id
      and pe.status = 'paid'
      and (
        pe.template_id is null
        or exists (
          select 1 from public.expense_templates et
          where et.id = pe.template_id and et.is_active
        )
      );
  end if;

  return old;
end;
$function$;

-- Editar un recurrente rehace lo que viene; lo vencido sin pagar se conserva.
create or replace function public.handle_template_update_sync()
returns trigger
language plpgsql
security definer
set search_path to 'public'
as $function$
begin
  if tg_op <> 'UPDATE' then
    return new;
  end if;

  if old.is_active and not new.is_active then
    delete from public.planned_expenses
    where template_id = new.id and status = 'pending';
  elsif (old.day_of_month, old.default_amount, old.title, old.category,
         old.split_type, old.payer_default, old.type, old.is_active)
    is distinct from
        (new.day_of_month, new.default_amount, new.title, new.category,
         new.split_type, new.payer_default, new.type, new.is_active) then
    delete from public.planned_expenses
    where template_id = new.id
      and status = 'pending'
      and due_date >= current_date;
  end if;

  return new;
end;
$function$;

CREATE OR REPLACE FUNCTION public.finance_process_recurring_expenses_internal(p_household_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
declare
  v_horizon date := (
    date_trunc('month', current_date)::date + interval '2 month - 1 day'
  )::date;
  template_row record;
  v_next_due date;
begin
  for template_row in
    select *
    from public.expense_templates
    where household_id = p_household_id
      and is_active = true
      and coalesce(frequency, 'monthly') = 'monthly'
    order by created_at asc
  loop
    v_next_due := coalesce(
      template_row.next_execution_date::date,
      public.finance_first_valid_monthly_due_date(current_date, template_row.day_of_month)
    );

    while v_next_due <= v_horizon loop
      insert into public.planned_expenses (
        household_id,
        template_id,
        title,
        title_key,
        amount,
        category,
        split_type,
        payer_default,
        due_date,
        status,
        type
      )
      select
        template_row.household_id,
        template_row.id,
        template_row.title,
        template_row.title_key,
        template_row.default_amount,
        template_row.category,
        template_row.split_type,
        template_row.payer_default,
        v_next_due,
        'pending',
        coalesce(template_row.type, 'expense')
      -- Un vencimiento por mes: cambiar el día no vuelve a cobrar un mes que
      -- ya se pagó, se salteó o sigue vencido.
      where not exists (
        select 1
        from public.planned_expenses pe
        where pe.template_id = template_row.id
          and date_trunc('month', pe.due_date) = date_trunc('month', v_next_due)
      )
      on conflict (template_id, due_date) do nothing;

      v_next_due := public.finance_next_monthly_due_date(
        v_next_due,
        template_row.day_of_month
      );
    end loop;

    update public.expense_templates
    set
      next_execution_date = v_next_due::timestamptz,
      updated_at = timezone('utc'::text, now())
    where id = template_row.id
      and next_execution_date is distinct from v_next_due::timestamptz;
  end loop;
end;
$function$;

-- 5. Resúmenes --------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.get_pool_summary_v1(p_pool_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_uid uuid := public.current_app_user_id();
  v_household_id uuid;
  v_pool jsonb;
  v_total numeric := 0;
  v_members jsonb;
  v_balances jsonb;
  v_expenses jsonb;
BEGIN
  SELECT ep.household_id,
         jsonb_build_object(
           'id', ep.id,
           'name', ep.name,
           'emoji', ep.emoji,
           'status', ep.status,
           'created_at', ep.created_at,
           'closed_at', ep.closed_at
         )
  INTO v_household_id, v_pool
  FROM public.expense_pools ep
  WHERE ep.id = p_pool_id;

  IF v_household_id IS NULL OR v_uid IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.household_members hm
    WHERE hm.household_id = v_household_id AND hm.user_id = v_uid
  ) THEN
    RETURN jsonb_build_object('found', false);
  END IF;

  SELECT COALESCE(SUM(e.amount), 0) INTO v_total
  FROM public.expenses e
  WHERE e.pool_id = p_pool_id
    AND e.type = 'expense';

  SELECT COALESCE(
    jsonb_agg(
      jsonb_build_object(
        'user_id', u.id,
        'name', u.full_name,
        'avatar_url', u.avatar_url,
        'paid', round(p.paid, 2)
      )
      ORDER BY p.paid DESC
    ),
    '[]'::jsonb
  ) INTO v_members
  FROM (
    SELECT e.paid_by, SUM(e.amount) AS paid
    FROM public.expenses e
    WHERE e.pool_id = p_pool_id
      AND e.type = 'expense'
    GROUP BY e.paid_by
  ) p
  JOIN public.users u ON u.id = p.paid_by;

  SELECT COALESCE(
    jsonb_agg(
      jsonb_build_object(
        'user_id', b.user_id,
        'name', u.full_name,
        'avatar_url', u.avatar_url,
        'balance', round(b.balance, 2)
      )
      ORDER BY b.balance DESC
    ),
    '[]'::jsonb
  ) INTO v_balances
  FROM (
    SELECT
      COALESCE(paid.user_id, owed.user_id) AS user_id,
      COALESCE(paid.amt, 0) - COALESCE(owed.amt, 0) AS balance
    FROM (
      SELECT e.paid_by AS user_id, SUM(e.amount) AS amt
      FROM public.expenses e
      WHERE e.pool_id = p_pool_id
        AND e.type::text IN ('expense', 'settlement')
      GROUP BY 1
    ) paid
    FULL JOIN (
      SELECT es.user_id, SUM(es.amount) AS amt
      FROM public.expense_splits es
      JOIN public.expenses e ON e.id = es.expense_id
      WHERE e.pool_id = p_pool_id
        AND e.type::text IN ('expense', 'settlement')
      GROUP BY 1
    ) owed ON owed.user_id = paid.user_id
  ) b
  JOIN public.users u ON u.id = b.user_id
  WHERE abs(b.balance) > 0.01;

  SELECT COALESCE(
    jsonb_agg(x ORDER BY x->>'paid_at' DESC),
    '[]'::jsonb
  ) INTO v_expenses
  FROM (
    SELECT jsonb_build_object(
      'id', e.id,
      'title', e.title,
      'title_key', e.title_key,
      'amount', round(e.amount, 2),
      'category', e.category,
      'type', e.type::text,
      'paid_at', e.paid_at,
      'payer_name', u.full_name
    ) AS x
    FROM public.expenses e
    LEFT JOIN public.users u ON u.id = e.paid_by
    WHERE e.pool_id = p_pool_id
    ORDER BY e.paid_at DESC
    LIMIT 50
  ) items;

  RETURN jsonb_build_object(
    'found', true,
    'pool', v_pool,
    'total', round(v_total, 2),
    'members', v_members,
    'balances', v_balances,
    'expenses', v_expenses
  );
END;
$function$
;

CREATE OR REPLACE FUNCTION public.get_month_recap_v1(p_household_id uuid, p_month_start timestamp with time zone, p_month_end timestamp with time zone)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_user uuid := public.current_app_user_id();
  v_prev_start timestamptz := p_month_start - interval '1 month';
  v_summary jsonb;
  v_prev_summary jsonb;
  v_by_category jsonb;
  v_by_payer jsonb;
  v_savings numeric := 0;
  v_count integer := 0;
BEGIN
  IF v_user IS NULL OR NOT EXISTS (
    SELECT 1
    FROM public.household_members hm
    WHERE hm.household_id = p_household_id
      AND hm.user_id = v_user
  ) THEN
    RETURN jsonb_build_object('expense_count', 0);
  END IF;

  v_summary := public.get_personal_finance_summary(
    v_user, p_household_id, p_month_start, p_month_end
  );
  v_prev_summary := public.get_personal_finance_summary(
    v_user, p_household_id, v_prev_start, p_month_start
  );

  SELECT COALESCE(jsonb_agg(x), '[]'::jsonb) INTO v_by_category
  FROM (
    SELECT c.category, round(c.spent, 2) AS spent
    FROM public.get_category_spend_v1(
      p_household_id, p_month_start, p_month_end
    ) c
    WHERE c.spent > 0
    ORDER BY c.spent DESC
    LIMIT 5
  ) x;

  SELECT COALESCE(
    jsonb_agg(
      jsonb_build_object(
        'user_id', u.id,
        'name', u.full_name,
        'avatar_url', u.avatar_url,
        'paid', round(p.paid, 2)
      )
      ORDER BY p.paid DESC
    ),
    '[]'::jsonb
  ) INTO v_by_payer
  FROM (
    SELECT e.paid_by, SUM(e.amount) AS paid
    FROM public.expenses e
    WHERE e.household_id = p_household_id
      AND e.type = 'expense'
      AND e.paid_at >= p_month_start
      AND e.paid_at < p_month_end
      AND COALESCE(
        e.is_shared,
        CASE
          WHEN lower(coalesce(e.split_type, 'equal')) IN ('personal', 'gift')
            THEN false
          ELSE true
        END
      ) = true
    GROUP BY e.paid_by
  ) p
  JOIN public.users u ON u.id = p.paid_by;

  SELECT COALESCE(SUM(sc.amount), 0) INTO v_savings
  FROM public.savings_contributions sc
  JOIN public.savings_goals sg ON sg.id = sc.goal_id
  WHERE sg.household_id = p_household_id
    AND sc.created_at >= p_month_start
    AND sc.created_at < p_month_end;

  SELECT count(*) INTO v_count
  FROM public.expenses e
  WHERE e.household_id = p_household_id
    AND e.type = 'expense'
    AND e.paid_at >= p_month_start
    AND e.paid_at < p_month_end
    AND (
      COALESCE(
        e.is_shared,
        CASE
          WHEN lower(coalesce(e.split_type, 'equal')) IN ('personal', 'gift')
            THEN false
          ELSE true
        END
      ) = true
      OR e.paid_by = v_user
      OR e.created_by_id = v_user
    );

  RETURN jsonb_build_object(
    'total_spent', round(COALESCE((v_summary->>'expense')::numeric, 0), 2),
    'prev_spent', round(COALESCE((v_prev_summary->>'expense')::numeric, 0), 2),
    'income', round(COALESCE((v_summary->>'income')::numeric, 0), 2),
    'by_category', v_by_category,
    'by_payer', v_by_payer,
    'savings_added', round(v_savings, 2),
    'expense_count', v_count,
    'shared_economy', COALESCE((v_summary->>'shared_economy')::boolean, false)
  );
END;
$function$
;

CREATE OR REPLACE FUNCTION public.get_monthly_spend_trend_v1(p_household_id uuid, p_months integer DEFAULT 6)
 RETURNS TABLE(month_start date, spent numeric)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_user uuid := public.current_app_user_id();
  v_months integer := LEAST(GREATEST(COALESCE(p_months, 6), 1), 24);
  v_from timestamptz;
  v_shared_economy boolean := false;
  v_tz text;
BEGIN
  IF v_user IS NULL OR NOT EXISTS (
    SELECT 1
    FROM public.household_members hm
    WHERE hm.household_id = p_household_id
      AND hm.user_id = v_user
  ) THEN
    RETURN;
  END IF;

  SELECT h.finance_mode = 'shared',
         COALESCE(NULLIF(h.timezone, ''), 'America/Argentina/Buenos_Aires')
  INTO v_shared_economy, v_tz
  FROM public.households h
  WHERE h.id = p_household_id;
  v_shared_economy := COALESCE(v_shared_economy, false);
  -- Mes del calendario del hogar, el mismo corte que usa el resumen.
  v_from := (
    date_trunc('month', now() AT TIME ZONE v_tz)
    - make_interval(months => v_months - 1)
  ) AT TIME ZONE v_tz;
  -- Un adolescente o chico tiene su propia cuenta: nunca ve el pozo del hogar.
  IF public.is_finance_minor(p_household_id, v_user) THEN
    v_shared_economy := false;
  END IF;

  IF v_shared_economy THEN
    RETURN QUERY
    SELECT date_trunc('month', e.paid_at AT TIME ZONE v_tz)::date AS month_start,
           SUM(e.amount) AS spent
    FROM public.expenses e
    WHERE e.household_id = p_household_id
      AND NOT public.is_finance_minor(e.household_id, e.paid_by)
      AND e.type = 'expense'
      AND e.paid_at >= v_from
    GROUP BY 1
    ORDER BY 1;
    RETURN;
  END IF;

  RETURN QUERY
  WITH personal AS (
    SELECT date_trunc('month', e.paid_at AT TIME ZONE v_tz)::date AS m, SUM(e.amount) AS amt
    FROM public.expenses e
    WHERE e.household_id = p_household_id
      AND e.type = 'expense'
      AND e.paid_at >= v_from
      AND e.paid_by = v_user
      AND COALESCE(
        e.is_shared,
        CASE
          WHEN lower(coalesce(e.split_type, 'equal')) IN ('personal', 'gift')
            THEN false
          ELSE true
        END
      ) = false
    GROUP BY 1
  ),
  shared_share AS (
    SELECT date_trunc('month', e.paid_at AT TIME ZONE v_tz)::date AS m, SUM(es.amount) AS amt
    FROM public.expense_splits es
    JOIN public.expenses e ON e.id = es.expense_id
    WHERE e.household_id = p_household_id
      AND e.type = 'expense'
      AND es.user_id = v_user
      AND e.paid_at >= v_from
      AND COALESCE(
        e.is_shared,
        CASE
          WHEN lower(coalesce(e.split_type, 'equal')) IN ('personal', 'gift')
            THEN false
          ELSE true
        END
      ) = true
    GROUP BY 1
  ),
  legacy_fallback AS (
    SELECT date_trunc('month', e.paid_at AT TIME ZONE v_tz)::date AS m,
           SUM(e.amount / GREATEST(mc.cnt, 1)) AS amt
    FROM public.expenses e
    CROSS JOIN LATERAL (
      SELECT count(*) AS cnt
      FROM public.household_members hm
      WHERE hm.household_id = e.household_id
    ) mc
    WHERE e.household_id = p_household_id
      AND e.type = 'expense'
      AND e.paid_at >= v_from
      AND COALESCE(
        e.is_shared,
        CASE
          WHEN lower(coalesce(e.split_type, 'equal')) IN ('personal', 'gift')
            THEN false
          ELSE true
        END
      ) = true
      AND NOT EXISTS (
        SELECT 1 FROM public.expense_splits es WHERE es.expense_id = e.id
      )
    GROUP BY 1
  )
  SELECT u.m AS month_start, SUM(u.amt) AS spent
  FROM (
    SELECT * FROM personal
    UNION ALL
    SELECT * FROM shared_share
    UNION ALL
    SELECT * FROM legacy_fallback
  ) u
  GROUP BY u.m
  ORDER BY u.m;
END;
$function$
;
