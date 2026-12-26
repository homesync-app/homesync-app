import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:homesync_client/core/providers/rpc_providers.dart';
import 'package:homesync_client/core/services/logger_service.dart';
import 'package:homesync_client/features/expenses/presentation/providers/expense_provider.dart';
import 'package:homesync_client/l10n/generated/app_localizations.dart';
import 'package:homesync_client/shared/widgets/app_snack_bar.dart';

/// Borra un movimiento y avisa cómo salió.
///
/// [context] tiene que sobrevivir a la hoja que lo pide (usar el del
/// navegador raíz): el aviso llega cuando la hoja ya se cerró.
Future<void> deleteExpenseWithFeedback(
  BuildContext context,
  String expenseId, {
  String? successMessage,
}) async {
  final t = AppLocalizations.of(context);
  final container = ProviderScope.containerOf(context, listen: false);
  // El controlador se descarta solo si nadie lo mira: lo sostenemos hasta que
  // el servidor conteste, para poder restaurar la lista si falla.
  final keepAlive = container.listen(expenseControllerProvider, (_, __) {});
  try {
    await container
        .read(expenseControllerProvider.notifier)
        .deleteExpense(expenseId);
    if (!context.mounted) return;
    AppSnackBar.show(
      context,
      message: successMessage ?? t.expensesDeletedSnack,
      type: AppSnackBarType.success,
    );
  } catch (error, stackTrace) {
    log.w('Delete expense failed', error: error, stackTrace: stackTrace);
    unawaited(
      container.read(adminRpcServiceProvider).logApplicationError(
        message: 'Delete expense failed: $error',
        stackTrace: stackTrace.toString(),
        level: 'error',
        context: {
          'source': 'expense_actions',
          'operation': 'delete_expense',
          'expense_id': expenseId,
        },
      ),
    );
    if (!context.mounted) return;
    AppSnackBar.show(
      context,
      message: t.expensesDeleteError,
      type: AppSnackBarType.error,
    );
  } finally {
    keepAlive.close();
  }
}
