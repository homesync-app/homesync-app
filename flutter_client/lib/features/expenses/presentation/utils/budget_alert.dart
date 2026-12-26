import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:homesync_client/core/providers/currency_provider.dart';
import 'package:homesync_client/core/providers/premium_provider.dart';
import 'package:homesync_client/core/services/logger_service.dart';
import 'package:homesync_client/features/expenses/domain/models/category_budget_model.dart';
import 'package:homesync_client/features/expenses/presentation/providers/budget_provider.dart';
import 'package:homesync_client/features/expenses/presentation/widgets/expense_form_data.dart';
import 'package:homesync_client/l10n/generated/app_localizations.dart';
import 'package:homesync_client/shared/widgets/app_snack_bar.dart';

/// Cómo está un presupuesto cerca del tope o pasado, en una línea.
String budgetAlertMessage(
  AppLocalizations t,
  AppCurrency currency,
  CategoryBudgetStatus status,
) {
  final category = localizedExpenseCategoryName(t, status.budget.category);
  final amount = currency.format(status.remaining.abs().round());
  if (status.remaining.abs() < 1) return t.budgetAlertReached(category);
  return status.isOverLimit
      ? t.budgetAlertOver(category, amount)
      : t.budgetAlertNear(category, amount);
}

/// Después de guardar un gasto, avisa si su categoría quedó cerca del tope o
/// lo pasó. Espera a que se lea la confirmación, porque un aviso tapa al otro.
///
/// [context] tiene que sobrevivir al formulario (el del navegador raíz).
Future<void> warnIfBudgetIsTight(
  BuildContext context, {
  required String category,
  required DateTime paidAt,
}) async {
  final now = DateTime.now();
  if (paidAt.year != now.year || paidAt.month != now.month) return;

  final container = ProviderScope.containerOf(context, listen: false);
  if (!(container.read(premiumProvider).value ?? false)) return;

  // Sin quien lo mire, el provider se descarta antes de terminar de cargar.
  final keepAlive =
      container.listen(categoryBudgetStatusesProvider, (_, __) {});
  try {
    final (statuses, _) = await (
      container.read(categoryBudgetStatusesProvider.future),
      Future<void>.delayed(const Duration(milliseconds: 1900)),
    ).wait;
    final status =
        statuses.where((s) => s.budget.category == category).firstOrNull;
    if (status == null || !status.needsAttention || !context.mounted) return;
    AppSnackBar.show(
      context,
      message: budgetAlertMessage(
        AppLocalizations.of(context),
        container.read(currencyProvider),
        status,
      ),
      type: AppSnackBarType.warning,
      duration: const Duration(milliseconds: 3200),
    );
  } catch (error, stackTrace) {
    // El gasto ya se guardó: sin el aviso no se pierde nada.
    log.w('Budget warning skipped', error: error, stackTrace: stackTrace);
  } finally {
    keepAlive.close();
  }
}
