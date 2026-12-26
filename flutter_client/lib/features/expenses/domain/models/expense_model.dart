import 'package:homesync_client/core/theme/category_mapping.dart';
import 'package:homesync_client/features/expenses/domain/utils/expense_dates.dart';

class ExpenseSplitModel {
  final String userId;
  final double amount;
  final String? email;
  final String? fullName;
  final String? avatarUrl;

  const ExpenseSplitModel({
    required this.userId,
    required this.amount,
    this.email,
    this.fullName,
    this.avatarUrl,
  });

  factory ExpenseSplitModel.fromJson(Map<String, dynamic> map) {
    // Supabase join structure for users
    final userData = map['users'];
    Map<String, dynamic>? userMap;
    if (userData is Map<String, dynamic>) {
      userMap = userData;
    } else if (userData is List && userData.isNotEmpty) {
      userMap = userData.first as Map<String, dynamic>?;
    }

    return ExpenseSplitModel(
      userId: map['user_id'] as String? ?? '',
      amount: (map['amount'] as num?)?.toDouble() ?? 0.0,
      email: userMap?['email'] as String?,
      fullName: userMap?['full_name'] as String?,
      avatarUrl: userMap?['avatar_url'] as String?,
    );
  }

  String get displayName {
    if (fullName != null && fullName!.trim().isNotEmpty) {
      return fullName!.trim().split(' ').first;
    }
    if (email != null && email!.trim().isNotEmpty) {
      return email!.trim().split('@').first;
    }
    return 'Usuario';
  }
}

class ExpenseModel {
  final String id;
  final String title;
  final String? titleKey;
  final double amount;
  final String? category;
  final String householdId;
  final String paidBy;
  final DateTime paidAt;
  final DateTime createdAt;
  final String? payerEmail;
  final String? payerFullName;
  final String? payerAvatarUrl;
  final bool isShared;
  final String? splitType;
  final String? description;
  final String type; // 'expense' or 'income'
  final List<ExpenseSplitModel>? splits;
  final String? receiptPath;

  /// Fondo de gasto al que pertenece (modo convivencia); null = sin fondo.
  final String? poolId;

  /// Quién lo cargó: solo esa persona puede editarlo. Null = todavía no se sabe.
  final String? createdById;

  const ExpenseModel({
    required this.id,
    required this.title,
    this.titleKey,
    required this.amount,
    this.category,
    required this.householdId,
    required this.paidBy,
    required this.paidAt,
    required this.createdAt,
    this.payerEmail,
    this.payerFullName,
    this.payerAvatarUrl,
    this.isShared = true,
    this.type = 'expense',
    this.splitType,
    this.description,
    this.splits,
    this.receiptPath,
    this.poolId,
    this.createdById,
  });

  /// Copia con los campos indicados. Un valor null conserva el actual.
  ExpenseModel copyWith({
    double? amount,
    String? payerEmail,
    String? payerFullName,
    String? payerAvatarUrl,
    List<ExpenseSplitModel>? splits,
  }) {
    return ExpenseModel(
      id: id,
      title: title,
      titleKey: titleKey,
      amount: amount ?? this.amount,
      category: category,
      householdId: householdId,
      paidBy: paidBy,
      paidAt: paidAt,
      createdAt: createdAt,
      payerEmail: payerEmail ?? this.payerEmail,
      payerFullName: payerFullName ?? this.payerFullName,
      payerAvatarUrl: payerAvatarUrl ?? this.payerAvatarUrl,
      isShared: isShared,
      type: type,
      splitType: splitType,
      description: description,
      splits: splits ?? this.splits,
      receiptPath: receiptPath,
      poolId: poolId,
      createdById: createdById,
    );
  }

