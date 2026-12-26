import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:homesync_client/features/expenses/domain/utils/month_pace.dart';
import 'package:homesync_client/features/expenses/presentation/providers/budget_provider.dart';
import 'package:homesync_client/features/expenses/presentation/providers/trend_provider.dart';

/// Reloj del ritmo del mes; se reemplaza en las pruebas.
final monthPaceClockProvider = Provider<DateTime Function()>(
  (ref) => DateTime.now,
);

/// Ritmo del mes en curso. Null los primeros días y mientras no haya un mes
/// anterior con gastos.
final monthPaceProvider = FutureProvider.autoDispose<MonthPace?>((ref) async {
  final now = ref.watch(monthPaceClockProvider)();
  if (now.day < monthPaceFirstDay) return null;

  final points = await ref.watch(monthlySpendTrendProvider.future);
  final spendBetween = ref.watch(categorySpendReaderProvider);

  Future<double> total(DateTime start, DateTime end) async =>
      start.isBefore(end)
          ? (await spendBetween(start, end))
              .values
              .fold<double>(0, (sum, v) => sum + v)
          : 0;

  final monthStart = DateTime(now.year, now.month);
  final previousMonth = DateTime(now.year, now.month - 1);
  // Solo meses con gastos: uno sin usar la app bajaría el promedio.
  final history = points
      .map((p) => p.month)
      .where((m) => m.isBefore(monthStart))
      .toList()
      .reversed
      .take(monthPaceHistory)
      .where((m) => points.any((p) => p.month == m && p.spent > 0))
      .toList();
  if (history.isEmpty) return null;

  final [spent, previousSpent, ...laterSpent] = await Future.wait([
    total(monthStart, DateTime(now.year, now.month + 1)),
    total(previousMonth, samePointInMonth(previousMonth, now)),
    for (final month in history)
      total(
        samePointInMonth(month, now),
        DateTime(month.year, month.month + 1),
      ),
  ]);

  return MonthPace(
    spent: spent,
    previousSpent: previousSpent,
    previousMonth: previousMonth,
    laterSpent: laterSpent,
  );
});
