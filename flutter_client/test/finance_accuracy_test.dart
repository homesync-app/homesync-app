import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homesync_client/core/providers/currency_provider.dart';
import 'package:homesync_client/core/utils/debt_simplifier.dart';
import 'package:homesync_client/features/expenses/domain/models/expense_model.dart';
import 'package:homesync_client/features/expenses/domain/models/expense_template_model.dart';
import 'package:homesync_client/features/expenses/domain/models/feed_item_model.dart';
import 'package:homesync_client/features/expenses/domain/utils/expense_dates.dart';
import 'package:homesync_client/features/expenses/presentation/utils/finance_localization.dart';
import 'package:homesync_client/features/expenses/presentation/utils/movement_history.dart';
import 'package:homesync_client/l10n/generated/app_localizations.dart';

final _es = lookupAppLocalizations(const Locale('es'));
final _en = lookupAppLocalizations(const Locale('en'));

ExpenseModel _movement(
  String title,
  double amount, {
  String type = 'expense',
  String category = 'other',
  String splitType = 'equal',
  String payer = 'Ana Pérez',
  String? description,
}) =>
    ExpenseModel(
      id: '$title-$amount',
      title: title,
      amount: amount,
      category: category,
      householdId: 'h',
      paidBy: payer,
      paidAt: DateTime(2026, 10, 5, 12),
      createdAt: DateTime(2026, 10, 5, 12),
      payerFullName: payer,
      type: type,
      splitType: splitType,
      description: description,
    );

