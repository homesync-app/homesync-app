import 'package:flutter_test/flutter_test.dart';
import 'package:homesync_client/features/expenses/domain/models/feed_item_model.dart';
import 'package:homesync_client/features/expenses/domain/repositories/expense_repository.dart';
import 'package:homesync_client/features/expenses/domain/utils/month_pace.dart';
import 'package:homesync_client/features/expenses/presentation/utils/movement_memory.dart';
import 'package:homesync_client/features/expenses/presentation/widgets/expense_category_matcher.dart';
import 'package:homesync_client/features/expenses/presentation/widgets/expense_form_data.dart';
import 'package:homesync_client/features/expenses/presentation/widgets/expense_split_builder.dart';

FeedItemModel _item(
  String title, {
  String category = 'other',
  String type = 'expense',
  String record = 'expense',
  double amount = 1000,
  int day = 1,
  String split = 'equal',
}) =>
    FeedItemModel(
      recordType: record,
      transactionType: type,
      id: '$title-$day',
      title: title,
      amount: amount,
      category: category,
      splitType: split,
      payerId: 'me',
      date: DateTime(2026, 11, day, 12),
      status: 'paid',
    );

void main() {
  final expenses = buildExpenseCategories();
  final incomes = buildIncomeCategories();

  (bool, String) guess(
    String title, {
    bool isIncome = false,
    bool canSwitchType = true,
    List<FeedItemModel> history = const [],
  }) {
    final result = resolveExpenseCategoryMatch(
      title: title,
      isIncome: isIncome,
      expenseCategories: expenses,
      incomeCategories: incomes,
      selectedCategory: (isIncome ? incomes : expenses).last,
      canSwitchType: canSwitchType,
      memory: buildMovementMemory(history),
    );
    return (result.isIncome, result.selectedCategory!['id'] as String);
  }

  group('categoría automática', () {
    test('un gasto no pasa a ingreso por una palabra ambigua', () {
      const expected = {
        'Regalo mamá': 'other',
        'Regalo día de la madre': 'other',
        'Premio': 'other',
        'Mercado Pago': 'other',
        'Luz pagada con mercado pago': 'utilities',
        'Comisión banco': 'finanzas',
        'Honorarios abogado': 'other',
        'Sueldo de la niñera': 'other',
        'Plazo fijo': 'finanzas',
      };
      for (final MapEntry(key: title, value: category) in expected.entries) {
        expect(guess(title), (false, category), reason: title);
      }
    });

    test('las palabras sin dudas sí pasan a ingreso', () {
      expect(guess('Sueldo'), (true, 'salary'));
      expect(guess('Cobro de sueldo abril'), (true, 'salary'));
      expect(guess('Aguinaldo'), (true, 'bonus'));
      expect(guess('Vendí la bici'), (true, 'ventas'));
      expect(guess('Reintegro'), (true, 'reembolso'));
    });

    test('respeta el tipo elegido a mano', () {
      expect(guess('Sueldo', canSwitchType: false).$1, isFalse);
      expect(
        guess('Supermercado', isIncome: true, canSwitchType: false),
        (true, 'other'),
      );
      expect(
        guess('Regalo abuela', isIncome: true, canSwitchType: false),
        (true, 'gift'),
      );
    });

    test('reconoce títulos comunes, con tilde, plural o marca', () {
      const expected = {
        'Veterinaria': 'pets',
        'Verdulería': 'supermarket',
        'Coto': 'supermarket',
        'Día': 'supermarket',
        'Cooperativa Obrera': 'supermarket',
        'Farmacity': 'health',
        'Peluquería': 'other',
        'Monotributo': 'other',
        'Edesur': 'utilities',
        'Expensas': 'rent',
        'Empanadas': 'restaurants',
        'Cena afuera': 'restaurants',
        'Nafta': 'transport',
        'Alquiler de auto': 'transport',
        'Alquiler': 'rent',
        'Netflix': 'entertainment',
        'Zapatillas': 'clothing',
        'Cuota del colegio': 'education',
        'Mercado Libre': 'mercadolibre',
        'Compras del mes': 'supermarket',
        'Groceries': 'supermarket',
      };
      for (final MapEntry(key: title, value: category) in expected.entries) {
        expect(guess(title), (false, category), reason: title);
      }
    });
  });

  group('memoria del hogar', () {
    test('el mismo título usa la última categoría', () {
      final history = [
        _item('Peluquería', category: 'health', day: 3),
        _item('peluqueria', category: 'clothing', day: 9),
      ];
      expect(guess('PELUQUERÍA', history: history), (false, 'clothing'));
    });

    test('"Otros" no tapa una palabra conocida', () {
      expect(
        guess('Farmacia', history: [_item('Farmacia')]),
        (false, 'health'),
      );
    });

    test('un título parecido ayuda solo si no hay dudas', () {
      final luna = [_item('Lo de Marta', category: 'restaurants')];
      expect(guess('Lo de Marta viernes', history: luna).$2, 'restaurants');
      final mixed = [
        _item('Cuota club', category: 'entertainment'),
        _item('Cuota moto', category: 'transport'),
      ];
      expect(guess('Cuota', history: mixed).$2, 'other');
    });

    test('un ingreso habitual se reconoce, salvo que se elija Gasto', () {
      final history = [_item('Depto Mitre', category: 'other', type: 'income')];
      expect(guess('Depto Mitre', history: history).$1, isFalse);
      final sales = [_item('Feria', category: 'ventas', type: 'income')];
      expect(guess('Feria', history: sales), (true, 'ventas'));
      expect(
        guess('Feria', history: sales, canSwitchType: false).$1,
        isFalse,
      );
    });

    test('guarda lo último y no aprende de liquidaciones ni pendientes', () {
      final memory = buildMovementMemory([
        _item('Nafta', amount: 100, day: 2),
        _item('Nafta', amount: 300, day: 20),
        _item('Nafta', amount: 200, day: 10),
        _item('Pago a Ana', type: 'settlement', category: 'settlement'),
        _item('Mesada', category: 'allowance'),
        _item('Internet', record: 'planned'),
      ]);
      expect(memory, hasLength(1));
      expect(memory.single.amount, 300);
      expect(memory.single.times, 3);
      expect(memory.single.splitType, SplitType.equal);
    });

    test('sugiere primero lo que empieza igual y lo más usado', () {
      final memory = buildMovementMemory([
        _item('Cena afuera', day: 1),
        _item('Cena afuera', day: 2),
        _item('Cena Ana', day: 9),
        _item('Pizza cena', day: 10),
        _item('Cenicero', day: 11),
        _item('Nafta', day: 12),
      ]);
      List<String> titles(String query) =>
          suggestMovements(memory, query).map((m) => m.title).toList();
      expect(titles('cen'), ['Cena afuera', 'Cenicero', 'Cena Ana']);
      expect(titles('c'), isEmpty);
      expect(titles('ana'), ['Cena Ana']);
      expect(titles('xyz'), isEmpty);
    });
  });

  group('reparto proporcional', () {
    test('suma siempre el total, sin partes negativas', () {
      expect(splitInProportion(12000, {'a': 7000, 'b': 3000}), {
        'a': 8400.0,
        'b': 3600.0,
      });
      for (final total in [1.0, 2.0, 10.01, 99999.0, 1234.56]) {
        final parts = splitInProportion(
          total,
          {'a': 1, 'b': 1, 'c': 1, 'd': 1},
        );
        expect(
          parts.values.reduce((x, y) => x + y),
          closeTo(total, 0.001),
          reason: '$total',
        );
        expect(parts.values.every((v) => v >= 0), isTrue, reason: '$total');
      }
      expect(splitInProportion(0, {'a': 1}), isEmpty);
    });
  });

  group('ritmo del mes', () {
    test('compara hasta el mismo día, o el fin de un mes más corto', () {
      expect(
        samePointInMonth(DateTime(2026, 11), DateTime(2026, 12, 5, 9)),
        DateTime(2026, 11, 6),
      );
      expect(
        samePointInMonth(DateTime(2026, 2), DateTime(2026, 3, 30)),
        DateTime(2026, 3),
      );
      expect(
        samePointInMonth(DateTime(2026, 11), DateTime(2026, 12, 31)),
        DateTime(2026, 12),
      );
    });

    test('el día 5 no felicita por un mes recién empezado', () {
      final pace = MonthPace(
        spent: 200,
        previousSpent: 160,
        previousMonth: DateTime(2026, 11),
        laterSpent: const [],
      );
      expect(pace.deltaPercent, 25);
      expect(
        MonthPace(
          spent: 200,
          previousSpent: 0,
          previousMonth: DateTime(2026, 11),
          laterSpent: const [],
        ).deltaPercent,
        isNull,
      );
    });

    test('estima con lo que falta según los meses anteriores', () {
      double? close(double spent, List<double> later, {double pending = 0}) =>
          MonthPace(
            spent: spent,
            previousSpent: 0,
            previousMonth: DateTime(2026, 11),
            laterSpent: later,
          ).estimateClose(pending: pending);

      expect(close(425000, [1480000, 1485000, 1518000]), 1900000);
      // Lo agendado es el piso.
      expect(close(100000, [0, 0], pending: 300000), 400000);
      // Con un solo mes no se promete nada, y al final ya no falta nada.
      expect(close(100, [50]), isNull);
      expect(close(100000, [0, 0]), isNull);
    });

    test('el redondeo nunca queda por debajo de lo gastado', () {
      expect(roundEstimate(847312), 850000);
      expect(roundEstimate(1030833), 1050000);
      expect(roundEstimate(1000), 1000);
      expect(roundEstimate(841000, floor: 841000), 841000);
    });
  });
}
