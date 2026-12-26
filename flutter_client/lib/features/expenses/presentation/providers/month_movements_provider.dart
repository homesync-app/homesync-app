import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:homesync_client/core/providers/core_providers.dart';
import 'package:homesync_client/core/services/logger_service.dart';
import 'package:homesync_client/features/expenses/domain/models/expense_model.dart';
import 'package:homesync_client/features/expenses/presentation/providers/expense_provider.dart';

/// Todos los movimientos de un mes (la clave es el día 1), del más nuevo al más
/// viejo. A diferencia del feed, no tiene tope por cantidad ni mezcla
/// vencimientos.
final monthMovementsProvider = FutureProvider.autoDispose
    .family<List<ExpenseModel>, DateTime>((ref, month) async {
  final householdId = await ref.watch(householdIdProvider.future);
  if (householdId == null) return const <ExpenseModel>[];

  // Se refresca con el feed (guardar, borrar, liquidar), pero no depende de que
  // el feed cargue bien.
  try {
    await ref.watch(combinedFeedControllerProvider.future);
  } catch (error) {
    log.w('Month movements loading without feed', error: error);
  }

  final result = await ref
      .watch(expenseRepositoryProvider)
      .getExpensesForMonth(householdId, month);
  return result.fold((failure) => throw failure, (items) => items);
});
