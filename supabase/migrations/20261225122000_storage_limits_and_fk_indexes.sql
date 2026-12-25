-- El bucket público `avatars` era el único sin límite de tamaño ni de tipo. Lo
-- más pesado que guarda hoy es un WebP animado de 1,7 MB.
update storage.buckets
set file_size_limit = 5242880,
    allowed_mime_types = array['image/png', 'image/jpeg', 'image/webp']
where id = 'avatars';

-- Claves foráneas sin índice: borrar una cuenta o una meta recorría la tabla
-- entera.
create index if not exists idx_couple_proposals_created_by
  on public.couple_proposals (created_by);
create index if not exists idx_couple_proposals_responded_by
  on public.couple_proposals (responded_by);
create index if not exists idx_couple_proposals_origin_goal_id
  on public.couple_proposals (origin_goal_id);
create index if not exists idx_household_fund_goals_created_by
  on public.household_fund_goals (created_by);
create index if not exists idx_household_fund_goal_confirmations_user_id
  on public.household_fund_goal_confirmations (user_id);
create index if not exists idx_merchant_preferences_updated_by
  on public.merchant_preferences (updated_by);
