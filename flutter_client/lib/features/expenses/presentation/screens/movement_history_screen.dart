import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:homesync_client/core/providers/currency_provider.dart';
import 'package:homesync_client/core/providers/premium_provider.dart';
import 'package:homesync_client/core/theme/app_colors.dart';
import 'package:homesync_client/core/theme/app_design_tokens.dart';
import 'package:homesync_client/core/theme/app_spacing.dart';
import 'package:homesync_client/core/theme/app_theme_extension.dart';
import 'package:homesync_client/core/theme/category_mapping.dart';
import 'package:homesync_client/core/utils/date_extensions.dart';
import 'package:homesync_client/features/expenses/domain/models/expense_model.dart';
import 'package:homesync_client/features/expenses/presentation/providers/month_movements_provider.dart';
import 'package:homesync_client/features/expenses/presentation/utils/expense_csv_exporter.dart';
import 'package:homesync_client/features/expenses/presentation/utils/movement_history.dart';
import 'package:homesync_client/features/expenses/presentation/widgets/expense_detail_sheet.dart';
import 'package:homesync_client/features/household/presentation/providers/household_providers.dart';
import 'package:homesync_client/l10n/generated/app_localizations.dart';
import 'package:homesync_client/shared/widgets/animated_amount.dart';
import 'package:homesync_client/shared/widgets/animated_press.dart';
import 'package:homesync_client/shared/widgets/app_snack_bar.dart';
import 'package:homesync_client/shared/widgets/app_state_views.dart';
import 'package:homesync_client/shared/widgets/premium_paywall.dart';
import 'package:homesync_client/shared/widgets/semantic_tap.dart';
import 'package:intl/intl.dart';
import 'package:share_plus/share_plus.dart';

enum _ShareAction { summary, csv }

/// Movimientos mes por mes, con búsqueda y filtros. La pestaña Movimientos
/// muestra lo reciente; esto responde "¿cuánto gastamos en octubre?".
class MovementHistoryScreen extends ConsumerStatefulWidget {
  const MovementHistoryScreen({super.key});

  static Future<void> open(BuildContext context) =>
      Navigator.of(context, rootNavigator: true).push<void>(
        MaterialPageRoute(builder: (_) => const MovementHistoryScreen()),
      );

  @override
  ConsumerState<MovementHistoryScreen> createState() =>
      _MovementHistoryScreenState();
}

class _MovementHistoryScreenState extends ConsumerState<MovementHistoryScreen> {
  static final _firstMonth = DateTime(2020);

  final _searchController = TextEditingController();
  late DateTime _month = _currentMonth;
  MovementFilter _filter = MovementFilter.all;

