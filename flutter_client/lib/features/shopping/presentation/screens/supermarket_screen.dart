import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:homesync_client/core/theme/app_design_tokens.dart';
import 'package:homesync_client/core/theme/app_spacing.dart';
import 'package:homesync_client/core/theme/app_theme_extension.dart';
import 'package:homesync_client/core/utils/display_text.dart';
import 'package:homesync_client/l10n/generated/app_localizations.dart';
import 'package:homesync_client/shared/widgets/app_state_views.dart';

import '../../domain/models/shopping_model.dart';
import '../../utils/shopping_localization.dart';
import '../providers/shopping_provider.dart';

class SupermarketScreen extends ConsumerWidget {
  const SupermarketScreen({
    super.key,
    required this.onToggle,
    required this.startedAt,
  });

  final Future<bool> Function(ShoppingItemModel) onToggle;
  final DateTime startedAt;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = AppLocalizations.of(context);
    final theme = context.theme;
    final shopping = ref.watch(shoppingItemsProvider);

    return Scaffold(
      backgroundColor: theme.scaffoldBackground,
      appBar: AppBar(
        backgroundColor: theme.scaffoldBackground,
        title:
            Text(t.shoppingSupermarketMode, style: AppTypography.sectionTitle),
      ),
      body: SafeArea(
        top: false,
        child: shopping.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (_, __) => AppErrorState(
            message: t.commonError,
            onRetry: () => ref.invalidate(shoppingItemsProvider),
          ),
          data: (items) {
            final pending = items.where((item) => !item.completed).toList();
            final bought = items.where((item) {
              final completedAt = item.completedAt;
              return item.completed &&
                  completedAt != null &&
                  !completedAt.isBefore(startedAt);
            }).toList();

            return RefreshIndicator(
              onRefresh: () async {
                await ref.refresh(shoppingItemsProvider.future).then<void>(
                      (_) {},
                      onError: (Object _) {},
                    );
              },
              child: CustomScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [
                  if (pending.isEmpty)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.all(AppSpacing.lg),
                        child: Text(
                          t.shoppingSupermarketEmpty,
                          style: AppTypography.cardTitle.copyWith(
                            color: theme.textPrimary,
                          ),
                        ),
                      ),
                    )
                  else
                    _ChecklistSection(items: pending, onToggle: onToggle),
                  if (bought.isNotEmpty) ...[
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(
                          AppSpacing.lg,
                          AppSpacing.lg,
                          AppSpacing.lg,
                          AppSpacing.sm,
                        ),
                        child: Text(
                          t.shoppingSupermarketBought,
                          style: AppTypography.cardTitle.copyWith(
                            color: theme.textSecondary,
                          ),
                        ),
                      ),
                    ),
                    _ChecklistSection(items: bought, onToggle: onToggle),
                  ],
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class _ChecklistSection extends StatelessWidget {
  const _ChecklistSection({required this.items, required this.onToggle});

  final List<ShoppingItemModel> items;
  final Future<bool> Function(ShoppingItemModel) onToggle;

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    return SliverList.separated(
      itemCount: items.length,
      separatorBuilder: (_, __) => Divider(
        height: 1,
        indent: AppSpacing.lg,
        endIndent: AppSpacing.lg,
        color: theme.border,
      ),
      itemBuilder: (context, index) {
        final item = items[index];
        final detail = [
          item.displayQuantity,
          item.note.toDisplayTextOrNull() ?? '',
        ].where((value) => value.isNotEmpty).join(' · ');
        return CheckboxListTile(
          key: ValueKey(item.id),
          contentPadding: const EdgeInsetsDirectional.fromSTEB(
            AppSpacing.lg,
            AppSpacing.xxs,
            AppSpacing.sm,
            AppSpacing.xxs,
          ),
          visualDensity: VisualDensity.standard,
          value: item.completed,
          onChanged: (_) => onToggle(item),
          title: Text(
            localizedShoppingItemName(context, item),
            style: AppTypography.cardTitle.copyWith(
              color: item.completed ? theme.textSecondary : theme.textPrimary,
              decoration: item.completed ? TextDecoration.lineThrough : null,
            ),
          ),
          subtitle: detail.isEmpty
              ? null
              : Text(
                  detail,
                  style: AppTypography.bodyStrong.copyWith(
                    color: theme.textSecondary,
                  ),
                ),
        );
      },
    );
  }
}
