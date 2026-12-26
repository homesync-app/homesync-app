/// Fechas de Finanzas. Un movimiento es un **instante** (se guarda en UTC y se
/// muestra en hora local); un vencimiento es un **día** sin hora.
library;

/// Instante para guardar un movimiento cuyo día se eligió en el calendario.
///
/// Hoy conserva la hora actual, para que lo último cargado quede arriba. Otro
/// día va al mediodía local: con la medianoche, un gasto del día 1 podía
/// terminar contado en el mes anterior.
DateTime expenseInstantForDay(DateTime day, {DateTime? now}) {
  final current = now ?? DateTime.now();
  final isToday = day.year == current.year &&
      day.month == current.month &&
      day.day == current.day;
  return isToday ? current : DateTime(day.year, day.month, day.day, 12);
}

/// Lee un instante de la base en hora local.
DateTime? parseExpenseInstant(Object? raw) =>
    DateTime.tryParse(raw?.toString() ?? '')?.toLocal();

/// Lee un día de vencimiento. Ignora la hora y la zona: `2026-12-10T00:00Z` es
/// el 10 en cualquier país.
DateTime? parseDueDay(Object? raw) {
  final text = raw?.toString() ?? '';
  final parsed = DateTime.tryParse(
    text.length >= 10 ? text.substring(0, 10) : text,
  );
  return parsed == null
      ? null
      : DateTime(parsed.year, parsed.month, parsed.day);
}
