import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:homesync_client/features/expenses/domain/models/expense_model.dart';
import 'package:homesync_client/features/expenses/presentation/utils/movement_history.dart';
import 'package:homesync_client/l10n/generated/app_localizations.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

/// Exporta los movimientos de un mes a CSV y abre el share sheet del sistema.
/// Separador ';' y decimales con coma (convención del Excel es-AR) + BOM UTF-8
/// para que Excel no rompa las tildes.
class ExpenseCsvExporter {
  static Future<void> exportMonth({
    required DateTime month,
    required List<ExpenseModel> movements,
    required AppLocalizations t,
    required String localeTag,
  }) async {
    final items = [...movements]..sort((a, b) => a.paidAt.compareTo(b.paidAt));

    final amountFormat = NumberFormat('0.##', localeTag);
    final buffer = StringBuffer()
      ..writeln(
        [
          t.csvHeaderDate,
          t.csvHeaderType,
          t.csvHeaderTitle,
          t.csvHeaderCategory,
          t.csvHeaderAmount,
          t.csvHeaderPayer,
          t.csvHeaderSplit,
        ].map(_escape).join(';'),
      );

    for (final item in items) {
      buffer.writeln(
        [
          DateFormat('yyyy-MM-dd').format(item.paidAt),
          _typeLabel(t, item.type),
          movementTitle(t, item),
          movementCategory(t, item),
          amountFormat.format(item.amount),
          item.payerName ?? '',
          _splitLabel(t, item.splitType),
        ].map(_escape).join(';'),
      );
    }

    final monthTag = DateFormat('yyyy-MM').format(month);
    final fileName = 'homesync_finanzas_$monthTag.csv';
    // BOM UTF-8: sin esto Excel (Windows) muestra las tildes rotas.
    final csvContent = '\uFEFF$buffer';
    late final XFile shareFile;
    if (kIsWeb) {
      shareFile = XFile.fromData(
        Uint8List.fromList(utf8.encode(csvContent)),
        name: fileName,
        mimeType: 'text/csv',
      );
    } else {
      final directory = await getTemporaryDirectory();
      final file = File('${directory.path}/$fileName');
      await file.writeAsString(csvContent);
      shareFile = XFile(file.path, mimeType: 'text/csv');
    }

    final rawMonth = DateFormat.yMMMM(localeTag).format(month);
    await SharePlus.instance.share(
      ShareParams(
        files: [shareFile],
        subject: t.exportCsvShareSubject(rawMonth),
      ),
    );
  }

  static String _typeLabel(AppLocalizations t, String transactionType) {
    switch (transactionType) {
      case 'income':
        return t.csvTypeIncome;
      case 'settlement':
        return t.csvTypeSettlement;
      default:
        return t.csvTypeExpense;
    }
  }

  static String _splitLabel(AppLocalizations t, String? splitType) {
    switch ((splitType ?? '').toLowerCase()) {
      case 'equal':
        return t.expensesFormSplitShared;
      case 'fixed':
        return t.expensesFormSplitFixed;
      case 'gift':
        return t.expensesFormSplitGift;
      case 'personal':
        return t.expensesFormSplitPersonal;
      default:
        return '';
    }
  }

  static String _escape(String value) {
    if (value.contains(';') ||
        value.contains('"') ||
        value.contains('\n') ||
        value.contains('\r')) {
      return '"${value.replaceAll('"', '""')}"';
    }
    return value;
  }
}
