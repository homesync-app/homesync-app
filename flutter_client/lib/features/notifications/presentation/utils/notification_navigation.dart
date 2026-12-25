import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:homesync_client/core/providers/core_providers.dart';
import 'package:homesync_client/core/providers/parent_mode_provider.dart';
import 'package:homesync_client/features/dashboard/presentation/main_navigation.dart';
import 'package:homesync_client/features/household/presentation/providers/household_providers.dart';

/// La pestaña donde se resuelve cada tipo de notificación, o null si no hay un
/// lugar mejor que la bandeja.
MainTab? mainTabForNotification(String? type) => switch (type) {
      'task_assigned' ||
      'task_completed' ||
      'task_pending_approval' ||
      'task_approved' ||
      'task_rejected' =>
        MainTab.tasks,
      'expense_added' ||
      'planned_payment_upcoming' ||
      'planned_payment_due' =>
        MainTab.expenses,
      // El saldo se equilibra desde la tarjeta de Inicio.
      'settlement_reminder' ||
      'love_note' ||
      'partner_invite_reminder' ||
      'weekly_summary_ready' =>
        MainTab.home,
      _ => null,
    };

/// Lleva a la pestaña de la notificación. Devuelve false si no hay destino o
/// si esa persona no lo ve (un menor sin acceso a Finanzas, por ejemplo).
bool goToNotificationTab(BuildContext context, WidgetRef ref, String? type) {
  final tab = mainTabForNotification(type);
  if (tab == null) return false;
  final index = indexForMainTab(
    ref.read(householdCapabilitiesProvider),
    tab,
    currentMember: ref.read(currentMemberProvider),
  );
  if (index < 0) return false;
  ref.read(bottomNavIndexProvider.notifier).setIndex(index);
  Navigator.of(context).popUntil((route) => route.isFirst);
  return true;
}
