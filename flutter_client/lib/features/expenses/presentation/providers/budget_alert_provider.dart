import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:homesync_client/core/providers/premium_provider.dart';
import 'package:homesync_client/features/expenses/domain/models/category_budget_model.dart';
import 'package:homesync_client/features/expenses/presentation/providers/budget_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _dismissedPrefsKey = 'homesync_budget_alerts_dismissed';

/// Presupuestos cerca del tope o pasados que la persona todavía no descartó,
/// del más urgente al menos.
final budgetAlertsProvider =
    FutureProvider.autoDispose<List<CategoryBudgetStatus>>((ref) async {
  final isPremium = await ref.watch(premiumProvider.future);
  if (!isPremium) return const [];

  final statuses = await ref.watch(categoryBudgetStatusesProvider.future);
  final prefs = await SharedPreferences.getInstance();
  final dismissed = prefs.getStringList(_dismissedPrefsKey) ?? const [];
  return [
    for (final status in statuses)
      if (status.needsAttention && !dismissed.contains(_alertKey(status)))
        status,
  ];
});

/// Descarta los avisos por este mes. Si un presupuesto pasa de "cerca" a
/// "pasado" se vuelve a avisar. El caller debe invalidar
/// [budgetAlertsProvider] después.
Future<void> dismissBudgetAlerts(List<CategoryBudgetStatus> alerts) async {
  final prefs = await SharedPreferences.getInstance();
  final month = _monthKey();
  await prefs.setStringList(_dismissedPrefsKey, [
    // Los de meses anteriores ya no sirven.
    ...(prefs.getStringList(_dismissedPrefsKey) ?? const <String>[])
        .where((key) => key.startsWith('$month|')),
    for (final alert in alerts) _alertKey(alert),
  ]);
}

String _monthKey() {
  final now = DateTime.now();
  return '${now.year}-${now.month}';
}

String _alertKey(CategoryBudgetStatus status) =>
    '${_monthKey()}|${status.budget.id}|${status.isOverLimit ? 'over' : 'near'}';