void main() {
  group('fechas', () {
    test('hoy conserva la hora; otro día va al mediodía local', () {
      final now = DateTime(2026, 12, 25, 21, 40);
      expect(expenseInstantForDay(DateTime(2026, 12, 25), now: now), now);
      expect(
        expenseInstantForDay(DateTime(2026, 12, 1), now: now),
        DateTime(2026, 12, 1, 12),
      );
    });

    test('un vencimiento es el mismo día en cualquier zona', () {
      for (final raw in [
        '2026-12-10',
        '2026-12-10T00:00:00+00:00',
        '2026-12-10 00:00:00Z',
      ]) {
        expect(parseDueDay(raw), DateTime(2026, 12, 10), reason: raw);
      }
      expect(parseDueDay(null), isNull);
      expect(parseDueDay('no es fecha'), isNull);
    });

    test('el feed lee vencimientos como día y movimientos como instante', () {
      final planned = FeedItemModel.fromJson(const {
        'record_type': 'planned',
        'id': 'p',
        'title': 'Luz',
        'amount': 10,
        'date': '2026-12-10T00:00:00+00:00',
      });
      expect(planned.date, DateTime(2026, 12, 10));

      final real = FeedItemModel.fromJson(const {
        'record_type': 'expense',
        'id': 'e',
        'title': 'Pan',
        'amount': 10,
        'date': '2026-12-10T15:00:00+00:00',
      });
      expect(real.date.isUtc, isFalse);
      expect(real.date.toUtc(), DateTime.utc(2026, 12, 10, 15));
    });

    test('el modelo muestra en hora local y guarda en UTC', () {
      final expense = ExpenseModel.fromJson(const {
        'id': 'e',
        'title': 'Pan',
        'amount': 10,
        'household_id': 'h',
        'paid_by': 'u',
        'created_by_id': 'u',
        'paid_at': '2026-12-10T15:00:00+00:00',
        'created_at': '2026-12-10T15:00:00+00:00',
      });
      expect(expense.paidAt.isUtc, isFalse);
      expect(expense.createdById, 'u');
      expect(expense.toMap()['paid_at'], '2026-12-10T15:00:00.000Z');
    });

    test('la próxima ejecución de un fijo viaja como fecha', () {
      final template = ExpenseTemplateModel(
        id: 't',
        householdId: 'h',
        title: 'Luz',
        defaultAmount: 10,
        category: 'utilities',
        dayOfMonth: 5,
        splitType: 'equal',
        payerDefault: 'u',
        goalId: 'g',
        nextExecutionDate: DateTime(2026, 12, 5),
      );
      final json = template.toJson();
      expect(json['next_execution_date'], '2026-12-05');
      expect(json['goal_id'], 'g');
    });
  });

  group('títulos', () {
    String title(String text, {String? key, String? category, String? type}) =>
        localizedFinanceTitle(
          _en,
          title: text,
          titleKey: key,
          category: category,
          transactionType: type,
        );

    test('respeta lo que la persona escribió', () {
      expect(
        title(
          'Supermercado Coto',
          key: 'financeTitleSupermarket',
          category: 'supermarket',
        ),
        'Supermercado Coto',
      );
      expect(title('Auriculares', category: 'mercadolibre'), 'Auriculares');
      // Renombrado: la clave vieja no pisa el título nuevo.
      expect(title('Disney', key: 'financeTitleNetflix'), 'Disney');
    });

    test('traduce solo los nombres genéricos', () {
      expect(title('Alquiler', category: 'rent'), _en.financeTitleRent);
      expect(title('Compras del supermercado'), _en.financeTitleSupermarket);
      expect(title('Lo que sea', type: 'settlement'),
          _en.financeTitleBalanceSettlement);
      expect(title('', key: 'financeTitleGas'), _en.financeTitleGas);
    });
  });

  group('saldos chicos', () {
    test('en pesos no se reclama el redondeo; en dólares sí', () {
      expect(currencyByCode('ARS').settledTolerance, 10);
      expect(currencyByCode('USD').settledTolerance, 0.05);
    });

    test('no propone pagar un resto de redondeo', () {
      const balances = [
        HouseholdBalanceModel(userId: 'a', balance: 0.4),
        HouseholdBalanceModel(userId: 'b', balance: -0.4),
      ];
      expect(DebtSimplifier.simplify(balances), hasLength(1));
      expect(DebtSimplifier.simplify(balances, tolerance: 10), isEmpty);
    });
  });

  group('historial', () {
    final movements = [
      _movement('Coto', 1000, category: 'supermarket'),
      _movement('Nafta', 500, category: 'transport', payer: 'Blas Gómez'),
      _movement('Regalo mamá', 300, splitType: 'gift'),
      _movement('Remera', 200, category: 'clothing', splitType: 'personal'),
      _movement('Sueldo', 5000, type: 'income', category: 'salary'),
      _movement('x', 700, type: 'settlement', category: 'settlement'),
    ];
    List<String> titles(MovementFilter filter, [String query = '']) =>
        filterMovements(movements, t: _es, filter: filter, query: query)
            .map((m) => m.title)
            .toList();

    test('filtra por tipo y por reparto', () {
      expect(titles(MovementFilter.all), hasLength(6));
      expect(titles(MovementFilter.expenses), hasLength(4));
      expect(titles(MovementFilter.incomes), ['Sueldo']);
      expect(titles(MovementFilter.shared), ['Coto', 'Nafta', 'Sueldo']);
      expect(titles(MovementFilter.personal), ['Regalo mamá', 'Remera']);
    });

    test('busca sin tildes por título, categoría y persona', () {
      expect(titles(MovementFilter.all, 'MAMA'), ['Regalo mamá']);
      expect(titles(MovementFilter.all, 'supermercado'), ['Coto']);
      expect(titles(MovementFilter.all, 'gomez'), ['Nafta']);
      expect(titles(MovementFilter.all, 'nada'), isEmpty);
    });

    test('una liquidación no suma como gasto', () {
      final totals = movementTotals(movements);
      expect(totals.spent, 2000);
      expect(totals.income, 5000);
    });

    test('el resumen para chat cierra con los totales', () {
      final text = buildMovementSummary(
        movements: movements,
        monthLabel: 'octubre de 2026',
        t: _es,
        currency: currencyByCode('ARS'),
        maxCategories: 2,
      ).replaceAll('\u00A0', ' ');
      expect(
        text,
        '''
Finanzas de octubre de 2026 — HomeSync

Gastos: \$ 2.000
Ingresos: \$ 5.000

En qué se fue
• Supermercado: \$ 1.000
• Transporte: \$ 500
• Otros: \$ 500

Quién pagó
• Ana: \$ 1.500
• Blas: \$ 500''',
      );
    });

    test('con una sola persona no lista pagadores', () {
      final text = buildMovementSummary(
        movements: [_movement('Pan', 10)],
        monthLabel: 'octubre de 2026',
        t: _es,
        currency: currencyByCode('ARS'),
      );
      expect(text, isNot(contains(_es.financeSharePayers)));
      expect(text, isNot(contains('Ingresos')));
    });
  });

  test('los avisos distinguen ingreso y gasto cargado a nombre de otro', () {
    expect(
      _es.notifExpenseAddedBody('Ana', 'income', 'Sueldo', r'$ 5'),
      r'Ana registró el ingreso Sueldo ($ 5)',
    );
    expect(
      _es.notifExpenseAddedBody('Ana', 'on_behalf', 'Coto', r'$ 5'),
      r'Ana cargó a tu nombre Coto ($ 5)',
    );
    expect(
      _en.notifExpenseAddedBody('Ana', 'expense', 'Coto', r'$ 5'),
      r'Ana spent on Coto ($ 5)',
    );
  });
}
