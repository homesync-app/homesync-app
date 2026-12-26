import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:homesync_client/core/providers/core_providers.dart';
import 'package:homesync_client/core/providers/currency_provider.dart';
import 'package:homesync_client/core/services/logger_service.dart';
import 'package:homesync_client/core/theme/app_colors.dart';
import 'package:homesync_client/core/theme/app_design_tokens.dart';
import 'package:homesync_client/core/theme/app_spacing.dart';
import 'package:homesync_client/core/theme/app_theme_extension.dart';
import 'package:homesync_client/core/theme/category_mapping.dart';
import 'package:homesync_client/core/utils/amount_input.dart';
import 'package:homesync_client/features/expenses/domain/models/expense_template_model.dart';
import 'package:homesync_client/features/expenses/presentation/providers/expense_provider.dart';
import 'package:homesync_client/features/expenses/presentation/utils/finance_localization.dart';
import 'package:homesync_client/features/household/domain/models/member.dart';
import 'package:homesync_client/features/household/presentation/providers/household_providers.dart';
import 'package:homesync_client/l10n/generated/app_localizations.dart';
import 'package:homesync_client/shared/widgets/app_sheet.dart';
import 'package:homesync_client/shared/widgets/app_state_views.dart';
import 'package:homesync_client/shared/widgets/user_avatar.dart';
import 'package:uuid/uuid.dart';

import 'expense_category_matcher.dart';
import 'expense_form_data.dart';

class RecurringExpenseFormSheet extends ConsumerStatefulWidget {
  final ExpenseTemplateModel? template;
  final String initialType;

  /// Prefill para ALTA (sin [template]): usado por la sugerencia de
  /// suscripciones para precargar el gasto detectado sin entrar en modo
  /// edición (con [template] el sheet edita esa plantilla existente).
  final String? initialTitle;
  final double? initialAmount;
  final String? initialCategory;
  final int? initialDayOfMonth;

  const RecurringExpenseFormSheet({
    super.key,
    this.template,
    this.initialType = 'expense',
    this.initialTitle,
    this.initialAmount,
    this.initialCategory,
    this.initialDayOfMonth,
  });

  @override
  ConsumerState<RecurringExpenseFormSheet> createState() =>
      _RecurringExpenseFormSheetState();

  static Future<void> show(
    BuildContext context, {
    ExpenseTemplateModel? template,
    String initialType = 'expense',
    String? initialTitle,
    double? initialAmount,
    String? initialCategory,
    int? initialDayOfMonth,
  }) {
    return AppSheet.show(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => Align(
        alignment: Alignment.bottomCenter,
        child: FractionallySizedBox(
          heightFactor: 0.92,
          child: RecurringExpenseFormSheet(
            template: template,
            initialType: initialType,
            initialTitle: initialTitle,
            initialAmount: initialAmount,
            initialCategory: initialCategory,
            initialDayOfMonth: initialDayOfMonth,
          ),
        ),
      ),
    );
  }
}

