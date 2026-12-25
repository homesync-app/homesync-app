import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:homesync_client/core/theme/app_theme_extension.dart';
import 'package:homesync_client/features/notifications/presentation/providers/notifications_provider.dart';
import 'package:homesync_client/features/notifications/presentation/screens/notifications_screen.dart';
import 'package:homesync_client/l10n/generated/app_localizations.dart';

/// Acceso fijo a la bandeja, igual en todos los modos. El punto avisa que hay
/// algo sin leer.
class NotificationBell extends ConsumerWidget {
  const NotificationBell({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = context.theme;
    final t = AppLocalizations.of(context);
    final unread = ref.watch(unreadNotificationsProvider).value ?? 0;

    return IconButton(
      tooltip: unread > 0
          ? t.notificationsUnreadLabel(unread)
          : t.notificationsTitle,
      onPressed: () => Navigator.push(
        context,
        MaterialPageRoute<void>(builder: (_) => const NotificationsScreen()),
      ),
      icon: Badge(
        isLabelVisible: unread > 0,
        smallSize: 8,
        backgroundColor: theme.primary,
        child: Icon(
          Icons.notifications_none_rounded,
          color: theme.textSecondary,
        ),
      ),
    );
  }
}