  factory ExpenseModel.fromJson(Map<String, dynamic> map) {
    // Robustly handle joined user data
    Map<String, dynamic>? payerMap;
    final rawPayer = map['users'] ?? map['payer'];

    if (rawPayer is Map<String, dynamic>) {
      payerMap = rawPayer;
    } else if (rawPayer is List && rawPayer.isNotEmpty) {
      payerMap = rawPayer.first as Map<String, dynamic>?;
    }

    return ExpenseModel(
      id: map['id'] as String? ?? '',
      title: map['title'] as String? ?? 'Movimiento',
      titleKey: map['title_key'] as String?,
      amount: (map['amount'] as num?)?.toDouble() ?? 0.0,
      category: map['category'] as String?,
      householdId: map['household_id'] as String? ?? '',
      paidBy: map['paid_by'] as String? ?? '',
      paidAt: parseExpenseInstant(map['paid_at']) ??
          parseExpenseInstant(map['created_at']) ??
          DateTime.now(),
      createdAt: parseExpenseInstant(map['created_at']) ?? DateTime.now(),
      payerEmail: payerMap?['email'] as String?,
      payerFullName: payerMap?['full_name'] as String?,
      payerAvatarUrl: payerMap?['avatar_url'] as String?,
      isShared: (map['is_shared'] as bool?) ??
          !({'personal', 'gift'}
              .contains((map['split_type'] as String?)?.toLowerCase())),
      type: map['type'] as String? ?? 'expense',
      splitType: map['split_type'] as String?,
      description: map['description'] as String?,
      splits: (map['expense_splits'] as List<dynamic>?)
          ?.map((e) => ExpenseSplitModel.fromJson(e as Map<String, dynamic>))
          .toList(),
      receiptPath: map['receipt_path'] as String?,
      poolId: map['pool_id'] as String?,
      createdById: map['created_by_id'] as String?,
    );
  }

  Map<String, dynamic> toMap() => {
        'id': id,
        'title': title,
        'title_key': titleKey,
        'amount': amount,
        'category': category,
        'household_id': householdId,
        'paid_by': paidBy,
        'paid_at': paidAt.toUtc().toIso8601String(),
        'created_at': createdAt.toUtc().toIso8601String(),
        'is_shared': isShared,
        'type': type,
        'split_type': splitType,
        'description': description,
        'receipt_path': receiptPath,
        'pool_id': poolId,
        'created_by_id': createdById,
      };

  // ── Display helpers ────────────────────────────────────────────────────────

  bool get isIncome => type == 'income';
  bool get isExpense => type == 'expense';
  bool get isSettlement => type == 'settlement';

  /// Primer nombre de quien pagó, o null si no se conoce.
  String? get payerName {
    if (payerFullName != null && payerFullName!.isNotEmpty) {
      return payerFullName!.split(' ').first;
    }
    if (payerEmail != null && payerEmail!.isNotEmpty) {
      return payerEmail!.split('@').first;
    }
    return null;
  }

  String get payerDisplayName => payerName ?? 'Alguien';

  String get formattedAmount => '\$${amount.toStringAsFixed(2)}';

  String get categoryIcon {
    return CategoryMapping.categoryIcons[category] ?? '📦';
  }

  String get categoryLabel {
    return CategoryMapping.categoryNames[category] ?? 'Otros';
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is ExpenseModel && other.id == id;

  @override
  int get hashCode => id.hashCode;

  @override
  String toString() => 'ExpenseModel(id: $id, title: $title, amount: $amount)';
}

/// Represents a member's financial balance within the household
class HouseholdBalanceModel {
  final String userId;
  final String? userEmail;
  final String? userFullName;
  final double balance;
  final String? avatarUrl;

  const HouseholdBalanceModel({
    required this.userId,
    this.userEmail,
    this.userFullName,
    required this.balance,
    this.avatarUrl,
  });

  factory HouseholdBalanceModel.fromJson(Map<String, dynamic> map) {
    return HouseholdBalanceModel(
      userId: map['user_id'] as String? ?? '',
      userEmail: map['user_email'] as String?,
      userFullName: map['user_full_name'] as String?,
      balance: (map['balance'] as num?)?.toDouble() ?? 0.0,
      avatarUrl: map['avatar_url'] as String?,
    );
  }

  String get displayName {
    if (userFullName != null && userFullName!.isNotEmpty) {
      return userFullName!.split(' ').first;
    }
    if (userEmail != null && userEmail!.isNotEmpty) {
      return userEmail!.split('@').first;
    }
    return 'Miembro';
  }

  bool get isSettled => balance.abs() < 0.01;
  bool get isCreditor => balance > 0.01;
  bool get isDebtor => balance < -0.01;

  String get statusLabel {
    if (isSettled) return 'Al día ✓';
    if (isCreditor) return 'Aportó de más';
    return 'Debe aportar';
  }
}
