import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homesync_client/core/errors/failures.dart';
import 'package:homesync_client/core/theme/app_theme.dart';
import 'package:homesync_client/features/household/presentation/widgets/join_household_dialog.dart';
import 'package:homesync_client/l10n/generated/app_localizations.dart';

/// Unirse a otro hogar borra el propio si no queda nadie: estos tests fijan que
/// nunca pase sin que la persona lo acepte.
void main() {
  late AppLocalizations t;
  late List<String> joinedWith;
  bool? dialogResult;

  setUp(() {
    joinedWith = [];
    dialogResult = null;
  });

  Future<void> open(
    WidgetTester tester, {
    required Future<HouseholdBeingLeft?> Function() current,
    Failure? rejection,
    Locale locale = const Locale('es'),
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        locale: locale,
        theme: AppTheme.lightTheme(),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (context) {
            t = AppLocalizations.of(context);
            return Scaffold(
              body: TextButton(
                onPressed: () async {
                  dialogResult = await showDialog<bool>(
                    context: context,
                    builder: (_) => JoinHouseholdDialog(
                      loadCurrentHousehold: current,
                      onJoin: (code) async {
                        joinedWith.add(code);
                        return rejection;
                      },
                    ),
                  );
                },
                child: const Text('open'),
              ),
            );
          },
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  Future<void> submit(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(TextField), text);
    await tester.tap(find.text(t.settingsHouseholdJoinDialogConfirm));
    await tester.pumpAndSettle();
  }

  testWidgets('alone: warns that the household is deleted and can be cancelled',
      (tester) async {
    await open(
      tester,
      current: () async =>
          const HouseholdBeingLeft(name: 'Casa Azul', memberCount: 1),
    );
    await submit(tester, 'ab12cd');

    expect(find.text(t.joinHouseholdLeaveAloneTitle), findsOneWidget);
    expect(
      find.text(t.joinHouseholdLeaveAloneBody('Casa Azul')),
      findsOneWidget,
    );
    expect(joinedWith, isEmpty);

    await tester.tap(find.text(t.commonCancel).last);
    await tester.pumpAndSettle();
    expect(joinedWith, isEmpty);
    expect(find.byType(JoinHouseholdDialog), findsOneWidget);

    await tester.tap(find.text(t.settingsHouseholdJoinDialogConfirm));
    await tester.pumpAndSettle();
    await tester.tap(find.text(t.joinHouseholdLeaveAloneConfirm));
    await tester.pumpAndSettle();
    expect(joinedWith, ['AB12CD']);
    expect(dialogResult, isTrue);
  });

  testWidgets('with others: says what stays behind, without a deletion warning',
      (tester) async {
    await open(
      tester,
      current: () async =>
          const HouseholdBeingLeft(name: 'Casa Azul', memberCount: 3),
    );
    await submit(tester, 'AB12CD');
    expect(
      find.text(t.joinHouseholdLeaveSharedBody('Casa Azul')),
      findsOneWidget,
    );
    expect(find.text(t.joinHouseholdLeaveAloneConfirm), findsNothing);
  });

  testWidgets('lookup failure still warns about the possible deletion',
      (tester) async {
    await open(tester, current: () async => throw Exception('offline'));
    await submit(tester, 'AB12CD');
    expect(find.text(t.joinHouseholdLeaveUnknownBody), findsOneWidget);
    expect(joinedWith, isEmpty);
  });

  testWidgets('no current household: joins without asking', (tester) async {
    await open(tester, current: () async => null);
    await submit(tester, 'AB12CD');
    expect(joinedWith, ['AB12CD']);
    expect(dialogResult, isTrue);
  });

  testWidgets('accepts the whole WhatsApp message', (tester) async {
    await open(tester, current: () async => null);
    await submit(
      tester,
      '¡Hola!\n\n1. Bajate HomeSync: https://play.google.com/store/apps/'
      'details?id=com.blas.homesync&referrer=utm_source%3Dinvite%26'
      'utm_content%3DQW34ER\n2. Tocá “Tengo un código” y poné: *QW34ER*',
    );
    expect(joinedWith, ['QW34ER']);
  });

  testWidgets('explains the rejection in the app language', (tester) async {
    await open(
      tester,
      current: () async => null,
      rejection: const JoinHouseholdFailure(
        'El código no es válido o ya se usó',
        reason: 'invalid_code',
      ),
      locale: const Locale('en'),
    );
    await submit(tester, 'AB12CD');
    expect(find.text(t.joinHouseholdInvalidCode), findsOneWidget);
    expect(find.textContaining('válido'), findsNothing);
    expect(dialogResult, isNull);
  });

  testWidgets('fits a 320 dp phone with large text', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await open(
      tester,
      current: () async =>
          const HouseholdBeingLeft(name: 'Casa Azul', memberCount: 1),
    );
    await submit(tester, 'AB12CD');
    expect(tester.takeException(), isNull);
  });
}
