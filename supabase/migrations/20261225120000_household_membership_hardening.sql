-- Membresía del hogar: dueño, invitaciones, altas y bajas.
--
-- 1. Un hogar con gente siempre tiene dueño. Si el dueño se iba (a otro hogar o
--    borrando la cuenta), quien quedaba no podía generar códigos de invitación.
-- 2. Quitar a un miembro funciona: la policy de DELETE solo deja borrar la
--    membresía propia, así que el borrado directo de la app no hacía nada.
-- 3. A un hogar se entra solo con un código (o creándolo). La policy de INSERT
--    dejaba sumarse a cualquier hogar a quien conociera su id, por ejemplo una
--    persona que ya había sido quitada.
-- 4. El código de pareja dura 30 días y se renueva en vez de reemplazarse: el
--    mensaje de WhatsApp ya enviado vuelve a servir.
-- 5. Un único recordatorio a quien lleva dos días sin sumar a su pareja.
-- 6. Un hogar vacío siempre se puede borrar. Dos tablas lo bloqueaban si alguien
--    que ya se fue tenía premios o semanas ganadas: la última persona no podía
--    eliminar su cuenta y, al unirse a otro hogar, el viejo quedaba con datos.

-- ── 6. Borrado del hogar ────────────────────────────────────────────────────

alter table public.weekly_winners
  drop constraint if exists weekly_winners_household_id_fkey,
  add constraint weekly_winners_household_id_fkey
    foreign key (household_id) references public.households(id)
    on delete cascade;

alter table public.reward_redemptions
  drop constraint if exists reward_redemptions_household_id_fkey,
  add constraint reward_redemptions_household_id_fkey
    foreign key (household_id) references public.households(id)
    on delete cascade;

-- ── 1. Dueño ────────────────────────────────────────────────────────────────

create or replace function public.ensure_household_has_owner()
returns trigger
language plpgsql
security definer
set search_path to 'public'
as $function$
begin
  if exists (
    select 1
    from public.household_members
    where household_id = old.household_id
      and role = 'owner'
  ) then
    return null;
  end if;

  -- Nunca un menor. Si el hogar se está borrando ya no queda nadie y esto no
  -- toca ninguna fila.
  update public.household_members
  set role = 'owner'
  where id = (
    select id
    from public.household_members
    where household_id = old.household_id
      and coalesce(member_type, 'parent') in ('parent', 'guardian')
    order by (role = 'admin') desc, joined_at, id
    limit 1
  );

  return null;
end;
$function$;

revoke all on function public.ensure_household_has_owner()
  from public, anon, authenticated;

drop trigger if exists trg_ensure_household_has_owner
  on public.household_members;
create trigger trg_ensure_household_has_owner
  after delete on public.household_members
  for each row
  when (old.role = 'owner')
  execute function public.ensure_household_has_owner();

-- Hogares que ya quedaron sin dueño (3 parejas al 2026-12-25).
update public.household_members
set role = 'owner'
where id in (
  select distinct on (m.household_id) m.id
  from public.household_members m
  where coalesce(m.member_type, 'parent') in ('parent', 'guardian')
    and not exists (
      select 1
      from public.household_members o
      where o.household_id = m.household_id
        and o.role = 'owner'
    )
  order by m.household_id, (m.role = 'admin') desc, m.joined_at, m.id
);

-- ── 2. Quitar a un miembro ──────────────────────────────────────────────────

