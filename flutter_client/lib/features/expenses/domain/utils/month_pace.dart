import 'dart:math' as math;

/// Desde qué día tiene sentido comparar: antes, un alquiler pagado el 1 en vez
/// del 3 alcanza para dar vuelta el resultado.
const monthPaceFirstDay = 5;

/// Meses completos que se miran para estimar el cierre.
const monthPaceHistory = 3;

/// Hasta dónde contar un mes anterior para compararlo con lo que va de este:
/// el final del mismo día, o del mes si es más corto.
DateTime samePointInMonth(DateTime month, DateTime now) {
  final sameDay = DateTime(month.year, month.month, now.day + 1);
  final monthEnd = DateTime(month.year, month.month + 1);
  return sameDay.isBefore(monthEnd) ? sameDay : monthEnd;
}

/// Cómo viene el mes en curso frente a los anteriores.
class MonthPace {
  /// Gastado en lo que va del mes.
  final double spent;

  /// Gastado el mes pasado hasta este mismo día.
  final double previousSpent;
  final DateTime previousMonth;

  /// Gastado en meses anteriores desde este día hasta el final.
  final List<double> laterSpent;

  const MonthPace({
    required this.spent,
    required this.previousSpent,
    required this.previousMonth,
    required this.laterSpent,
  });

  /// Variación contra la misma altura del mes pasado, o null si no se puede
  /// comparar.
  int? get deltaPercent => spent <= 0 || previousSpent <= 0
      ? null
      : ((spent - previousSpent) / previousSpent * 100).round();

  /// Estima con cuánto cierra el mes: lo gastado más lo que se suele gastar
  /// desde este día hasta el final.
  ///
  /// No se proyecta "tanto por día" porque el gasto no es parejo: en un hogar
  /// que paga el alquiler el 20, el día 15 daría la mitad de lo real. Lo que ya
  /// está agendado para este mes ([pending]) es el piso.
  ///
  /// Null si hay menos de dos meses de historia, o si ya no falta nada.
  double? estimateClose({double pending = 0}) {
    if (spent <= 0 || laterSpent.length < 2) return null;
    final usual =
        laterSpent.fold<double>(0, (sum, v) => sum + v) / laterSpent.length;
    final close = roundEstimate(spent + math.max(usual, pending), floor: spent);
    return close > spent ? close : null;
  }
}

/// Redondea a dos cifras (o al medio, si empieza con 1 o 2): "$ 850.000" dice
/// estimado, "$ 847.312" promete una precisión que no hay. Nunca queda por
/// debajo de [floor].
double roundEstimate(double value, {double floor = 0}) {
  if (value <= 0) return floor;
  final exponent = (math.log(value) / math.ln10).floor() - 1;
  var step = math.pow(10, exponent).toDouble();
  if (value / step < 25) step /= 2;
  final rounded = (value / step).round() * step;
  return rounded < floor ? floor : rounded;
}