  static DateTime get _currentMonth {
    final now = DateTime.now();
    return DateTime(now.year, now.month);
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  String get _localeTag => Localizations.localeOf(context).toString();

  void _moveMonth(int delta) {
    setState(() => _month = DateTime(_month.year, _month.month + delta));
  }

  void _clearFilters() {
    _searchController.clear();
    setState(() => _filter = MovementFilter.all);
  }

  Future<void> _onShare(
    _ShareAction action,
    List<ExpenseModel> movements,
  ) async {
    final t = AppLocalizations.of(context);
    final localeTag = _localeTag;
    if (action == _ShareAction.csv &&
        !(ref.read(premiumProvider).value ?? false)) {
      PremiumPaywall.show(context, source: 'expenses_export');
      return;
    }

    try {
      switch (action) {
        case _ShareAction.summary:
          final monthLabel = DateFormat.yMMMM(localeTag).format(_month);
          await SharePlus.instance.share(
            ShareParams(
              text: buildMovementSummary(
                movements: movements,
                monthLabel: monthLabel,
                t: t,
                currency: ref.read(currencyProvider),
              ),
              subject: t.exportCsvShareSubject(monthLabel),
            ),
          );
        case _ShareAction.csv:
          await ExpenseCsvExporter.exportMonth(
            month: _month,
            movements: movements,
            t: t,
            localeTag: localeTag,
          );
      }
    } catch (error) {
      if (!mounted) return;
      AppSnackBar.show(
        context,
        message: t.commonErrorWithDetails('$error'),
        type: AppSnackBarType.error,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final theme = context.theme;
    final monthAsync = ref.watch(monthMovementsProvider(_month));
    final all = monthAsync.value ?? const <ExpenseModel>[];
    final visible = filterMovements(
      all,
      t: t,
      filter: _filter,
      query: _searchController.text,
    );

    return Scaffold(
      backgroundColor: theme.background,
      appBar: AppBar(
        title: Text(t.expensesHistoryTitle),
        actions: [
          PopupMenuButton<_ShareAction>(
            enabled: visible.isNotEmpty,
            tooltip: t.expensesHistoryShareTooltip,
            icon: const Icon(Icons.ios_share_rounded),
            onSelected: (action) => _onShare(action, visible),
            itemBuilder: (context) => [
              PopupMenuItem(
                value: _ShareAction.summary,
                child: Text(t.expensesHistoryShareSummary),
              ),
              PopupMenuItem(
                value: _ShareAction.csv,
                child: Text(t.expensesHistoryExportCsv),
              ),
            ],
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: CustomScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          slivers: [
            SliverToBoxAdapter(child: _buildMonthPicker(t)),
            SliverToBoxAdapter(child: _buildSearch(t)),
            SliverToBoxAdapter(child: _buildFilters(t)),
            ...monthAsync.when(
              skipLoadingOnReload: true,
              loading: () => const [
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: AppLoadingState(),
                ),
              ],
              error: (_, __) => [
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: AppErrorState(
                    message: t.expensesHistoryLoadError,
                    onRetry: () =>
                        ref.invalidate(monthMovementsProvider(_month)),
                  ),
                ),
              ],
              data: (_) => visible.isEmpty
                  ? [_buildEmpty(t, hasMovements: all.isNotEmpty)]
                  : [
                      SliverToBoxAdapter(child: _buildTotals(t, visible)),
                      SliverList.builder(
                        itemCount: visible.length,
                        itemBuilder: (context, index) => _buildRow(
                          t,
                          visible[index],
                          showDate: index == 0 ||
                              !visible[index]
                                  .paidAt
                                  .isSameDay(visible[index - 1].paidAt),
                        ),
                      ),
                      const SliverToBoxAdapter(
                        child: SizedBox(height: AppSpacing.xl),
                      ),
                    ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMonthPicker(AppLocalizations t) {
    final theme = context.theme;
    final label = DateFormat.yMMMM(_localeTag).format(_month);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs),
      child: Row(
        children: [
          IconButton(
            tooltip: t.expensesHistoryPreviousMonth,
            onPressed:
                _month.isAfter(_firstMonth) ? () => _moveMonth(-1) : null,
            icon: const Icon(Icons.chevron_left_rounded),
          ),
          Expanded(
            child: Text(
              toBeginningOfSentenceCase(label),
              textAlign: TextAlign.center,
              style:
                  AppTypography.sectionTitle.copyWith(color: theme.textPrimary),
            ),
          ),
          IconButton(
            tooltip: t.expensesHistoryNextMonth,
            onPressed:
                _month.isBefore(_currentMonth) ? () => _moveMonth(1) : null,
            icon: const Icon(Icons.chevron_right_rounded),
          ),
        ],
      ),
    );
  }

  Widget _buildSearch(AppLocalizations t) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppInsets.screenHorizontal,
        AppSpacing.sm,
        AppInsets.screenHorizontal,
        0,
      ),
      child: TextField(
        controller: _searchController,
        onChanged: (_) => setState(() {}),
        textInputAction: TextInputAction.search,
        decoration: InputDecoration(
          hintText: t.expensesHistorySearchHint,
          prefixIcon: const Icon(Icons.search_rounded),
          isDense: true,
        ),
      ),
    );
  }

  Widget _buildFilters(AppLocalizations t) {
    final theme = context.theme;
    // En economía compartida nada se reparte, así que "compartido" y
    // "personal" no separan nada.
    final canSplit =
        ref.watch(householdCapabilitiesProvider).showExpensesSplit &&
            ref.watch(currentHouseholdProvider).value?.financeMode != 'shared';
    final labels = {
      MovementFilter.all: t.expensesHistoryFilterAll,
      MovementFilter.expenses: t.expensesHistoryFilterExpenses,
      MovementFilter.incomes: t.expensesHistoryFilterIncomes,
      if (canSplit) ...{
        MovementFilter.shared: t.expensesHistoryFilterShared,
        MovementFilter.personal: t.expensesHistoryFilterPersonal,
      },
    };
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(
        horizontal: AppInsets.screenHorizontal - AppSpacing.xs,
      ),
      child: Row(
        children: [
          for (final entry in labels.entries)
            SemanticTap(
              behavior: HitTestBehavior.opaque,
              selected: _filter == entry.key,
              inMutuallyExclusiveGroup: true,
              onTap: () => setState(() => _filter = entry.key),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: AppSpacing.xs),
                  child: Center(
                    child: Text(
                      entry.value,
                      style: AppTypography.body.copyWith(
                        color: _filter == entry.key
                            ? theme.primary
                            : theme.textSecondary,
                        fontWeight: _filter == entry.key
                            ? FontWeight.w700
                            : FontWeight.w500,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildTotals(AppLocalizations t, List<ExpenseModel> visible) {
    final theme = context.theme;
    final currency = ref.watch(currencyProvider);
    final totals = movementTotals(visible);
    final details = [
      t.expensesHistoryCount(visible.length),
      if (totals.income > 0 && totals.spent > 0)
        t.expensesHistoryIncome(currency.format(totals.income)),
    ].join(' · ');
    // Con solo ingresos a la vista, el número grande es el ingreso.
    final onlyIncome = totals.spent == 0 && totals.income > 0;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppInsets.screenHorizontal,
        AppSpacing.md,
        AppInsets.screenHorizontal,
        0,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            onlyIncome
                ? t.expensesHistoryFilterIncomes
                : t.expensesHistorySpent,
            style: AppTypography.caption.copyWith(color: theme.textSecondary),
          ),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              currency.format(onlyIncome ? totals.income : totals.spent),
              style: AppTypography.heroAmount
                  .copyWith(color: theme.textPrimary)
                  .tabular,
            ),
          ),
          Text(
            details,
            style: AppTypography.caption.copyWith(color: theme.textSecondary),
          ),
        ],
      ),
    );
  }

  Widget _buildRow(
    AppLocalizations t,
    ExpenseModel expense, {
    required bool showDate,
  }) {
    final theme = context.theme;
    final payer = expense.payerName;
    final showPayer =
        ref.watch(householdCapabilitiesProvider).showExpensesSplit &&
            payer != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (showDate)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppInsets.screenHorizontal,
              AppSpacing.lg,
              AppInsets.screenHorizontal,
              AppSpacing.xs,
            ),
            child: Text(
              toBeginningOfSentenceCase(
                DateFormat('EEEE d', _localeTag).format(expense.paidAt),
              ),
              style: AppTypography.caption.copyWith(color: theme.textMuted),
            ),
          ),
        AnimatedPress(
          onTap: () => ExpenseDetailSheet.show(context, expense),
          child: Container(
            color: Colors.transparent,
            constraints: const BoxConstraints(minHeight: 56),
            padding: const EdgeInsets.symmetric(
              horizontal: AppInsets.screenHorizontal,
              vertical: AppSpacing.xs,
            ),
            child: Row(
              children: [
                Icon(
                  CategoryMapping.getSmartExpenseDisplayIcon(
                    expense.category,
                    title: expense.title,
                    description: expense.description,
                    transactionType: expense.type,
                    splitType: expense.splitType,
                  ),
                  size: 22,
                  color: theme.textSecondary,
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        movementTitle(t, expense),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.bodyStrong
                            .copyWith(color: theme.textPrimary),
                      ),
                      Text(
                        [
                          if (!expense.isSettlement)
                            movementCategory(t, expense),
                          if (showPayer) payer,
                        ].join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.caption
                            .copyWith(color: theme.textSecondary),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Text(
                  ref
                      .watch(currencyProvider)
                      .format(expense.amount, signed: expense.isIncome),
                  style: AppTypography.bodyStrong
                      .copyWith(
                        color: expense.isIncome
                            ? AppColors.success
                            : theme.textPrimary,
                      )
                      .tabular,
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildEmpty(AppLocalizations t, {required bool hasMovements}) {
    final theme = context.theme;
    return SliverFillRemaining(
      hasScrollBody: false,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.xl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                hasMovements
                    ? t.expensesHistoryNoMatches
                    : t.expensesHistoryEmpty(
                        DateFormat.yMMMM(_localeTag).format(_month),
                      ),
                textAlign: TextAlign.center,
                style: AppTypography.body.copyWith(color: theme.textSecondary),
              ),
              if (hasMovements)
                TextButton(
                  onPressed: _clearFilters,
                  child: Text(t.expensesHistoryClearFilters),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
