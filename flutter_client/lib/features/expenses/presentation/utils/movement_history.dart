import 'package:homesync_client/core/providers/currency_provider.dart';
import 'package:homesync_client/features/expenses/domain/models/expense_model.dart';
import 'package:homesync_client/features/expenses/presentation/utils/finance_localization.dart';
import 'package:homesync_client/l10n/generated/app_localizations.dart';

enum MovementFilter { all, expenses, incomes, shared, personal }

/// Título de un movimiento como se muestra en pantalla.
String movementTitle(AppLocalizations t, ExpenseModel expense) =>
    localizedFinanceTitle(
      t,
      title: expense.title,
      titleKey: expense.titleKey,
      category: expense.category,
      transactionType: expense.type,
    );

/// Categoría de un movimiento como se muestra en pantalla.
String movementCategory(AppLocalizations t, ExpenseModel expense) =>
    localizedFinanceCategoryName(
      t,
      expense.category,
      isIncome: expense.isIncome,
    );

/// Filtra por tipo y por texto. La búsqueda ignora mayúsculas y tildes, y mira
/// el título, la categoría, la nota y quién pagó.
List<ExpenseModel> filterMovements(
  List<ExpenseModel> movements, {
  required AppLocalizations t,
  MovementFilter filter = MovementFilter.all,
  String query = '',
}) {
  final needle = normalizeFinanceToken(query);
  return movements.where((expense) {
    // Un regalo lo cubre entero quien paga: no se reparte.
    final isPersonal = const {'personal', 'gift'}.contains(expense.splitType);
    final matchesFilter = switch (filter) {
      MovementFilter.all => true,
      MovementFilter.expenses => _isExpense(expense),
      MovementFilter.incomes => expense.isIncome,
      MovementFilter.shared => !expense.isSettlement && !isPersonal,
      MovementFilter.personal => !expense.isSettlement && isPersonal,
    };
    if (!matchesFilter) return false;
    if (needle.isEmpty) return true;
    return [
      movementTitle(t, expense),
      movementCategory(t, expense),
      expense.description,
      expense.payerFullName ?? expense.payerName,
    ].any((text) => normalizeFinanceToken(text).contains(needle));
  }).toList();
}

/// Totales de una lista. Una liquidación no es gasto: salda uno ya contado.
({double spent, double income}) movementTotals(List<ExpenseModel> movements) {
  var spent = 0.0;
  var income = 0.0;
  for (final expense in movements) {
    if (expense.isIncome) {
      income += expense.amount;
    } else if (_isExpense(expense)) {
      spent += expense.amount;
    }
  }
  return (spent: spent, income: income);
}

/// Resumen en texto para mandar por chat: totales, en qué se fue la plata y
/// quién pagó. Cuenta solo [movements], o sea lo que se está viendo.
String buildMovementSummary({
  required List<ExpenseModel> movements,
  required String monthLabel,
  required AppLocalizations t,
  required AppCurrency currency,
  int maxCategories = 5,
}) {
  final totals = movementTotals(movements);
  final byCategory = <String, double>{};
  final byPayer = <String, double>{};
  for (final expense in movements.where(_isExpense)) {
    byCategory.update(
      movementCategory(t, expense),
      (total) => total + expense.amount,
      ifAbsent: () => expense.amount,
    );
    final payer = expense.payerName;
    if (payer != null) {
      byPayer.update(
        payer,
        (total) => total + expense.amount,
        ifAbsent: () => expense.amount,
      );
    }
  }

  final categories = _byAmount(byCategory);
  final shown = categories.take(maxCategories).toList();
  final rest = categories
      .skip(maxCategories)
      .fold<double>(0, (total, entry) => total + entry.value);

  String line(String label, double amount) =>
      '• $label: ${currency.format(amount)}';

  return [
    t.exportCsvShareSubject(monthLabel),
    '',
    t.financeShareSpent(currency.format(totals.spent)),
    if (totals.income > 0) t.financeShareIncome(currency.format(totals.income)),
    if (shown.isNotEmpty) ...[
      '',
      t.financeShareCategories,
      for (final entry in shown) line(entry.key, entry.value),
      if (rest > 0) line(t.financeShareOther, rest),
    ],
    if (byPayer.length > 1) ...[
      '',
      t.financeSharePayers,
      for (final entry in _byAmount(byPayer)) line(entry.key, entry.value),
    ],
  ].join('\n');
}

bool _isExpense(ExpenseModel expense) =>
    !expense.isIncome && !expense.isSettlement;

List<MapEntry<String, double>> _byAmount(Map<String, double> totals) =>
    totals.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
