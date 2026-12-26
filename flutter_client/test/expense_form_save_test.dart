import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:homesync_client/core/errors/failures.dart';
import 'package:homesync_client/core/providers/connectivity_provider.dart';
import 'package:homesync_client/core/providers/core_providers.dart';
import 'package:homesync_client/core/providers/premium_provider.dart';
import 'package:homesync_client/core/providers/theme_provider.dart'
    show sharedPreferencesProvider;
import 'package:homesync_client/core/theme/app_theme.dart';
import 'package:homesync_client/features/dashboard/presentation/providers/dashboard_provider.dart';
import 'package:homesync_client/features/expenses/domain/models/category_budget_model.dart';
import 'package:homesync_client/features/expenses/domain/models/expense_model.dart';
import 'package:homesync_client/features/expenses/domain/models/expense_template_model.dart';
import 'package:homesync_client/features/expenses/domain/models/feed_item_model.dart';
import 'package:homesync_client/features/expenses/domain/repositories/expense_repository.dart';
import 'package:homesync_client/features/expenses/presentation/providers/budget_provider.dart';
import 'package:homesync_client/features/expenses/presentation/providers/expense_provider.dart';
import 'package:homesync_client/features/expenses/presentation/providers/month_pace_provider.dart';
import 'package:homesync_client/features/expenses/presentation/providers/trend_provider.dart';
import 'package:homesync_client/features/expenses/presentation/screens/expenses_screen.dart';
import 'package:homesync_client/features/expenses/presentation/screens/movement_history_screen.dart';
import 'package:homesync_client/features/expenses/presentation/widgets/budget_alert_line.dart';
import 'package:homesync_client/features/expenses/presentation/widgets/expense_detail_sheet.dart';
import 'package:homesync_client/features/expenses/presentation/widgets/expense_form_sheet.dart';
import 'package:homesync_client/features/expenses/presentation/widgets/recurring_expense_form_sheet.dart';
import 'package:homesync_client/features/expenses/presentation/widgets/spend_trend_card.dart';
import 'package:homesync_client/features/household/domain/models/household_model.dart';
import 'package:homesync_client/features/household/domain/models/member.dart';
import 'package:homesync_client/features/household/presentation/providers/household_providers.dart';
import 'package:homesync_client/features/shopping/domain/models/shopping_model.dart';
import 'package:homesync_client/features/shopping/presentation/providers/shopping_provider.dart';
import 'package:homesync_client/l10n/generated/app_localizations.dart';
import 'package:homesync_client/shared/widgets/app_snack_bar.dart';
import 'package:shared_preferences/shared_preferences.dart';

typedef _Saved = ({
  String? id,
  String title,
  double amount,
  String category,
  String paidBy,
  DateTime paidAt,
  String? description,
  SplitType splitType,
  String type,
  Map<String, double> splits,
  String? requestId,
});

class _Repo extends Fake implements ExpenseRepository {
  final saved = <_Saved>[];
  final deleted = <String>[];
  final templates = <ExpenseTemplateModel>[];
  final monthsAsked = <DateTime>[];
  int failNextSaves = 0;
  Map<DateTime, List<ExpenseModel>> months = {};
  List<ExpenseModel> details = [];

