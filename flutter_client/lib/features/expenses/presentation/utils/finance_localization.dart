import 'package:homesync_client/features/expenses/presentation/widgets/expense_form_data.dart';
import 'package:homesync_client/l10n/generated/app_localizations.dart';

String localizedFinanceCategoryName(
  AppLocalizations t,
  String? categoryId, {
  String? fallback,
  bool isIncome = false,
}) {
  final normalized = _normalizeFinanceToken(categoryId);
  if (normalized.isEmpty) {
    return fallback ?? t.expensesFormCategoryOtherExpenses;
  }

  if (isIncome || _incomeCategoryIds.contains(normalized)) {
    return localizedIncomeCategoryName(t, normalized);
  }

  final expenseCategoryId = _categoryAliases[normalized] ?? normalized;
  return localizedExpenseCategoryName(t, expenseCategoryId);
}

String localizedFinanceTitle(
  AppLocalizations t, {
  required String title,
  String? titleKey,
  String? category,
  String? transactionType,
}) {
  // Lo que la persona escribió manda: la clave guardada solo cubre un título
  // vacío. Antes, "Supermercado Coto" se mostraba como "Supermercado" y un
  // gasto renombrado seguía apareciendo con el nombre viejo.
  final key = financeTitleKeyFor(title, transactionType: transactionType) ??
      (title.trim().isEmpty ? titleKey : null);

  if (key != null) {
    switch (key) {
      case 'financeTitleSupermarket':
        return t.financeTitleSupermarket;
      case 'financeTitleOnlineShopping':
        return t.financeTitleOnlineShopping;
      case 'financeTitleBalanceSettlement':
        return t.financeTitleBalanceSettlement;
      case 'financeTitlePartnerSettlement':
        return t.financeTitlePartnerSettlement;
      case 'financeTitleSalary':
        return t.financeTitleSalary;
      case 'financeTitleRent':
        return t.financeTitleRent;
      case 'financeTitleBuildingFees':
        return t.financeTitleBuildingFees;
      case 'financeTitleGas':
        return t.financeTitleGas;
      case 'financeTitleElectricity':
        return t.financeTitleElectricity;
      case 'financeTitleWater':
        return t.financeTitleWater;
      case 'financeTitleInternet':
        return t.financeTitleInternet;
      case 'financeTitleNetflix':
        return t.financeTitleNetflix;
      case 'financeTitleMovies':
        return t.financeTitleMovies;
      case 'financeTitleInsurance':
        return t.financeTitleInsurance;
      case 'financeTitlePhone':
        return t.financeTitlePhone;
    }
  }

  final trimmed = title.trim();
  if (trimmed.isEmpty) {
    return localizedFinanceCategoryName(t, category);
  }
  return trimmed;
}

/// Clave traducible de un título, solo si es exactamente uno de los nombres
/// genéricos conocidos. Un título propio devuelve null y se muestra tal cual.
String? financeTitleKeyFor(String? title, {String? transactionType}) {
  if (_normalizeFinanceToken(transactionType) == 'settlement') {
    return 'financeTitleBalanceSettlement';
  }
  return _genericTitleKeys[_normalizeFinanceToken(title)];
}

