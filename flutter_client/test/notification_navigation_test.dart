import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homesync_client/core/providers/core_providers.dart';
import 'package:homesync_client/core/providers/parent_mode_provider.dart';
import 'package:homesync_client/core/providers/theme_provider.dart';
import 'package:homesync_client/core/theme/app_theme.dart';
import 'package:homesync_client/features/dashboard/presentation/main_navigation.dart';
import 'package:homesync_client/features/dashboard/presentation/widgets/notification_bell.dart';
import 'package:homesync_client/features/household/domain/models/household_model.dart';
import 'package:homesync_client/features/household/domain/models/member.dart';
import 'package:homesync_client/features/household/presentation/providers/household_providers.dart';
import 'package:homesync_client/features/notifications/domain/entities/app_notification.dart';
import 'package:homesync_client/features/notifications/domain/repositories/notification_repository.dart';
import 'package:homesync_client/features/notifications/presentation/providers/notifications_provider.dart';
import 'package:homesync_client/features/notifications/presentation/screens/notifications_screen.dart';
import 'package:homesync_client/features/notifications/presentation/utils/notification_navigation.dart';
import 'package:homesync_client/l10n/generated/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Notifications implements NotificationRepository {
  final String type;
  final List<String> read = [];

  _Notifications(this.type);

  @override
  Future<List<AppNotification>> getNotifications({
    int limit = 20,
    int offset = 0,
  }) async =>
      [
        AppNotification(
          id: 'n1',
          title: 'Aviso',
          body: 'Detalle',
          type: type,
          createdAt: DateTime(2026, 12, 20),
          isRead: false,
        ),
      ];

  @override
  Future<void> markAsRead(String notificationId) async =>
      read.add(notificationId);

  @override
  Future<void> markAllAsRead() async {}
}

void main() {
  test('each type opens the tab where it is solved', () {
    expect(mainTabForNotification('task_assigned'), MainTab.tasks);
    expect(mainTabForNotification('task_pending_approval'), MainTab.tasks);
    expect(mainTabForNotification('expense_added'), MainTab.expenses);
    expect(mainTabForNotification('planned_payment_due'), MainTab.expenses);
    expect(mainTabForNotification('settlement_reminder'), MainTab.home);
    expect(mainTabForNotification('partner_invite_reminder'), MainTab.home);
    expect(mainTabForNotification('love_note'), MainTab.home);
    expect(mainTabForNotification('something_new'), isNull);
    expect(mainTabForNotification(null), isNull);
  });

  Future<(_Notifications, ProviderContainer)> openInbox(
    WidgetTester tester, {
    required String type,
    MemberModel? member,
    int unread = 1,
  }) async {
    final repository = _Notifications(type);
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(preferences),
          notificationRepositoryProvider.overrideWithValue(repository),
          unreadNotificationsProvider.overrideWith((ref) async => unread),
          currentMemberProvider.overrideWithValue(member),
          currentHouseholdProvider.overrideWith(
            (ref) async => const HouseholdModel(
              id: 'home',
              name: 'Casa',
              householdType: 'family',
            ),
          ),
        ],
        child: MaterialApp(
          locale: const Locale('es'),
          theme: AppTheme.lightTheme(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const Scaffold(body: Center(child: NotificationBell())),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(
      tester.element(find.byType(NotificationBell)),
    );
    await container.read(currentHouseholdProvider.future);
    await tester.tap(find.byType(NotificationBell));
    await tester.pumpAndSettle();
    expect(find.byType(NotificationsScreen), findsOneWidget);
    return (repository, container);
  }

  test('the unread dot reads the same list as the inbox', () async {
    final container = ProviderContainer(
      overrides: [
        currentUserIdProvider.overrideWithValue('u1'),
        notificationRepositoryProvider
            .overrideWithValue(_Notifications('expense_added')),
      ],
    );
    addTearDown(container.dispose);
    final subscription =
        container.listen(unreadNotificationsProvider, (_, __) {});
    addTearDown(subscription.close);
    expect(await container.read(unreadNotificationsProvider.future), 1);
  });

  testWidgets('tapping a row marks it as read and goes to its tab',
      (tester) async {
    final (repository, container) =
        await openInbox(tester, type: 'expense_added');
    await tester.tap(find.text('Aviso'));
    await tester.pumpAndSettle();

    expect(repository.read, ['n1']);
    expect(find.byType(NotificationsScreen), findsNothing);
    expect(
      container.read(bottomNavIndexProvider),
      indexForMainTab(
        container.read(householdCapabilitiesProvider),
        MainTab.expenses,
      ),
    );
  });

  testWidgets('a child without Finances stays in the inbox', (tester) async {
    final (repository, container) = await openInbox(
      tester,
      type: 'expense_added',
      member: MemberModel(
        id: 'm1',
        userId: 'kid',
        householdId: 'home',
        role: 'member',
        joinedAt: DateTime(2026, 1, 1),
        fullName: 'Mili',
        type: MemberType.child,
      ),
    );
    await tester.tap(find.text('Aviso'));
    await tester.pumpAndSettle();

    expect(repository.read, ['n1']);
    expect(find.byType(NotificationsScreen), findsOneWidget);
    expect(container.read(bottomNavIndexProvider), 0);
  });

  testWidgets('the bell announces unread items', (tester) async {
    await openInbox(tester, type: 'system', unread: 3);
    Navigator.of(tester.element(find.byType(NotificationsScreen))).pop();
    await tester.pumpAndSettle();
    expect(find.byTooltip('Notificaciones, 3 sin leer'), findsOneWidget);
  });
}
