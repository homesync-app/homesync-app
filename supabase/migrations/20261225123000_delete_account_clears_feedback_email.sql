-- Al eliminar la cuenta, los comentarios enviados desde la app seguían
-- guardando el correo de la persona. Es la función vigente en producción más
-- ese paso; los permisos no cambian (CREATE OR REPLACE los conserva).
CREATE OR REPLACE FUNCTION public.delete_account()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_user_id uuid;
  v_household_id uuid;
  v_member_count int;
BEGIN
  v_user_id := public.current_app_user_id();
  IF v_user_id IS NULL THEN
    RETURN jsonb_build_object('success', false, 'message', 'No autenticado');
  END IF;

  -- ── 1. Purge the user's own data (mirrors reset_user_account) ──────────────
  DELETE FROM public.tasks
  WHERE created_by_id = v_user_id
     OR assigned_to = v_user_id
     OR completed_by = v_user_id
     OR last_verified_by = v_user_id
     OR objected_by = v_user_id;

  DELETE FROM public.expense_splits WHERE user_id = v_user_id;
  DELETE FROM public.expenses
  WHERE created_by_id = v_user_id OR paid_by = v_user_id;

  DELETE FROM public.reward_redemptions
  WHERE user_id = v_user_id OR fulfilled_by = v_user_id;
  DELETE FROM public.rewards
  WHERE created_by = v_user_id OR suggested_to = v_user_id;

  DELETE FROM public.ledger_entries WHERE user_id = v_user_id;
  DELETE FROM public.savings_contributions WHERE user_id = v_user_id;
  DELETE FROM public.weekly_winners WHERE user_id = v_user_id;
  DELETE FROM public.weekly_duel_history
  WHERE winner_user_id = v_user_id OR loser_user_id = v_user_id;
  DELETE FROM public.notifications WHERE user_id = v_user_id;
  DELETE FROM public.household_activities WHERE user_id = v_user_id;

  DELETE FROM public.mercadopago_connections WHERE user_id = v_user_id;
  DELETE FROM public.user_fcm_tokens WHERE user_id = v_user_id;

  -- Los comentarios enviados guardan el correo. El texto se conserva sin nada
  -- que lo una a la persona. En user_feedback, user_id es text.
  UPDATE public.user_feedback_responses
  SET recipient_email = 'deleted@homesync.deleted'
  WHERE feedback_id IN (
    SELECT id FROM public.user_feedback WHERE user_id = v_user_id::text
  );
  UPDATE public.user_feedback
  SET email = NULL, user_id = NULL
  WHERE user_id = v_user_id::text;

  DELETE FROM public.household_invitations
  WHERE created_by = v_user_id OR used_by = v_user_id;

  -- ── 2. Household membership + orphan household cleanup ─────────────────────
  SELECT household_id INTO v_household_id
  FROM public.household_members
  WHERE user_id = v_user_id
  LIMIT 1;

  DELETE FROM public.household_members WHERE user_id = v_user_id;

  IF v_household_id IS NOT NULL THEN
    SELECT COUNT(*) INTO v_member_count
    FROM public.household_members
    WHERE household_id = v_household_id;

    IF v_member_count = 0 THEN
      DELETE FROM public.tasks WHERE household_id = v_household_id;
      DELETE FROM public.expenses WHERE household_id = v_household_id;
      DELETE FROM public.shopping_items WHERE household_id = v_household_id;
      DELETE FROM public.household_activities WHERE household_id = v_household_id;
      DELETE FROM public.household_invitations WHERE household_id = v_household_id;
      DELETE FROM public.households WHERE id = v_household_id;
    END IF;
  END IF;

  -- ── 3. Anonymize + tombstone the users row ─────────────────────────────────
  -- Clearing firebase_uid is critical: ensure_user_profile() looks up by it, so
  -- a future login with the same Firebase account creates a brand-new profile
  -- instead of resurrecting this deleted one.
  UPDATE public.users
  SET full_name = NULL,
      avatar_url = NULL,
      mercadopago_alias = NULL,
      email = 'deleted+' || v_user_id::text || '@homesync.deleted',
      firebase_uid = NULL,
      deleted_at = now()
  WHERE id = v_user_id;

  RETURN jsonb_build_object('success', true, 'message', 'Cuenta eliminada');
END;
$function$;