  @override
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
    String? requestId,
  }) async {
    saved.add(
      (
        id: id,
        title: title,
        amount: amount,
        category: category,
        paidBy: paidBy,
        paidAt: paidAt,
        description: description,
        splitType: splitType,
        type: type,
        splits: {
          for (final split in splits ?? const [])
            split['user_id'] as String: split['amount'] as double,
        },
        requestId: requestId,
      ),
    );
    if (failNextSaves > 0) {
      failNextSaves--;
      return const Left(ServerFailure('timeout'));
    }
    return const Right(null);
  }

  int feedLoads = 0;
  List<FeedItemModel> feed = [];
  final planned = <String>[];

  @override
  Future<Either<Failure, List<FeedItemModel>>> getCombinedFeed(
    String householdId, {
    int limit = 200,
  }) async {
    feedLoads++;
    return Right(feed);
  }

  @override
  Future<Either<Failure, Map<String, dynamic>>> payPlannedExpense({
    required String plannedId,
    required double amount,
    required DateTime paidAt,
    required String paidBy,
  }) async {
    planned.add('pay $plannedId');
    return const Right({'success': true});
  }

  @override
  Future<Either<Failure, Unit>> deletePlannedExpense(String id) async {
    planned.add('skip $id');
    return const Right(unit);
  }

  @override
  Future<Either<Failure, Unit>> restorePlannedExpense(String id) async {
    planned.add('restore $id');
    return const Right(unit);
  }

  @override
  Future<Either<Failure, void>> deleteExpense(String id) async {
    deleted.add(id);
    return const Right(null);
  }

  @override
  Future<Either<Failure, Unit>> saveTemplate(ExpenseTemplateModel t) async {
    templates.add(t);
    return const Right(unit);
  }

  @override
  Future<Either<Failure, List<ExpenseTemplateModel>>> getTemplates(
    String householdId,
  ) async =>
      const Right([]);

  @override
  Future<Either<Failure, Unit>> processRecurringExpenses(String id) async =>
      const Right(unit);

  @override
  Future<Either<Failure, List<ExpenseModel>>> getRecentExpenses(
    String householdId,
  ) async =>
      Right(details);

  @override
  Future<Either<Failure, List<ExpenseModel>>> getExpensesForMonth(
    String householdId,
    DateTime month,
  ) async {
    monthsAsked.add(month);
    return Right(months[month] ?? const []);
  }

  @override
  Future<Either<Failure, List<Map<String, dynamic>>>>
      getExpensesWithSplitsByIds(
    List<String> expenseIds,
  ) async =>
          Right([
            for (final expense in details)
              if (expenseIds.contains(expense.id)) _row(expense),
          ]);

  @override
  Future<Either<Failure, Map<String, dynamic>>> getExpenseWithSplits(
    String expenseId,
  ) async =>
      Right(_row(details.firstWhere((e) => e.id == expenseId)));
}

/// La fila como la devuelve el servidor, con pagador y reparto.
Map<String, dynamic> _row(ExpenseModel expense) => {
      ...expense.toMap(),
      'id': expense.id,
      'created_by_id': expense.createdById,
      'users': {'full_name': expense.payerFullName},
      'expense_splits': [
        for (final split in expense.splits ?? const <ExpenseSplitModel>[])
          {
            'user_id': split.userId,
            'amount': split.amount,
            'users': {'full_name': split.fullName},
          },
      ],
    };

class _Members extends HouseholdMembersNotifier {
  _Members(this.members);
  final List<MemberModel> members;
  @override
  Future<List<MemberModel>> build() async => members;
}

class _NoShopping extends ShoppingItems {
  @override
  Future<List<ShoppingItemModel>> build() async => const [];
}

class _Premium extends PremiumNotifier {
  _Premium(this.active);
  final bool active;
  @override
  Future<bool> build() async => active;
}

MemberModel _member(
  String id,
  String name, {
  MemberType type = MemberType.parent,
  String role = 'member',
}) =>
    MemberModel(
      id: 'm-$id',
      userId: id,
      householdId: 'home',
      role: role,
      joinedAt: DateTime(2026),
      fullName: name,
      type: type,
    );

final _couple = [_member('me', 'Blas'), _member('ana', 'Ana')];

ExpenseModel _expense({
  String id = 'e1',
  String title = 'Cena',
  String type = 'expense',
  String createdBy = 'me',
  String? description,
  DateTime? paidAt,
}) =>
    ExpenseModel(
      id: id,
      title: title,
      amount: 1000,
      category: 'restaurants',
      householdId: 'home',
      paidBy: 'me',
      paidAt: paidAt ?? DateTime(2026, 10, 5, 12),
      createdAt: DateTime(2026, 10, 5, 12),
      payerFullName: 'Blas',
      createdById: createdBy,
      type: type,
      splitType: 'equal',
      description: description,
      splits: const [
        ExpenseSplitModel(userId: 'me', amount: 500, fullName: 'Blas'),
        ExpenseSplitModel(userId: 'ana', amount: 500, fullName: 'Ana'),
      ],
    );

