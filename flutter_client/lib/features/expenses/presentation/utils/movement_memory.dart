import 'package:homesync_client/features/expenses/domain/models/feed_item_model.dart';
import 'package:homesync_client/features/expenses/domain/repositories/expense_repository.dart';
import 'package:homesync_client/features/expenses/presentation/utils/finance_localization.dart';

/// Un título que el hogar ya cargó, con los datos de la última vez.
class LearnedMovement {
  final String token;
  final String title;
  final bool isIncome;
  final double amount;
  final String? category;
  final SplitType? splitType;
  final String payerId;
  final String expenseId;
  final DateTime lastDate;
  final int times;

  const LearnedMovement({
    required this.token,
    required this.title,
    required this.isIncome,
    required this.amount,
    required this.category,
    required this.splitType,
    required this.payerId,
    required this.expenseId,
    required this.lastDate,
    required this.times,
  });
}

/// Movimientos que no se repiten cargándolos a mano: tienen su propio flujo.
const _notLearnable = {'settlement', 'allowance', 'savings'};

/// Agrupa los movimientos reales por título. Sale del feed que la app ya tiene
/// cargado, así que solo incluye lo que la persona puede ver.
List<LearnedMovement> buildMovementMemory(Iterable<FeedItemModel> feed) {
  final latest = <String, FeedItemModel>{};
  final times = <String, int>{};
  for (final item in feed) {
    if (!item.isRealExpense || item.isSettlement) continue;
    if (_notLearnable.contains(item.category?.toLowerCase())) continue;
    final token = normalizeFinanceToken(item.title);
    if (token.length < 2) continue;

    final key = '${item.transactionType}|$token';
    times[key] = (times[key] ?? 0) + 1;
    final known = latest[key];
    if (known == null || item.date.isAfter(known.date)) latest[key] = item;
  }

  return [
    for (final MapEntry(:key, value: item) in latest.entries)
      LearnedMovement(
        token: normalizeFinanceToken(item.title),
        title: item.title.trim(),
        isIncome: item.transactionType == 'income',
        amount: item.amount,
        category: item.category,
        splitType: SplitType.values
            .where((mode) => mode.name == item.splitType)
            .firstOrNull,
        payerId: item.payerId,
        expenseId: item.id,
        lastDate: item.date,
        times: times[key]!,
      ),
  ];
}

/// Qué ofrecer mientras se escribe: primero lo que empieza igual, después lo
/// más usado y lo más reciente.
List<LearnedMovement> suggestMovements(
  List<LearnedMovement> memory,
  String query, {
  int limit = 3,
}) {
  final token = normalizeFinanceToken(query);
  if (token.length < 2) return const [];

  final matches = memory
      .where((m) => m.token.startsWith(token) || m.token.contains(' $token'))
      .toList()
    ..sort((a, b) {
      final aStarts = a.token.startsWith(token) ? 0 : 1;
      final bStarts = b.token.startsWith(token) ? 0 : 1;
      if (aStarts != bStarts) return aStarts - bStarts;
      if (a.times != b.times) return b.times - a.times;
      return b.lastDate.compareTo(a.lastDate);
    });
  return matches.take(limit).toList(growable: false);
}

/// El movimiento con exactamente ese título. Si existe como gasto y como
/// ingreso, manda el tipo que está puesto en el formulario.
LearnedMovement? exactMemoryFor(
  List<LearnedMovement> memory,
  String title, {
  required bool preferIncome,
}) {
  final token = normalizeFinanceToken(title);
  if (token.isEmpty) return null;
  LearnedMovement? otherType;
  for (final movement in memory) {
    if (movement.token != token) continue;
    if (movement.isIncome == preferIncome) return movement;
    otherType = movement;
  }
  return otherType;
}

/// Un movimiento cuyo título empieza igual, palabra por palabra. Solo responde
/// si todos los parecidos tienen la misma categoría: "Compra" no dice nada si
/// hubo compras de ropa y de comida.
LearnedMovement? relatedMemoryFor(
  List<LearnedMovement> memory,
  String title, {
  required bool isIncome,
}) {
  final token = normalizeFinanceToken(title);
  if (token.length < 4) return null;
  LearnedMovement? found;
  for (final movement in memory) {
    if (movement.isIncome != isIncome || movement.token.length < 4) continue;
    final related = movement.token == token ||
        movement.token.startsWith('$token ') ||
        token.startsWith('${movement.token} ');
    if (!related) continue;
    if (found != null && found.category != movement.category) return null;
    found = movement;
  }
  return found;
}
