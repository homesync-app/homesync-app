import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:homesync_client/core/errors/failures.dart';
import 'package:homesync_client/core/providers/core_providers.dart';
import 'package:homesync_client/core/providers/parent_mode_provider.dart';
import 'package:homesync_client/core/providers/supabase_provider.dart';
import 'package:homesync_client/features/household/data/repositories/supabase_household_repository.dart';
import 'package:homesync_client/features/household/domain/models/household_model.dart';
import 'package:homesync_client/features/household/domain/repositories/household_repository.dart';
import 'package:homesync_client/features/household/presentation/widgets/join_household_dialog.dart';
import 'package:homesync_client/features/settings/presentation/screens/household_settings_screen.dart';
import 'package:homesync_client/l10n/generated/app_localizations.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _Households implements HouseholdRepository {
  _Households({this.alone = false});

  final bool alone;
  String name = 'Sofi & Mati';

  @override
  Future<Either<Failure, HouseholdModel?>> getHousehold(
      String householdId) async {
    return Right(
        HouseholdModel(id: householdId, name: name, householdType: 'couple'));
  }

  @override
  Future<Either<Failure, List<Map<String, dynamic>>>> getHouseholdMembersRaw({
    String? householdId,
    String? viewerUserId,
  }) async {
    expect(householdId, 'home');
    expect(viewerUserId, 'mati');
    return Right([
      if (!alone)
        {
          'user_id': 'sofi',
          'role': 'owner',
          'users': {'full_name': 'Sofi'}
        },
      {
        'user_id': 'mati',
        'role': 'member',
        'users': {'full_name': 'Mati'}
      },
    ]);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets('loads and refreshes household while invitation is pending',
      (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final repo = _Households();
    final invitation = Completer<void>();
    var invitationReads = 0;
    final client = (await tester.runAsync(() async {
      return SupabaseClient(
        'https://example.test',
        'test-key',
        accessToken: () async => 'test-token',
        httpClient: MockClient((request) {
          expect(request.url.path, '/rest/v1/household_invitations');
          invitationReads++;
          return invitation.future.then(
            (_) => http.Response('[]', 200, request: request),
          );
        }),
      );
    }))!;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          currentUserIdProvider.overrideWithValue('mati'),
          currentMemberProvider.overrideWithValue(null),
          householdIdProvider.overrideWith((ref) async => 'home'),
          householdRepositoryProvider.overrideWithValue(repo),
          supabaseClientProvider.overrideWithValue(client),
        ],
        child: MaterialApp(
          locale: const Locale('es'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const HouseholdSettingsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(invitationReads, 1);
    expect(find.text('Sofi & Mati'), findsOneWidget);
    expect(find.text('Sofi'), findsOneWidget);
    expect(find.text('Mati'), findsOneWidget);
    expect(find.text('Tengo un código'), findsNothing);

    repo.name = 'Nuevo nombre';
    await tester.pump(const Duration(seconds: 8));
    await tester.pumpAndSettle();
    expect(find.text('Nuevo nombre'), findsOneWidget);
    expect(invitationReads, 1);

    invitation.complete();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(client.dispose);
  });

  testWidgets('someone alone in their household can use a received code',
      (tester) async {
    final client = (await tester.runAsync(() async {
      return SupabaseClient(
        'https://example.test',
        'test-key',
        accessToken: () async => 'test-token',
        httpClient: MockClient(
          (request) async => http.Response('[]', 200, request: request),
        ),
      );
    }))!;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          currentUserIdProvider.overrideWithValue('mati'),
          currentMemberProvider.overrideWithValue(null),
          householdIdProvider.overrideWith((ref) async => 'home'),
          householdRepositoryProvider
              .overrideWithValue(_Households(alone: true)),
          supabaseClientProvider.overrideWithValue(client),
        ],
        child: MaterialApp(
          locale: const Locale('es'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const HouseholdSettingsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tengo un código'));
    await tester.pumpAndSettle();
    expect(find.byType(JoinHouseholdDialog), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(client.dispose);
  });
}