final _es = lookupAppLocalizations(const Locale('es'));

void main() {
  late _Repo repo;
  late SharedPreferences prefs;

  // La fuente de prueba es el doble de ancha que Outfit: sin la real, el
  // layout desborda donde en un teléfono entra.
  setUpAll(() async {
    final loader = FontLoader('Outfit');
    for (final weight in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
      final bytes =
          File('assets/fonts/outfit/Outfit-$weight.ttf').readAsBytesSync();
      loader.addFont(Future.value(ByteData.sublistView(bytes)));
    }
    await loader.load();
  });

  setUp(() async {
    repo = _Repo();
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
  });

  Future<void> pump(
    WidgetTester tester,
    void Function(BuildContext context)? open, {
    List<MemberModel>? members,
    String householdType = 'couple',
    String financeMode = 'divided',
    Widget? home,
    Size size = const Size(412, 2400),
    double textScale = 1,
    bool premium = false,
    List<Override> overrides = const [],
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          currentUserIdProvider.overrideWithValue('me'),
          householdIdProvider.overrideWith((ref) async => 'home'),
          isOnlineProvider.overrideWithValue(true),
          expenseRepositoryProvider.overrideWithValue(repo),
          homeBootstrapProvider.overrideWith((ref) async => null),
          recentActivityRemoteProvider
              .overrideWith((ref) => Stream.value(const [])),
          premiumProvider.overrideWith(() => _Premium(premium)),
          shoppingItemsProvider.overrideWith(_NoShopping.new),
          householdMembersProvider
              .overrideWith(() => _Members(members ?? _couple)),
          currentHouseholdProvider.overrideWith(
            (ref) async => HouseholdModel(
              id: 'home',
              name: 'Casa',
              householdType: householdType,
              financeMode: financeMode,
            ),
          ),
          ...overrides,
        ],
        child: MaterialApp(
          theme: AppTheme.lightTheme(),
          locale: const Locale('es'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, app) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(textScale)),
            child: app!,
          ),
          home: home ??
              Scaffold(
                body: Consumer(
                  builder: (context, ref, _) {
                    // Como MainScreen: mantiene vivos hogar y miembros.
                    ref
                      ..watch(currentHouseholdProvider)
                      ..watch(householdMembersProvider);
                    return TextButton(
                      onPressed: () => open!(context),
                      child: const Text('abrir'),
                    );
                  },
                ),
              ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    if (home == null) {
      await tester.tap(find.text('abrir'));
      await tester.pumpAndSettle();
    }
  }

  Future<void> save(WidgetTester tester, [String? label]) async {
    final button = find.text(label ?? _es.expensesFormSaveButtonSaveExpense);
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
    // Deja vencer el aviso.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  }

  Finder amountField() => find.byType(TextFormField).first;

  testWidgets('un gasto nuevo se guarda completo y con clave de reintento',
      (tester) async {
    await pump(tester, ExpenseFormSheet.show);
    await tester.enterText(amountField(), '1000');
    await save(tester);

    final saved = repo.saved.single;
    expect(saved.id, isNull);
    expect(saved.paidBy, 'me');
    expect(saved.splitType, SplitType.equal);
    expect(saved.splits, {'me': 500.0, 'ana': 500.0});
    expect(saved.requestId, isNotEmpty);
    expect(DateTime.now().difference(saved.paidAt).inMinutes, lessThan(5));
  });

  testWidgets('reintentar después de un corte usa la misma clave',
      (tester) async {
    repo.failNextSaves = 1;
    await pump(tester, ExpenseFormSheet.show);
    await tester.enterText(amountField(), '1000');
    await save(tester);
    expect(find.text(_es.expensesFormSaveError), findsOneWidget);
    await save(tester);

    expect(repo.saved, hasLength(2));
    expect(repo.saved[0].requestId, repo.saved[1].requestId);
  });

  testWidgets('pasar por Ingreso y volver no convierte el gasto en personal',
      (tester) async {
    await pump(tester, ExpenseFormSheet.show);
    await tester.enterText(amountField(), '1000');
    await tester.tap(find.text(_es.expensesFormTypeIncome));
    await tester.pumpAndSettle();
    await tester.tap(find.text(_es.expensesFormTypeExpense));
    await tester.pumpAndSettle();
    await save(tester);

    expect(repo.saved.single.type, 'expense');
    expect(repo.saved.single.splitType, SplitType.equal);
    expect(repo.saved.single.splits, hasLength(2));
  });

  testWidgets('editar conserva la nota y la fecha', (tester) async {
    final original = _expense(description: 'Con los chicos');
    await pump(
      tester,
      (context) => ExpenseFormSheet.show(context, expense: original),
    );
    await save(tester);

    final saved = repo.saved.single;
    expect(saved.id, 'e1');
    expect(saved.requestId, isNull);
    expect(saved.description, 'Con los chicos');
    expect(saved.paidAt, original.paidAt);
    expect(saved.amount, 1000);
  });

  testWidgets('repetir crea uno nuevo con fecha de hoy', (tester) async {
    repo.details = [_expense(description: 'Con los chicos')];
    await pump(
      tester,
      (context) => ExpenseDetailSheet.show(context, repo.details.single),
    );
    await tester.ensureVisible(find.text(_es.expensesDetailRepeat));
    await tester.tap(find.text(_es.expensesDetailRepeat));
    await tester.pumpAndSettle();
    await save(tester);

    final saved = repo.saved.single;
    expect(saved.id, isNull);
    expect(saved.requestId, isNotEmpty);
    expect(saved.title, 'Cena');
    expect(saved.amount, 1000);
    expect(saved.description, isNull);
    expect(saved.splits, {'me': 500.0, 'ana': 500.0});
    expect(DateTime.now().difference(saved.paidAt).inMinutes, lessThan(5));
  });

  testWidgets('solo quien lo cargó ve Editar', (tester) async {
    repo.details = [_expense(createdBy: 'ana')];
    await pump(
      tester,
      (context) => ExpenseDetailSheet.show(context, repo.details.single),
    );
    expect(find.byTooltip(_es.commonEdit), findsNothing);
    expect(find.text(_es.expensesDetailRepeat), findsOneWidget);
  });

  testWidgets('una liquidación se puede deshacer', (tester) async {
    repo.details = [_expense(title: 'Liquidación', type: 'settlement')];
    await pump(
      tester,
      (context) => ExpenseDetailSheet.show(context, repo.details.single),
    );
    expect(find.byTooltip(_es.commonEdit), findsNothing);
    expect(find.text(_es.expensesDetailRepeat), findsNothing);
    await tester.tap(find.text(_es.expensesUndoSettlementAction));
    await tester.pumpAndSettle();
    await tester.tap(find.text(_es.expensesUndoSettlementConfirm));
    await tester.pumpAndSettle();
    expect(repo.deleted, ['e1']);
    expect(find.text(_es.expensesUndoSettlementDone), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });

  testWidgets('con tres personas dice Partes iguales, no 50/50',
      (tester) async {
    await pump(
      tester,
      ExpenseFormSheet.show,
      members: [..._couple, _member('juli', 'Juli')],
      householdType: 'friends',
    );
    expect(find.text('50/50'), findsNothing);
    expect(find.text(_es.expensesFormSplitEvenly), findsOneWidget);
  });

  testWidgets('un adolescente carga su gasto a su nombre', (tester) async {
    await pump(
      tester,
      ExpenseFormSheet.show,
      members: [
        _member('ana', 'Ana'),
        _member('me', 'Tomi', type: MemberType.teen),
      ],
      householdType: 'family',
    );
    await tester.enterText(amountField(), '300');
    await save(tester);
    expect(repo.saved.single.paidBy, 'me');
    expect(repo.saved.single.splits, {'me': 300.0});
  });

  testWidgets('editar un aporte automático no lo desvincula de la meta',
      (tester) async {
    await pump(
      tester,
      (context) => RecurringExpenseFormSheet.show(
        context,
        template: const ExpenseTemplateModel(
          id: 't1',
          householdId: 'home',
          title: 'Vacaciones',
          defaultAmount: 5000,
          category: 'finanzas',
          dayOfMonth: 5,
          splitType: 'equal',
          payerDefault: 'ana',
          goalId: 'goal-1',
        ),
      ),
    );
    await save(tester, _es.recurringExpenseSaveSubscription);
    expect(repo.templates.single.goalId, 'goal-1');
    expect(repo.templates.single.payerDefault, 'ana');
  });

  test('pagar, omitir y deshacer un vencimiento recargan la lista', () async {
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        currentUserIdProvider.overrideWithValue('me'),
        householdIdProvider.overrideWith((ref) async => 'home'),
        isOnlineProvider.overrideWithValue(true),
        expenseRepositoryProvider.overrideWithValue(repo),
        recentActivityRemoteProvider
            .overrideWith((ref) => Stream.value(const [])),
        homeBootstrapProvider.overrideWith((ref) async => null),
      ],
    );
    addTearDown(container.dispose);
    container.listen(combinedFeedControllerProvider, (_, __) {});
    await container.read(combinedFeedControllerProvider.future);
    await pumpEventQueue();
    final controller = container.read(combinedFeedControllerProvider.notifier);

    for (final action in [
      () => controller.payPlannedExpense(
            plannedId: 'p1',
            amount: 10,
            paidAt: DateTime(2026, 12, 5),
            paidBy: 'me',
          ),
      () => controller.discardPlannedExpense('p1'),
      () => controller.restorePlannedExpense('p1'),
    ]) {
      final before = repo.feedLoads;
      await action();
      await pumpEventQueue();
      expect(repo.feedLoads, greaterThan(before));
    }
    expect(repo.planned, ['pay p1', 'skip p1', 'restore p1']);
  });

  group('categoría y sugerencias al escribir', () {
    Finder titleField() => find.widgetWithText(
          TextField,
          _es.expensesFormTitleHintExpense,
        );

    FeedItemModel past(
      String title, {
      String id = 'old',
      String category = 'pets',
      double amount = 10000,
      String splitType = 'fixed',
      String payerId = 'me',
    }) =>
        FeedItemModel(
          recordType: 'expense',
          transactionType: 'expense',
          id: id,
          title: title,
          amount: amount,
          category: category,
          splitType: splitType,
          payerId: payerId,
          date: DateTime(2026, 11, 3, 12),
          status: 'paid',
        );

    testWidgets('un regalo se guarda como gasto compartido', (tester) async {
      await pump(tester, ExpenseFormSheet.show);
      await tester.enterText(amountField(), '1000');
      await tester.enterText(titleField(), 'Regalo mamá');
      await save(tester);

      final saved = repo.saved.single;
      expect(saved.type, 'expense');
      expect(saved.category, 'other');
      expect(saved.splitType, SplitType.equal);
      expect(saved.splits, hasLength(2));
    });

    testWidgets('lo que sugirió una palabra no queda pegado', (tester) async {
      await pump(tester, ExpenseFormSheet.show);
      await tester.enterText(amountField(), '1000');
      await tester.enterText(titleField(), 'Sueldo');
      await tester.pumpAndSettle();
      expect(find.text(_es.expensesFormSaveButtonSaveIncome), findsOneWidget);
      await tester.enterText(find.byType(TextField).at(1), 'Zapatillas');
      await tester.pumpAndSettle();
      await save(tester);

      final saved = repo.saved.single;
      expect(saved.type, 'expense');
      expect(saved.category, 'clothing');
      expect(saved.splitType, SplitType.equal);
    });

    testWidgets('elegir Gasto a mano gana sobre el título', (tester) async {
      await pump(tester, ExpenseFormSheet.show);
      await tester.enterText(amountField(), '1000');
      await tester.enterText(titleField(), 'Sueldo');
      await tester.pumpAndSettle();
      await tester.tap(find.text(_es.expensesFormTypeExpense));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).at(1), 'Sueldo Marta');
      await save(tester);

      expect(repo.saved.single.type, 'expense');
      expect(repo.saved.single.splitType, SplitType.equal);
    });

    testWidgets('la categoría elegida no la cambia el título', (tester) async {
      await pump(tester, ExpenseFormSheet.show);
      await tester.enterText(amountField(), '1000');
      await tester.enterText(titleField(), 'Cena');
      await tester.pumpAndSettle();
      final selector = find.text(_es.expensesFormCategoryRestaurants);
      await tester.ensureVisible(selector);
      await tester.tap(selector);
      await tester.pumpAndSettle();
      await tester.tap(find.text(_es.expensesFormCategoryEntertainment).last);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).at(1), 'Cena y pizza');
      await save(tester);

      expect(repo.saved.single.category, 'entertainment');
    });

    testWidgets('un toque repite monto, categoría y reparto', (tester) async {
      repo
        ..feed = [past('Lo de Luna')]
        ..details = [
          ExpenseModel(
            id: 'old',
            title: 'Lo de Luna',
            amount: 10000,
            category: 'pets',
            householdId: 'home',
            paidBy: 'me',
            paidAt: DateTime(2026, 11, 3, 12),
            createdAt: DateTime(2026, 11, 3, 12),
            type: 'expense',
            splitType: 'fixed',
            splits: const [
              ExpenseSplitModel(userId: 'me', amount: 7000, fullName: 'Blas'),
              ExpenseSplitModel(userId: 'ana', amount: 3000, fullName: 'Ana'),
            ],
          ),
        ];
      await pump(tester, ExpenseFormSheet.show);
      await tester.enterText(titleField(), 'lun');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Lo de Luna'));
      await tester.pumpAndSettle();
      // Cambió el precio: el reparto sigue la misma proporción.
      await tester.enterText(amountField(), '12000');
      await tester.pumpAndSettle();
      await save(tester);

      final saved = repo.saved.single;
      expect(saved.title, 'Lo de Luna');
      expect(saved.amount, 12000);
      expect(saved.category, 'pets');
      expect(saved.splitType, SplitType.fixed);
      expect(saved.splits, {'me': 8400.0, 'ana': 3600.0});
      expect(DateTime.now().difference(saved.paidAt).inMinutes, lessThan(5));
    });

    testWidgets('la sugerencia no pisa un monto ya escrito', (tester) async {
      repo.feed = [past('Lo de Luna', splitType: 'gift', payerId: 'ana')];
      await pump(tester, ExpenseFormSheet.show);
      await tester.enterText(amountField(), '500');
      await tester.enterText(titleField(), 'lo de');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Lo de Luna'));
      await tester.pumpAndSettle();
      // Otra cosa, después de haber tomado la sugerencia.
      expect(find.text(_es.expensesFormCategoryPets), findsOneWidget);
      await tester.enterText(find.byType(TextField).at(1), 'Netflix');
      await tester.pumpAndSettle();
      await save(tester);

      final saved = repo.saved.single;
      expect(saved.amount, 500);
      expect(saved.category, 'entertainment');
      // Que Ana haya invitado no significa que ahora invite yo.
      expect(saved.splitType, SplitType.equal);
    });

    testWidgets('las sugerencias entran en 320 dp con letra grande',
        (tester) async {
      repo.feed = [
        past('Veterinaria de la vuelta con vacunas y análisis', id: 'a'),
        past('Veterinaria', id: 'b', amount: 1234567.89),
      ];
      await pump(
        tester,
        ExpenseFormSheet.show,
        size: const Size(320, 2600),
        textScale: 1.3,
      );
      await tester.enterText(titleField(), 'vet');
      await tester.pumpAndSettle();
      expect(find.text('Veterinaria'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('presupuestos y ritmo del mes', () {
    List<Override> budget({required double before, required double after}) => [
          categoryBudgetsProvider.overrideWith(
            (ref) async => const [
              CategoryBudgetModel(
                id: 'b1',
                householdId: 'home',
                ownerUserId: 'me',
                category: 'restaurants',
                monthlyLimit: 10000,
              ),
            ],
          ),
          categorySpendReaderProvider.overrideWithValue(
            (start, end) async =>
                {'restaurants': repo.saved.isEmpty ? before : after},
          ),
        ];

    // Con la línea a la vista: el aviso tiene que salir con el gasto nuevo, no
    // con lo que ya estaba calculado.
    final home = Scaffold(
      body: Builder(
        builder: (context) => Column(
          children: [
            const BudgetAlertLine(),
            TextButton(
              onPressed: () => ExpenseFormSheet.show(context),
              child: const Text('nuevo'),
            ),
          ],
        ),
      ),
    );

    Future<void> saveDinner(WidgetTester tester) async {
      await tester.tap(find.text('nuevo'));
      await tester.pumpAndSettle();
      await tester.enterText(amountField(), '3000');
      await tester.enterText(find.byType(TextField).at(1), 'Cena');
      final button = find.text(_es.expensesFormSaveButtonSaveExpense);
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
    }

    testWidgets('guardar un gasto avisa si se pasó del tope', (tester) async {
      await pump(
        tester,
        null,
        home: home,
        premium: true,
        overrides: budget(before: 7500, after: 10500),
      );
      expect(find.textContaining('tope'), findsNothing);
      await saveDinner(tester);
      final message = _es.budgetAlertOver(
        _es.expensesFormCategoryRestaurants,
        '\$\u00A0500',
      );
      expect(find.text(_es.expensesFormSavedExpense), findsOneWidget);
      // La línea y, cuando termina la confirmación, el aviso.
      expect(find.text(message), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 1950));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text(message), findsNWidgets(2));

      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip(_es.commonClose));
      await tester.pumpAndSettle();
      expect(find.text(message), findsNothing);
    });

    testWidgets('sin Premium o lejos del tope no avisa', (tester) async {
      await pump(
        tester,
        null,
        home: home,
        overrides: budget(before: 7500, after: 10500),
      );
      await saveDinner(tester);
      await tester.pump(const Duration(seconds: 2));
      expect(find.textContaining('tope'), findsNothing);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
    });

    Future<void> trend(WidgetTester tester, DateTime now) async {
      final points = [
        for (var i = 5; i >= 0; i--)
          MonthlySpendPoint(
            month: DateTime(now.year, now.month - i),
            spent: i == 0 ? 200000 : 1000000,
          ),
      ];
      await pump(
        tester,
        null,
        home: const Scaffold(body: SpendTrendCard()),
        size: const Size(320, 700),
        textScale: 1.3,
        overrides: [
          monthPaceClockProvider.overrideWithValue(() => now),
          monthlySpendTrendProvider.overrideWith((ref) async => points),
          categorySpendReaderProvider.overrideWithValue((start, end) async {
            if (start == DateTime(now.year, now.month)) return {'x': 200000};
            // Cada mes anterior: 160.000 hasta este día y 840.000 después.
            return {'x': start.day == 1 ? 160000 : 840000};
          }),
        ],
      );
    }

    testWidgets('el día 5 compara contra el día 5 y estima el cierre',
        (tester) async {
      await trend(tester, DateTime(2026, 12, 5, 10));
      expect(find.text(_es.trendPaceUp(25, 'noviembre')), findsOneWidget);
      expect(find.text(_es.trendEstimatedCloseShare), findsOneWidget);
      // 200.000 más los 840.000 que se suelen gastar después del 5.
      expect(find.text('\$\u00A01.050.000'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('los primeros días no compara ni estima', (tester) async {
      await trend(tester, DateTime(2026, 12, 2, 10));
      expect(find.textContaining('esta altura'), findsNothing);
      expect(find.text(_es.trendEstimatedCloseShare), findsNothing);
    });
  });

  testWidgets('un aviso puede reemplazar a otro que se está cerrando',
      (tester) async {
    late BuildContext page;
    await pump(
      tester,
      null,
      home: Builder(
        builder: (context) {
          page = context;
          return const SizedBox.shrink();
        },
      ),
    );
    AppSnackBar.show(page, message: 'uno', type: AppSnackBarType.success);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1500));
    // El primero está saliendo y el reemplazo llega en su último instante.
    await tester.pump(const Duration(milliseconds: 390));
    AppSnackBar.show(page, message: 'dos', type: AppSnackBarType.warning);
    await tester.pump(const Duration(milliseconds: 20));
    expect(tester.takeException(), isNull);
    expect(find.text('uno'), findsNothing);
    expect(find.text('dos'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.text('dos'), findsNothing);
  });

  group('pantalla de movimientos', () {
    final today = DateTime.now();
    FeedItemModel item(String id, String title, String type,
            {bool due = false}) =>
        FeedItemModel(
          recordType: due ? 'planned' : 'expense',
          id: id,
          title: title,
          amount: 2600000,
          date: due ? today.subtract(const Duration(days: 3)) : today,
          category: 'utilities',
          payerId: 'ana',
          payerFullName: 'Ana',
          transactionType: type,
          splitType: 'equal',
          status: due ? 'pending' : 'paid',
        );

    testWidgets('entra en 320 dp con letra grande', (tester) async {
      repo.feed = [
        item('p1', 'Expensas del edificio', 'expense', due: true),
        item('e1', 'Luz', 'expense'),
        item('s1', 'Liquidación', 'settlement'),
      ];
      await pump(
        tester,
        null,
        home: const ExpensesScreen(),
        size: const Size(320, 1800),
        textScale: 1.3,
      );
      expect(find.text('Expensas del edificio'), findsOneWidget);
      expect(find.text(_es.expensesSettlementCardTitle), findsOneWidget);
      expect(find.text(_es.expensesHistoryOpen), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('omitir un vencimiento se puede deshacer', (tester) async {
      repo.feed = [item('p1', 'Expensas', 'expense', due: true)];
      await pump(tester, null, home: const ExpensesScreen());
      await tester.tap(find.text(_es.expensesPlannedSkip));
      await tester.pumpAndSettle();
      expect(find.text(_es.expensesPlannedSkippedSnack), findsOneWidget);
      await tester.tap(find.text(_es.commonUndo));
      await tester.pumpAndSettle();
      expect(repo.planned, ['skip p1', 'restore p1']);
      await tester.pump(const Duration(seconds: 8));
      await tester.pumpAndSettle();
    });
  });

  group('historial', () {
    final now = DateTime.now();
    final thisMonth = DateTime(now.year, now.month);
    final lastMonth = DateTime(now.year, now.month - 1);

    testWidgets('navega meses, busca y filtra', (tester) async {
      repo.months = {
        thisMonth: [
          _expense(id: 'a', title: 'Verdulería', paidAt: thisMonth),
          _expense(id: 'b', title: 'Farmacia', paidAt: thisMonth),
        ],
        lastMonth: [_expense(id: 'c', title: 'Gimnasio', paidAt: lastMonth)],
      };
      await pump(
        tester,
        null,
        home: const MovementHistoryScreen(),
        size: const Size(320, 900),
      );
      expect(find.text('Verdulería'), findsOneWidget);
      expect(find.text(_es.expensesHistoryCount(2)), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'verduleria');
      await tester.pumpAndSettle();
      expect(find.text('Farmacia'), findsNothing);
      expect(find.text('Verdulería'), findsOneWidget);

      await tester.tap(find.text(_es.expensesHistoryFilterIncomes));
      await tester.pumpAndSettle();
      expect(find.text(_es.expensesHistoryNoMatches), findsOneWidget);
      await tester.tap(find.text(_es.expensesHistoryClearFilters));
      await tester.pumpAndSettle();
      expect(find.text('Farmacia'), findsOneWidget);

      await tester.tap(find.byTooltip(_es.expensesHistoryPreviousMonth));
      await tester.pumpAndSettle();
      expect(find.text('Gimnasio'), findsOneWidget);
      expect(find.text('Farmacia'), findsNothing);
      expect(repo.monthsAsked, [thisMonth, lastMonth]);
      expect(tester.takeException(), isNull);
    });

    testWidgets('no deja avanzar al futuro', (tester) async {
      await pump(tester, null, home: const MovementHistoryScreen());
      await tester.tap(find.byTooltip(_es.expensesHistoryNextMonth));
      await tester.pumpAndSettle();
      expect(repo.monthsAsked, [thisMonth]);
    });
  });
}
