import 'package:fpdart/fpdart.dart';
import 'package:homesync_client/core/errors/failures.dart';

import '../models/expense_model.dart';
import '../models/expense_template_model.dart';
import '../models/feed_item_model.dart';

enum SplitType { equal, fixed, gift, personal }

abstract class ExpenseRepository {
  Future<Either<Failure, String>> getHouseholdId(String userId);

  Future<Either<Failure, List<ExpenseModel>>> getRecentExpenses(
    String householdId,
  );

  Future<Either<Failure, List<FeedItemModel>>> getCombinedFeed(
    String householdId,
  );

  /// Todos los movimientos de un mes calendario (hora local), con pagador y
  /// división, del más nuevo al más viejo.
  Future<Either<Failure, List<ExpenseModel>>> getExpensesForMonth(
    String householdId,
    DateTime month,
  );

  Future<Either<Failure, Map<String, dynamic>>> getExpenseWithSplits(
    String expenseId,
  );

  /// Varias filas completas (pagador + splits) en una sola query. Precarga
  /// del detalle de los gastos del feed para abrir el sheet sin mini-carga.
  Future<Either<Failure, List<Map<String, dynamic>>>>
      getExpensesWithSplitsByIds(
    List<String> expenseIds,
  );

  Future<Either<Failure, List<HouseholdBalanceModel>>> getHouseholdBalances(
    String householdId,
  );

  Future<Either<Failure, void>> saveExpense({
    String? id,
    required String householdId,
    required String title,
    required double amount,
    required String category,
    required String paidBy,
    required DateTime paidAt,
    String? description,
    required SplitType splitType,
    String type = 'expense',
    List<Map<String, dynamic>>? splits,
    String? receiptPath,
    String? poolId,

    /// Clave estable por intento de carga: reintentar con la misma clave cae
    /// sobre el mismo gasto en vez de duplicarlo.
    String? requestId,
  });

  Future<Either<Failure, void>> deleteExpense(String id);

  Future<Either<Failure, void>> settleDebt({
    required String householdId,
    required String fromUserId,
    required String toUserId,
    required double amount,
    required String requestId,
    String? poolId,
  });

  Future<Map<String, dynamic>> getPersonalFinanceSummary(
    String userId,
    String householdId,
  );

  // Template Management
  Future<Either<Failure, List<ExpenseTemplateModel>>> getTemplates(
    String householdId,
  );
  Future<Either<Failure, Unit>> saveTemplate(ExpenseTemplateModel template);
  Future<Either<Failure, Unit>> toggleTemplateActivity(String id, bool active);

  Future<Either<Failure, Map<String, dynamic>>> payPlannedExpense({
    required String plannedId,
    required double amount,
    required DateTime paidAt,
    required String paidBy,
  });

  Future<Either<Failure, Unit>> processRecurringExpenses(String householdId);
  Future<Either<Failure, List<FeedItemModel>>> getMonthlyPendingPlannedExpenses(
    String householdId, {
    required DateTime month,
  });
  Future<Either<Failure, Unit>> deletePlannedExpense(String id);

  /// Deshace [deletePlannedExpense]: el vencimiento vuelve a pendiente.
  Future<Either<Failure, Unit>> restorePlannedExpense(String id);
}