class _RecurringExpenseFormSheetState
    extends ConsumerState<RecurringExpenseFormSheet> {
  final _formKey = GlobalKey<FormState>();
  final _amountController = TextEditingController();
  final _titleController = TextEditingController();

  int _dayOfMonth = DateTime.now().day;
  String _category = 'utilities';
  // La persona eligió la categoría: el título ya no la cambia.
  bool _categoryPicked = false;
  String _splitType = 'equal';
  String _payerDefault = '';
  bool _isLoading = false;
  late String _type;

  final List<Map<String, dynamic>> _expenseCategories =
      buildExpenseCategories();

  late final List<Map<String, dynamic>> _incomeCategories;

  List<Map<String, dynamic>> get _currentCategories =>
      _type == 'income' ? _incomeCategories : _expenseCategories;

  @override
  void initState() {
    super.initState();
    _incomeCategories = buildIncomeCategories();
    final template = widget.template;
    if (template != null) {
      _titleController.text = template.title;
      _amountController.text = _amountFormat.format(template.defaultAmount);
      _dayOfMonth = template.dayOfMonth;
      _category = template.category;
      _splitType = template.splitType;
      _payerDefault = template.payerDefault;
      _type = template.type;
    } else {
      _type = widget.initialType;
      if (widget.initialTitle != null) {
        _titleController.text = widget.initialTitle!;
      }
      if (widget.initialAmount != null) {
        _amountController.text = _amountFormat.format(widget.initialAmount!);
      }
      if (widget.initialCategory != null) {
        _category = widget.initialCategory!;
        _categoryPicked = true;
      }
      if (widget.initialDayOfMonth != null) {
        _dayOfMonth = widget.initialDayOfMonth!.clamp(1, 28);
      }
    }
    _titleController.addListener(_onTitleChanged);
    _initializeDefaultPayer();
  }

  @override
  void dispose() {
    _titleController.removeListener(_onTitleChanged);
    _amountController.dispose();
    _titleController.dispose();
    super.dispose();
  }

  void _onTitleChanged() {
    if (widget.template != null || _categoryPicked) return;
    if (_type == 'income') return; // no inferir categoría para ingresos
    final inferredCategory =
        inferExpenseCategoryIdFromText(_titleController.text);
    if (inferredCategory == null) return;
    if (_category == inferredCategory) return;
    if (_expenseCategories
        .any((category) => category['id'] == inferredCategory)) {
      setState(() => _category = inferredCategory);
    }
  }

  AmountInputFormat get _amountFormat => ref.read(currencyProvider).inputFormat;

  double? _parseAmount(String raw) {
    if (raw.trim().isEmpty) return null;
    return _amountFormat.parse(raw);
  }

  Future<void> _initializeDefaultPayer() async {
    try {
      final members = await ref.read(householdMembersProvider.future);
      if (!mounted || members.isEmpty || _payerDefault.isNotEmpty) return;
      final currentUserId = ref.read(currentUserIdProvider);
      final payer = members.firstWhere(
        (m) => m.userId == currentUserId,
        orElse: () => members.first,
      );
      setState(() => _payerDefault = payer.userId);
    } catch (error, stackTrace) {
      log.w(
        'RecurringExpenseFormSheet could not initialize default payer',
        error: error,
        stackTrace: stackTrace,
      );
      // If members are not available yet, the selector will show loading/error.
    }
  }

  DateTime _calculateNextExecutionDate(int day) {
    final now = DateTime.now();
    if (day >= now.day) {
      final daysInMonth = DateTime(now.year, now.month + 1, 0).day;
      return DateTime(
        now.year,
        now.month,
        day > daysInMonth ? daysInMonth : day,
      );
    }

    final daysInNextMonth = DateTime(now.year, now.month + 2, 0).day;
    return DateTime(
      now.year,
      now.month + 1,
      day > daysInNextMonth ? daysInNextMonth : day,
    );
  }

  Future<void> _save() async {
    final isValid = _formKey.currentState?.validate() ?? false;
    if (!isValid) return;

    final title = _titleController.text.trim();
    final parsedAmount = _parseAmount(_amountController.text);

    if (title.isEmpty || parsedAmount == null || parsedAmount <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            AppLocalizations.of(context).recurringExpenseValidationTitleAmount,
          ),
        ),
      );
      return;
    }

    if (_splitType != 'personal' && _payerDefault.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            AppLocalizations.of(context).recurringExpenseValidationPayer,
          ),
        ),
      );
      return;
    }

    final householdId = await ref.read(householdIdProvider.future);
    if (householdId == null) return;

    setState(() => _isLoading = true);
    try {
      final currentUserId = ref.read(currentUserIdProvider);
      final template = ExpenseTemplateModel(
        id: widget.template?.id ?? const Uuid().v4(),
        householdId: householdId,
        title: title,
        titleKey: financeTitleKeyFor(title, transactionType: _type),
        defaultAmount: parsedAmount,
        category: _category,
        frequency: widget.template?.frequency ?? 'monthly',
        dayOfMonth: _dayOfMonth,
        splitType: _splitType,
        // Un fijo personal es de quien lo creó; editarlo no lo cambia de dueño.
        payerDefault: _splitType == 'personal'
            ? (widget.template?.splitType == 'personal'
                ? _payerDefault
                : currentUserId ?? _payerDefault)
            : _payerDefault,
        isActive: true,
        type: _type,
        // Sin esto, editar un aporte automático lo desvinculaba de su meta.
        goalId: widget.template?.goalId,
        nextExecutionDate: _calculateNextExecutionDate(_dayOfMonth),
      );

      await ref
          .read(expenseTemplateControllerProvider.notifier)
          .saveTemplate(template);
      if (mounted) Navigator.pop(context);
    } catch (error, stackTrace) {
      log.e(
        'RecurringExpenseFormSheet failed to save recurring item',
        error: error,
        stackTrace: stackTrace,
      );
      if (mounted) {
        final t = AppLocalizations.of(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(t.recurringExpenseSaveError)),
        );
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _delete() async {
    final template = widget.template;
    if (template == null) return;

    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(AppLocalizations.of(context).recurringExpenseDeleteTitle),
        content: Text(AppLocalizations.of(context).recurringExpenseDeleteBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(AppLocalizations.of(context).commonCancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            style: TextButton.styleFrom(foregroundColor: AppColors.error),
            child: Text(AppLocalizations.of(context).commonDelete),
          ),
        ],
      ),
    );

    if (confirm != true) return;

    await ref
        .read(expenseTemplateControllerProvider.notifier)
        .deleteTemplate(template.id);
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final membersAsync = ref.watch(householdMembersProvider);
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final t = AppLocalizations.of(context);

    return Container(
      decoration: BoxDecoration(
        color: context.theme.background,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(36)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.06),
            blurRadius: 28,
            offset: const Offset(0, -8),
          ),
        ],
      ),
      child: membersAsync.when(
        loading: () => const SizedBox(
          height: 220,
          child: Center(child: AppLoader()),
        ),
        error: (error, stackTrace) => SizedBox(
          height: 220,
          child: AppErrorState(
            message: t.recurringExpenseMembersLoadError,
            onRetry: () => ref.invalidate(householdMembersProvider),
          ),
        ),
        data: (members) {
          return Column(
            children: [
              Expanded(
                child: SingleChildScrollView(
                  padding: EdgeInsets.fromLTRB(24, 12, 24, 28 + bottomInset),
                  child: Form(
                    key: _formKey,
                    autovalidateMode: AutovalidateMode.onUserInteraction,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Center(
                          child: Container(
                            width: 56,
                            height: 6,
                            decoration: BoxDecoration(
                              color: AppColors.divider.withValues(alpha: 0.85),
                              borderRadius: BorderRadius.circular(99),
                            ),
                          ),
                        ),
                        const SizedBox(height: 18),
                        _buildHeader(),
                        const SizedBox(height: 28),
                        _buildSectionIntro(
                          eyebrow: t.recurringExpenseDetailEyebrow,
                          title: t.recurringExpenseDetailTitle,
                          subtitle: t.recurringExpenseDetailSubtitle,
                        ),
                        const SizedBox(height: 16),
                        _buildTitleField(),
                        const SizedBox(height: 16),
                        _buildAmountField(),
                        const SizedBox(height: 28),
                        _buildSectionIntro(
                          eyebrow: t.recurringExpenseCalendarEyebrow,
                          title: t.recurringExpenseCalendarTitle,
                          subtitle: t.recurringExpenseCalendarSubtitle,
                        ),
                        const SizedBox(height: 16),
                        _buildDaySelector(),
                        const SizedBox(height: 28),
                        _buildSectionIntro(
                          eyebrow: t.recurringExpenseCategoryEyebrow,
                          title: t.recurringExpenseCategoryTitle,
                          subtitle: t.recurringExpenseCategorySubtitle,
                        ),
                        const SizedBox(height: 16),
                        _buildCategorySelector(),
                        const SizedBox(height: 28),
                        _buildSectionIntro(
                          eyebrow: t.recurringExpenseSplitEyebrow,
                          title: t.recurringExpenseSplitTitle,
                          subtitle: t.recurringExpenseSplitSubtitle,
                        ),
                        const SizedBox(height: 16),
                        _buildSplitTypeSelector(),
                        if (_splitType != 'personal') ...[
                          const SizedBox(height: 28),
                          _buildSectionIntro(
                            eyebrow: t.recurringExpensePayerEyebrow,
                            title: t.recurringExpensePayerTitle,
                            subtitle: t.recurringExpensePayerSubtitle,
                          ),
                          const SizedBox(height: 16),
                          _buildPayerSelector(members),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
              _buildBottomActions(bottomInset),
            ],
          );
        },
      ),
    );
  }

  Widget _buildHeader() {
    final t = AppLocalizations.of(context);
    final isIncome = _type == 'income';
    final accentColor = isIncome ? AppColors.success : AppColors.primary;
    final isEditing = widget.template != null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 84,
              height: 84,
              decoration: BoxDecoration(
                color: accentColor.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(AppRadii.xxl),
                border: Border.all(
                  color: accentColor.withValues(alpha: 0.14),
                ),
              ),
              child: Icon(
                isIncome ? Icons.savings_rounded : Icons.autorenew_rounded,
                color: accentColor,
                size: 40,
              ),
            ),
            const SizedBox(width: 18),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    isEditing
                        ? (isIncome
                            ? t.recurringExpenseHeaderEditIncome
                            : t.recurringExpenseHeaderEditSubscription)
                        : (isIncome
                            ? t.recurringExpenseHeaderNewIncome
                            : t.recurringExpenseHeaderNewSubscription),
                    style: AppTypography.heroAmount.copyWith(
                      fontSize: 28,
                      color: context.theme.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    isEditing
                        ? t.recurringExpenseHeaderEditSubtitle
                        : (isIncome
                            ? t.recurringExpenseHeaderNewIncomeSubtitle
                            : t.recurringExpenseHeaderNewSubscriptionSubtitle),
                    style: AppTypography.body.copyWith(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w600,
                      height: 1.45,
                      color: context.theme.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            IconButton(
              tooltip: t.commonClose,
              icon: Icon(
                Icons.close_rounded,
                color: context.theme.textSecondary,
                size: 24,
              ),
              onPressed: () => Navigator.pop(context),
            ),
          ],
        ),
        if (!isEditing) ...[
          const SizedBox(height: 18),
          _buildTypeToggle(),
        ],
        if (isEditing) ...[
          const SizedBox(height: 18),
          OutlinedButton.icon(
            onPressed: _delete,
            icon: const Icon(Icons.delete_outline_rounded, size: 18),
            label: Text(
              isIncome
                  ? t.recurringExpenseDeleteIncome
                  : t.recurringExpenseDeleteSubscription,
            ),
            style: OutlinedButton.styleFrom(
              foregroundColor: AppColors.error,
              side: BorderSide(color: AppColors.error.withValues(alpha: 0.22)),
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppRadii.lg),
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildTypeToggle() {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.divider.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(AppRadii.md),
      ),
      padding: const EdgeInsets.all(AppSpacing.xxs),
      child: Row(
        children: [
          _buildTypeOption(
            'expense',
            Icons.trending_down_rounded,
            AppLocalizations.of(context).expensesFormTypeExpense,
          ),
          _buildTypeOption(
            'income',
            Icons.trending_up_rounded,
            AppLocalizations.of(context).expensesFormTypeIncome,
          ),
        ],
      ),
    );
  }

  Widget _buildTypeOption(String type, IconData icon, String label) {
    final isSelected = _type == type;
    final color = type == 'income' ? AppColors.success : AppColors.primary;
    return Expanded(
      child: GestureDetector(
        onTap: () => setState(() {
          _type = type;
          // Resetear categoría al cambiar tipo si la actual no existe en la nueva lista
          final available =
              type == 'income' ? _incomeCategories : _expenseCategories;
          if (!available.any((c) => c['id'] == _category)) {
            _category = available.first['id'] as String;
            _categoryPicked = false;
          }
        }),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            color:
                isSelected ? color.withValues(alpha: 0.12) : Colors.transparent,
            borderRadius: BorderRadius.circular(AppRadii.sm),
            border: isSelected
                ? Border.all(color: color.withValues(alpha: 0.35))
                : null,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 16,
                color: isSelected ? color : AppColors.textMuted,
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
                  color: isSelected ? color : AppColors.textMuted,
                  fontSize: 14,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSectionIntro({
    required String eyebrow,
    required String title,
    required String subtitle,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          eyebrow,
          style: AppTypography.eyebrow.copyWith(
            color: AppColors.primary.withValues(alpha: 0.72),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          title,
          style: AppTypography.cardTitle.copyWith(
            fontSize: 18,
            fontWeight: FontWeight.w800,
            color: context.theme.textPrimary,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          subtitle,
          style: AppTypography.body.copyWith(
            fontSize: 14.5,
            height: 1.45,
            color: context.theme.textSecondary,
          ),
        ),
      ],
    );
  }

  Widget _buildTitleField() {
    return TextFormField(
      controller: _titleController,
      textInputAction: TextInputAction.next,
      validator: (value) {
        final title = value?.trim() ?? '';
        if (title.isEmpty) {
          return AppLocalizations.of(context).recurringExpenseNameRequired;
        }
        if (title.length < 3) {
          return AppLocalizations.of(context).recurringExpenseNameMinLength;
        }
        return null;
      },
      decoration: InputDecoration(
        labelText: AppLocalizations.of(context).recurringExpenseNameLabel,
        hintText: AppLocalizations.of(context).recurringExpenseNameHint,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadii.lg),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadii.lg),
          borderSide: BorderSide(
            color: AppColors.primary.withValues(alpha: 0.14),
          ),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadii.lg),
          borderSide: const BorderSide(color: AppColors.primary, width: 1.4),
        ),
        filled: true,
        fillColor: context.theme.surface,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 18, vertical: 18),
      ),
    );
  }

  Widget _buildAmountField() {
    return TextFormField(
      controller: _amountController,
      keyboardType: ref.watch(currencyProvider).inputFormat.keyboardType,
      inputFormatters: [
        AmountInputFormatter(ref.watch(currencyProvider).inputFormat),
      ],
      validator: (value) {
        final amount = _parseAmount(value ?? '');
        if (amount == null) {
          return AppLocalizations.of(context).recurringExpenseAmountInvalid;
        }
        if (amount <= 0) {
          return AppLocalizations.of(context).recurringExpenseAmountPositive;
        }
        return null;
      },
      decoration: InputDecoration(
        labelText: AppLocalizations.of(context).recurringExpenseAmountLabel,
        prefixText: ref.watch(currencyProvider).inputPrefix(),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadii.lg),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadii.lg),
          borderSide: BorderSide(
            color: AppColors.primary.withValues(alpha: 0.14),
          ),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadii.lg),
          borderSide: const BorderSide(color: AppColors.primary, width: 1.4),
        ),
        filled: true,
        fillColor: context.theme.surface,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 18, vertical: 18),
      ),
    );
  }

  Widget _buildDaySelector() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          AppLocalizations.of(context).recurringExpenseDayLabel,
          style: AppTypography.caption.copyWith(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: context.theme.textSecondary,
          ),
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: 44,
          child: ListView.builder(
            scrollDirection: Axis.horizontal,
            itemCount: 31,
            itemBuilder: (context, index) {
              final day = index + 1;
              final isSelected = _dayOfMonth == day;
              return GestureDetector(
                onTap: () => setState(() => _dayOfMonth = day),
                child: Container(
                  width: 44,
                  margin: const EdgeInsets.only(right: AppSpacing.xs),
                  decoration: BoxDecoration(
                    color: isSelected ? AppColors.primary : Colors.white,
                    borderRadius: BorderRadius.circular(AppRadii.sm),
                    border: Border.all(
                      color: isSelected
                          ? AppColors.primary
                          : AppColors.divider.withValues(alpha: 0.65),
                    ),
                    boxShadow: isSelected
                        ? [
                            BoxShadow(
                              color: AppColors.primary.withValues(alpha: 0.18),
                              blurRadius: 16,
                              offset: const Offset(0, 8),
                            ),
                          ]
                        : null,
                  ),
                  child: Center(
                    child: Text(
                      day.toString(),
                      style: TextStyle(
                        color: isSelected
                            ? Colors.white
                            : context.theme.textPrimary,
                        fontWeight:
                            isSelected ? FontWeight.w900 : FontWeight.w500,
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildCategorySelector() {
    final t = AppLocalizations.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          t.recurringExpenseCategoryLabel,
          style: AppTypography.caption.copyWith(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: context.theme.textSecondary,
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: _currentCategories.map((category) {
            final isSelected = _category == category['id'];
            final categoryColor = category['color'] as Color? ??
                CategoryMapping.getCategoryColor(category['id'] as String);
            return ChoiceChip(
              label: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    CategoryMapping.getCategoryMaterialIcon(
                      category['id'] as String,
                    ),
                    size: 16,
                    color: categoryColor,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    _type == 'income'
                        ? localizedIncomeCategoryName(
                            t,
                            category['id'] as String,
                          )
                        : localizedExpenseCategoryName(
                            t,
                            category['id'] as String,
                          ),
                  ),
                ],
              ),
              selected: isSelected,
              onSelected: (_) => setState(() {
                _categoryPicked = true;
                _category = category['id'] as String;
              }),
              selectedColor: categoryColor.withValues(alpha: 0.16),
              backgroundColor: categoryColor.withValues(alpha: 0.07),
              checkmarkColor: categoryColor,
              side: BorderSide(
                color: isSelected
                    ? categoryColor.withValues(alpha: 0.9)
                    : categoryColor.withValues(alpha: 0.22),
              ),
              labelStyle: TextStyle(
                color: isSelected ? categoryColor : context.theme.textSecondary,
                fontWeight: isSelected ? FontWeight.w800 : FontWeight.w500,
              ),
            );
          }).toList(),
        ),
      ],
    );
  }

  Widget _buildSplitTypeSelector() {
    final t = AppLocalizations.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          t.recurringExpenseSplitLabel,
          style: AppTypography.caption.copyWith(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: context.theme.textSecondary,
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            _buildSplitOption(
              'equal',
              t.expensesFormSplitShared,
              Icons.groups_rounded,
            ),
            const SizedBox(width: 12),
            _buildSplitOption(
              'personal',
              t.expensesFormSplitPersonal,
              Icons.person_rounded,
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildSplitOption(String type, String label, IconData icon) {
    final isSelected = _splitType == type;
    return Expanded(
      child: GestureDetector(
        onTap: () => setState(() => _splitType = type),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
          decoration: BoxDecoration(
            color: isSelected
                ? AppColors.primary.withValues(alpha: 0.1)
                : Colors.white,
            borderRadius: BorderRadius.circular(AppRadii.sm),
            border: Border.all(
              color: isSelected
                  ? AppColors.primary
                  : AppColors.divider.withValues(alpha: 0.7),
            ),
            boxShadow: [
              BoxShadow(
                color:
                    Colors.black.withValues(alpha: isSelected ? 0.03 : 0.015),
                blurRadius: 14,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 16,
                color: isSelected
                    ? AppColors.primary
                    : context.theme.textSecondary,
              ),
              const SizedBox(width: 8),
              Text(
                label,
                style: TextStyle(
                  color: isSelected
                      ? AppColors.primary
                      : context.theme.textSecondary,
                  fontWeight: isSelected ? FontWeight.w800 : FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPayerSelector(List<MemberModel> members) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          AppLocalizations.of(context).recurringExpenseRegularPayerLabel,
          style: AppTypography.caption.copyWith(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: context.theme.textSecondary,
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: members.map((member) {
            final isSelected = _payerDefault == member.userId;
            return GestureDetector(
              onTap: () => setState(() => _payerDefault = member.userId),
              child: Opacity(
                opacity: isSelected ? 1.0 : 0.58,
                child: Container(
                  padding: const EdgeInsets.all(AppSpacing.xxs),
                  decoration: isSelected
                      ? BoxDecoration(
                          border: Border.all(
                            color: AppColors.primary,
                            width: 1.6,
                          ),
                          shape: BoxShape.circle,
                          boxShadow: [
                            BoxShadow(
                              color: AppColors.primary.withValues(alpha: 0.16),
                              blurRadius: 14,
                              offset: const Offset(0, 6),
                            ),
                          ],
                        )
                      : null,
                  child: CustomUserAvatar(
                    avatarUrl: member.avatarUrl,
                    name: member.displayName,
                    radius: 24,
                  ),
                ),
              ),
            );
          }).toList(),
        ),
      ],
    );
  }

  Widget _buildSaveButton() {
    final isIncome = _type == 'income';
    final accentColor = isIncome ? AppColors.success : AppColors.primary;
    final t = AppLocalizations.of(context);
    final label = isIncome
        ? t.recurringExpenseSaveIncome
        : t.recurringExpenseSaveSubscription;

    return SizedBox(
      height: 60,
      child: ElevatedButton(
        onPressed: _isLoading ? null : _save,
        style: ElevatedButton.styleFrom(
          backgroundColor: accentColor,
          foregroundColor: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadii.xl),
          ),
          elevation: 0,
          shadowColor: Colors.transparent,
        ),
        child: _isLoading
            ? const SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(
                  color: Colors.white,
                  strokeWidth: 2.6,
                ),
              )
            : Row(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.check_rounded, size: 22),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Text(
                      label,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.cardTitle.copyWith(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ],
              ),
      ),
    );
  }

  Widget _buildBottomActions(double bottomInset) {
    return Container(
      padding: EdgeInsets.fromLTRB(
        24,
        18,
        24,
        bottomInset > 0
            ? bottomInset
            : 18 + MediaQuery.viewPaddingOf(context).bottom,
      ),
      decoration: BoxDecoration(
        color: context.theme.background.withValues(alpha: 0.98),
        border: Border(
          top: BorderSide(color: AppColors.divider.withValues(alpha: 0.7)),
        ),
      ),
      child: Row(
        children: [
          TextButton(
            onPressed: _isLoading ? null : () => Navigator.pop(context),
            style: TextButton.styleFrom(
              foregroundColor: context.theme.textSecondary,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 14),
            ),
            child: Text(
              AppLocalizations.of(context).commonCancel,
              style: AppTypography.cardTitle,
            ),
          ),
          const SizedBox(width: 16),
          Expanded(child: _buildSaveButton()),
        ],
      ),
    );
  }
}
