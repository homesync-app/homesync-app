import 'package:flutter_riverpod/misc.dart';
import 'package:homesync_client/core/providers/core_providers.dart';
import 'package:homesync_client/features/dashboard/presentation/providers/dashboard_provider.dart';
import 'package:homesync_client/features/expenses/presentation/providers/expense_provider.dart';

/// Refresca todo lo que cambia cuando se guarda, paga o borra un movimiento.
///
/// Presupuestos, tendencia, fondos e historial dependen del feed, así que se
/// actualizan con él. Recibe `ref.invalidate` (o el de un
/// `ProviderContainer`) para servir igual desde un widget y desde un notifier.
void refreshFinance(void Function(ProviderOrFamily provider) invalidate) {
  invalidate(expenseBalancesProvider);
  invalidate(userBalanceProvider);
  invalidate(personalFinanceSummaryProvider);
  invalidate(monthlyPendingPlannedExpensesProvider);
  invalidate(combinedFeedControllerProvider);
  invalidate(recentActivityRemoteProvider);
}