create or replace function public.remove_household_member_v1(
  p_household_id uuid,
  p_user_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  v_target_role text;
begin
  -- Exige sesión, rol owner/admin adulto en ese hogar y que no sea uno mismo.
  if not private.is_adult_household_admin(p_household_id, p_user_id) then
    return jsonb_build_object('success', false, 'error', 'not_allowed');
  end if;

  select role
    into v_target_role
  from public.household_members
  where household_id = p_household_id
    and user_id = p_user_id;

  if v_target_role is null then
    return jsonb_build_object('success', false, 'error', 'not_member');
  end if;

  if v_target_role = 'owner' then
    return jsonb_build_object('success', false, 'error', 'cannot_remove_owner');
  end if;

  delete from public.household_members
  where household_id = p_household_id
    and user_id = p_user_id;

  -- Los códigos de familia y convivencia no vencen: sin esto, quien fue
  -- quitado volvería a entrar con el mismo.
  update public.household_invitations
  set used_at = now()
  where household_id = p_household_id
    and used_at is null;

  return jsonb_build_object('success', true);
end;
$function$;

revoke all on function public.remove_household_member_v1(uuid, uuid)
  from public, anon;
grant execute on function public.remove_household_member_v1(uuid, uuid)
  to authenticated, service_role;

-- ── 3. Altas solo por código ────────────────────────────────────────────────

-- Las altas legítimas pasan por join_household_by_code, ensure_user_household y
-- ensure_household_for_user, que son security definer y no usan esta policy.
drop policy if exists "Users can insert own membership"
  on public.household_members;

-- ── 4. Unirse e invitar ─────────────────────────────────────────────────────

create or replace function public.join_household_by_code(p_code text)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  v_invitation        household_invitations%rowtype;
  v_old_household_id  uuid;
  v_member_count      int;
  v_household_type    text;
  v_uid               uuid := public.current_app_user_id();
begin
  if v_uid is null then
    return jsonb_build_object(
      'success', false,
      'error', 'not_authenticated',
      'message', 'Iniciá sesión para unirte a un hogar'
    );
  end if;

  select hi.*
    into v_invitation
  from household_invitations hi
  join households h on h.id = hi.household_id
  where upper(hi.code) = upper(p_code)
    and hi.used_at is null
    and (
      h.household_type in ('family', 'friends')
      or hi.expires_at > now()
    )
  limit 1;

  if v_invitation.id is null then
    return jsonb_build_object(
      'success', false,
      'error', 'invalid_code',
      'message', 'El código no es válido o ya se usó'
    );
  end if;

  -- Dos personas con el mismo código al mismo tiempo: la segunda espera acá y
  -- después encuentra la pareja completa.
  select h.household_type into v_household_type
  from households h
  where h.id = v_invitation.household_id
  for update;

  if exists (
    select 1
    from household_members
    where household_id = v_invitation.household_id
      and user_id = v_uid
  ) then
    return jsonb_build_object(
      'success', false,
      'error', 'already_member',
      'message', 'Ya formás parte de ese hogar'
    );
  end if;

  if v_household_type = 'couple' then
    select count(*) into v_member_count
    from household_members
    where household_id = v_invitation.household_id;

    if v_member_count >= 2 then
      return jsonb_build_object(
        'success', false,
        'error', 'household_full',
        'message', 'Ese hogar de pareja ya tiene a sus dos personas'
      );
    end if;
  end if;

  select household_id into v_old_household_id
  from household_members
  where user_id = v_uid
  order by joined_at desc
  limit 1;

  if v_old_household_id is not null then
    delete from household_members
    where household_id = v_old_household_id
      and user_id = v_uid;

    select count(*) into v_member_count
    from household_members
    where household_id = v_old_household_id;

    if v_member_count = 0 then
      begin
        delete from tasks where household_id = v_old_household_id;
        delete from expenses where household_id = v_old_household_id;
        delete from shopping_items where household_id = v_old_household_id;
        delete from household_activities where household_id = v_old_household_id;
        delete from households where id = v_old_household_id;
      exception when others then
        -- No impide unirse, pero queda en el log de Postgres.
        raise warning 'join_household_by_code: could not delete household %: %',
          v_old_household_id, sqlerrm;
      end;
    end if;
  end if;

  insert into household_members (household_id, user_id, role, onboarding_completed)
  values (v_invitation.household_id, v_uid, 'member', false);

  if v_household_type = 'couple' then
    update household_invitations
    set used_at = now(), used_by = v_uid
    where id = v_invitation.id;
  end if;

  return jsonb_build_object(
    'success', true,
    'household_id', v_invitation.household_id,
    'message', 'Te uniste al hogar'
  );
end;
$function$;

create or replace function public.generate_household_invitation(p_household_id uuid)
returns text
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  v_invitation_id uuid;
  v_code text;
  v_expires_at timestamptz;
  v_household_type text;
  v_uid uuid := public.current_app_user_id();
begin
  if not exists (
    select 1
    from household_members
    where household_id = p_household_id
      and user_id = v_uid
      and role = 'owner'
  ) then
    raise exception 'Only household owners can generate invitation codes';
  end if;

  select h.household_type into v_household_type
  from households h
  where h.id = p_household_id;

  if v_household_type = 'couple' and (
    select count(*) from household_members where household_id = p_household_id
  ) >= 2 then
    raise exception 'Couple households are limited to 2 members';
  end if;

  v_expires_at := case
    when v_household_type in ('family', 'friends') then null
    else now() + interval '30 days'
  end;

  select id, code
    into v_invitation_id, v_code
  from household_invitations
  where household_id = p_household_id
    and used_at is null
  order by created_at desc
  limit 1;

  if v_code is null then
    insert into household_invitations (household_id, created_by, expires_at)
    values (p_household_id, v_uid, v_expires_at)
    returning code into v_code;
  else
    update household_invitations
    set expires_at = v_expires_at
    where id = v_invitation_id;
  end if;

  return v_code;
end;
$function$;

-- ── 5. Recordatorio de invitación ───────────────────────────────────────────

create or replace function public.generate_partner_invite_reminders_v1()
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  v_count integer := 0;
begin
  -- La ventana de una semana evita avisarle de golpe a quien creó el hogar
  -- hace meses. Un solo recordatorio por hogar.
  insert into public.notifications (
    household_id, user_id, title, body, type,
    related_entity_type, related_entity_id, params
  )
  select
    h.id,
    hm.user_id,
    'Falta sumar a tu hogar',
    'Compartí el código desde Inicio para empezar a repartir tareas y gastos.',
    'partner_invite_reminder',
    'household',
    h.id,
    jsonb_build_object('mode', h.household_type)
  from public.households h
  join public.household_members hm on hm.household_id = h.id
  where h.household_type = 'couple'
    and h.created_at <= now() - interval '2 days'
    and h.created_at > now() - interval '9 days'
    and (
      select count(*)
      from public.household_members x
      where x.household_id = h.id
    ) = 1
    and not exists (
      select 1
      from public.notifications n
      where n.household_id = h.id
        and n.type = 'partner_invite_reminder'
    );

  get diagnostics v_count = row_count;
  return jsonb_build_object('success', true, 'reminders', v_count);
end;
$function$;

revoke all on function public.generate_partner_invite_reminders_v1()
  from public, anon, authenticated;
grant execute on function public.generate_partner_invite_reminders_v1()
  to service_role;

-- 22:00 UTC (19:00 AR): a esa hora es más probable que estén juntos.
select cron.schedule(
  'partner-invite-reminders-daily',
  '0 22 * * *',
  'select public.generate_partner_invite_reminders_v1();'
);
