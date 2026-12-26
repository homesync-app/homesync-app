import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:homesync_client/core/providers/currency_provider.dart';
import 'package:homesync_client/core/theme/app_colors.dart';
import 'package:homesync_client/core/theme/app_design_tokens.dart';
import 'package:homesync_client/core/theme/app_spacing.dart';
import 'package:homesync_client/core/theme/app_theme_extension.dart';
import 'package:homesync_client/features/expenses/presentation/providers/budget_alert_provider.dart';
import 'package:homesync_client/features/expenses/presentation/utils/budget_alert.dart';
import 'package:homesync_client/features/expenses/presentation/widgets/finance_insights_sheet.dart';
import 'package:homesync_client/l10n/generated/app_localizations.dart';
import 'package:homesync_client/shared/widgets/animated_press.dart';

/// Una sola línea bajo el resumen cuando un presupuesto está por agotarse o ya
/// se pasó. No ocupa lugar el resto del tiempo. Tocarla abre el análisis.
class BudgetAlertLine extends ConsumerWidget {
  const BudgetAlertLine({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final alerts = ref.watch(budgetAlertsProvider).value ?? const [];
    if (alerts.isEmpty) return const SizedBox.shrink();

    final t = AppLocalizations.of(context);
    final theme = context.theme;
    final first = budgetAlertMessage(
      t,
      ref.watch(currencyProvider),
      alerts.first,
    );
    final message = alerts.length == 1
        ? first
        : t.budgetAlertMore(first, alerts.length - 1);

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppInsets.screenHorizontal,
        AppSpacing.xs,
        AppSpacing.xs,
        0,
      ),
      child: Row(
        children: [
          Expanded(
            child: AnimatedPress(
              onTap: () => FinanceInsightsSheet.show(context),
              scale: 0.98,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Row(
                  children: [
                    Icon(
                      Icons.pie_chart_rounded,
                      size: 16,
                      color: alerts.first.isOverLimit
                          ? AppColors.error
                          : AppColors.warning,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        message,
                        style: AppTypography.caption.copyWith(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: theme.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          IconButton(
            onPressed: () async {
              await dismissBudgetAlerts(alerts);
              ref.invalidate(budgetAlertsProvider);
            },
            tooltip: t.commonClose,
            icon: Icon(Icons.close_rounded, size: 16, color: theme.textMuted),
          ),
        ],
      ),
    );
  }
}
