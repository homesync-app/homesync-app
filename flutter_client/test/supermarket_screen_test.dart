import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homesync_client/features/shopping/domain/models/shopping_model.dart';
import 'package:homesync_client/features/shopping/presentation/providers/shopping_provider.dart';
import 'package:homesync_client/features/shopping/presentation/screens/supermarket_screen.dart';
import 'package:homesync_client/l10n/generated/app_localizations.dart';

class _Shopping extends ShoppingItems {
  _Shopping(this.items);

  final List<ShoppingItemModel> items;

  @override
  Future<List<ShoppingItemModel>> build() async => items;

  Future<bool> toggle(ShoppingItemModel item) async {
    state = AsyncData([
      for (final current in state.requireValue)
        if (current.id == item.id)
          item.copyWith(completed: !item.completed, completedAt: DateTime.now())
        else
          current,
    ]);
    return true;
  }
}

void main() {
  testWidgets('shows quantities and can undo a purchase from this trip',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.reset);
    final startedAt = DateTime.now().subtract(const Duration(minutes: 1));
    final shopping = _Shopping([
      ShoppingItemModel(
        id: 'pending',
        householdId: 'home',
        name: 'Harina integral',
        quantity: '2',
        unit: 'kg',
        note: 'Sin aditivos',
        createdAt: startedAt,
      ),
      ShoppingItemModel(
        id: 'old',
        householdId: 'home',
        name: 'Compra anterior',
        completed: true,
        completedAt: startedAt.subtract(const Duration(days: 1)),
        createdAt: startedAt,
      ),
    ]);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [shoppingItemsProvider.overrideWith(() => shopping)],
        child: MaterialApp(
          locale: const Locale('es'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(1.3)),
            child: child!,
          ),
          home: SupermarketScreen(
            onToggle: shopping.toggle,
            startedAt: startedAt,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('2 kg · Sin aditivos'), findsOneWidget);
    expect(find.text('Compra anterior'), findsNothing);
    await tester.tap(find.byType(CheckboxListTile));
    await tester.pumpAndSettle();

    expect(find.text('No quedan productos por comprar'), findsOneWidget);
    expect(find.text('Comprados en esta visita'), findsOneWidget);
    expect(tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
        isTrue);
    await tester.tap(find.byType(CheckboxListTile));
    await tester.pumpAndSettle();

    expect(find.text('Comprados en esta visita'), findsNothing);
    expect(tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
        isFalse);
    expect(tester.takeException(), isNull);
  });
}