const _genericTitleKeys = {
  'liquidacion de balance': 'financeTitleBalanceSettlement',
  'liquidacion de saldo': 'financeTitleBalanceSettlement',
  'liquidacion de deuda': 'financeTitleBalanceSettlement',
  'balance settlement': 'financeTitleBalanceSettlement',
  'liquidacion de pareja': 'financeTitlePartnerSettlement',
  'supermercado': 'financeTitleSupermarket',
  'supermarket': 'financeTitleSupermarket',
  'compras del super': 'financeTitleSupermarket',
  'compra del super': 'financeTitleSupermarket',
  'compras del supermercado': 'financeTitleSupermarket',
  'compra del supermercado': 'financeTitleSupermarket',
  'compra de supermercado': 'financeTitleSupermarket',
  'grocery shopping': 'financeTitleSupermarket',
  'compras online': 'financeTitleOnlineShopping',
  'online shopping': 'financeTitleOnlineShopping',
  'mercadolibre': 'financeTitleOnlineShopping',
  'sueldo': 'financeTitleSalary',
  'salario': 'financeTitleSalary',
  'salary': 'financeTitleSalary',
  'alquiler': 'financeTitleRent',
  'alquler': 'financeTitleRent',
  'rent': 'financeTitleRent',
  'expensas': 'financeTitleBuildingFees',
  'building fees': 'financeTitleBuildingFees',
  'gas': 'financeTitleGas',
  'luz': 'financeTitleElectricity',
  'electricidad': 'financeTitleElectricity',
  'electricity': 'financeTitleElectricity',
  'agua': 'financeTitleWater',
  'water': 'financeTitleWater',
  'internet': 'financeTitleInternet',
  'netflix': 'financeTitleNetflix',
  'pelis': 'financeTitleMovies',
  'peliculas': 'financeTitleMovies',
  'movies': 'financeTitleMovies',
  'seguro': 'financeTitleInsurance',
  'srguro': 'financeTitleInsurance',
  'insurance': 'financeTitleInsurance',
  'celu': 'financeTitlePhone',
  'celular': 'financeTitlePhone',
  'phone': 'financeTitlePhone',
};

/// true si [categoryId] es una categoría de finanzas con nombre traducido
/// (gasto o ingreso, incluidos alias viejos como `compras` o `alquiler`).
bool isKnownFinanceCategory(String? categoryId) {
  final normalized = _normalizeFinanceToken(categoryId);
  if (normalized.isEmpty) return false;
  final id = _categoryAliases[normalized] ?? normalized;
  return _labeledFinanceCategoryIds.contains(id);
}

/// Ids que tienen caso propio en `localizedExpenseCategoryName` o
/// `localizedIncomeCategoryName`. Mantener sincronizado con esos switches.
const _labeledFinanceCategoryIds = {
  'supermarket',
  'utilities',
  'rent',
  'restaurants',
  'transport',
  'entertainment',
  'health',
  'finanzas',
  'settlement',
  'mercadolibre',
  'pets',
  'clothing',
  'electronics',
  'education',
  'other',
  'salary',
  'freelance',
  'ventas',
  'bonus',
  'reembolso',
  'gift',
  'investment',
};

const _incomeCategoryIds = {
  'salary',
  'freelance',
  'ventas',
  'bonus',
  'reembolso',
  'gift',
  'investment',
  'income',
};

const _categoryAliases = {
  'groceries': 'supermarket',
  'shopping': 'supermarket',
  'compras': 'supermarket',
  'ropa': 'clothing',
  'mercado libre': 'mercadolibre',
  'servicios': 'utilities',
  'facturas': 'utilities',
  'alquiler': 'rent',
  'restaurante': 'restaurants',
  'restaurant': 'restaurants',
  'transporte': 'transport',
  'ocio': 'entertainment',
  'salud': 'health',
  'finanzas': 'finanzas',
  'savings': 'finanzas',
  'liquidacion': 'settlement',
  'liquidacion de balance': 'settlement',
};

/// Token normalizado para comparar títulos de finanzas (lowercase, sin
/// tildes, espacios colapsados). Lo usa también el detector de suscripciones
/// para agrupar movimientos que se repiten mes a mes.
String normalizeFinanceToken(String? value) => _normalizeFinanceToken(value);

String _normalizeFinanceToken(String? value) {
  final lower = (value ?? '').trim().toLowerCase();
  if (lower.isEmpty) return '';

  return lower
      .replaceAll('á', 'a')
      .replaceAll('à', 'a')
      .replaceAll('ä', 'a')
      .replaceAll('é', 'e')
      .replaceAll('è', 'e')
      .replaceAll('ë', 'e')
      .replaceAll('í', 'i')
      .replaceAll('ï', 'i')
      .replaceAll('ó', 'o')
      .replaceAll('ö', 'o')
      .replaceAll('ú', 'u')
      .replaceAll('ü', 'u')
      .replaceAll('ñ', 'n')
      .replaceAll(RegExp(r'\s+'), ' ');
}
