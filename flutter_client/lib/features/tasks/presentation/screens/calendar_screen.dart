import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:homesync_client/core/providers/core_providers.dart';
import 'package:homesync_client/core/theme/app_colors.dart';
import 'package:homesync_client/core/theme/app_design_tokens.dart';
import 'package:homesync_client/core/theme/app_spacing.dart';
import 'package:homesync_client/core/theme/app_theme_extension.dart';
import 'package:homesync_client/core/theme/category_mapping.dart';
import 'package:homesync_client/core/utils/app_animations.dart';
import 'package:homesync_client/core/utils/date_extensions.dart';
import 'package:homesync_client/features/household/domain/models/household_capabilities.dart';
import 'package:homesync_client/features/household/presentation/providers/household_providers.dart';
import 'package:homesync_client/features/tasks/domain/models/task_model.dart';
import 'package:homesync_client/features/tasks/presentation/providers/category_provider.dart';
import 'package:homesync_client/features/tasks/presentation/providers/task_provider.dart';
import 'package:homesync_client/features/tasks/presentation/utils/task_localization.dart';
import 'package:homesync_client/features/tasks/presentation/widgets/couple_task_tile.dart';
import 'package:homesync_client/l10n/generated/app_localizations.dart';
import 'package:homesync_client/shared/widgets/app_state_views.dart';
import 'package:intl/intl.dart';

class CalendarScreen extends ConsumerStatefulWidget {
  final Function(TaskModel) onEdit;
  final Function(TaskModel) onSchedule;

  const CalendarScreen({
    super.key,
    required this.onEdit,
    required this.onSchedule,
  });

  @override
  ConsumerState<CalendarScreen> createState() => _CalendarScreenState();
}

class _CalendarScreenState extends ConsumerState<CalendarScreen> {
  late DateTime _weekStart;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _weekStart = DateTime(now.year, now.month, now.day)
        .subtract(Duration(days: now.weekday - 1));
  }

  void _nextWeek() {
    setState(() {
      _weekStart = _weekStart.add(const Duration(days: 7));
    });
  }

  void _previousWeek() {
    setState(() {
      _weekStart = _weekStart.subtract(const Duration(days: 7));
    });
  }

  Map<DateTime, List<TaskModel>> _groupTasks(List<TaskModel> tasks) {
    final Map<DateTime, List<TaskModel>> groupedTasks = {};
    final visibleDays = List.generate(
      7,
      (index) => _normalizeDate(_weekStart.add(Duration(days: index))),
    );

    for (final task in tasks) {
      for (final day in visibleDays) {
        if (_occursOnDay(task, day)) {
          (groupedTasks[day] ??= []).add(task);
        }
      }
    }

    for (final entry in groupedTasks.entries) {
      entry.value.sort((a, b) {
        final aDue = a.dueAt?.toLocal();
        final bDue = b.dueAt?.toLocal();
        if (aDue == null && bDue == null) return a.title.compareTo(b.title);
        if (aDue == null) return 1;
        if (bDue == null) return -1;
        return aDue.compareTo(bDue);
      });
    }

    return groupedTasks;
  }

  DateTime _normalizeDate(DateTime date) =>
      DateTime(date.year, date.month, date.day);

  bool _occursOnDay(TaskModel task, DateTime day) {
    if (!task.isActive && !task.isPendingVerification && !task.isVerified) {
      return false;
    }

    final normalizedDay = _normalizeDate(day);
    final anchor = _normalizeDate(
      (task.dueAt ?? task.createdAt).toLocal(),
    );

    if (task.recurrenceEndAt != null) {
      final recurrenceEnd = _normalizeDate(task.recurrenceEndAt!.toLocal());
      if (normalizedDay.isAfter(recurrenceEnd)) {
        return false;
      }
    }

    if (task.recurrenceType == null) {
      return task.dueAt != null &&
          _normalizeDate(task.dueAt!.toLocal()) == normalizedDay;
    }

    if (normalizedDay.isBefore(anchor)) {
      return false;
    }

    final interval = task.recurrenceInterval <= 0 ? 1 : task.recurrenceInterval;

    switch (task.recurrenceType) {
      case 'daily':
        final diffDays = normalizedDay.difference(anchor).inDays;
        return diffDays >= 0 && diffDays % interval == 0;
      case 'weekly':
        final weekdays = task.recurrenceWeekdays.isNotEmpty
            ? task.recurrenceWeekdays
            : [anchor.weekday];
        if (!weekdays.contains(normalizedDay.weekday)) {
          return false;
        }
        final anchorWeekStart =
            anchor.subtract(Duration(days: anchor.weekday - 1));
        final dayWeekStart =
            normalizedDay.subtract(Duration(days: normalizedDay.weekday - 1));
        final diffWeeks = dayWeekStart.difference(anchorWeekStart).inDays ~/ 7;
        return diffWeeks >= 0 && diffWeeks % interval == 0;
      case 'monthly':
        final monthDays = task.recurrenceMonthDays.isNotEmpty
            ? task.recurrenceMonthDays
            : [anchor.day];
        if (!monthDays.contains(normalizedDay.day)) {
          return false;
        }
        final diffMonths = (normalizedDay.year - anchor.year) * 12 +
            (normalizedDay.month - anchor.month);
        return diffMonths >= 0 && diffMonths % interval == 0;
      case 'custom':
        if (task.recurrenceWeekdays.isNotEmpty) {
          final anchorWeekStart =
              anchor.subtract(Duration(days: anchor.weekday - 1));
          final dayWeekStart =
              normalizedDay.subtract(Duration(days: normalizedDay.weekday - 1));
          final diffWeeks =
              dayWeekStart.difference(anchorWeekStart).inDays ~/ 7;
          return task.recurrenceWeekdays.contains(normalizedDay.weekday) &&
              diffWeeks >= 0 &&
              diffWeeks % interval == 0;
        }
        if (task.recurrenceMonthDays.isNotEmpty) {
          final diffMonths = (normalizedDay.year - anchor.year) * 12 +
              (normalizedDay.month - anchor.month);
          return task.recurrenceMonthDays.contains(normalizedDay.day) &&
              diffMonths >= 0 &&
              diffMonths % interval == 0;
        }
        final diffDays = normalizedDay.difference(anchor).inDays;
        return diffDays >= 0 && diffDays % interval == 0;
      default:
        return task.dueAt != null &&
            _normalizeDate(task.dueAt!.toLocal()) == normalizedDay;
    }
  }

  @override
  Widget build(BuildContext context) {
    final tasksAsync = ref.watch(tasksProvider);

    return Scaffold(
      backgroundColor: context.theme.scaffoldBackground,
      body: tasksAsync.when(
        skipLoadingOnReload: true,
        loading: () => const Center(
          child: AppLoader(),
        ),
        error: (error, stackTrace) => AppErrorState(
          message: AppLocalizations.of(context).tasksLoadError,
          onRetry: () => ref.invalidate(tasksProvider),
        ),
        data: (tasks) {
          final scheduledTasks = _groupTasks(tasks);

          return RefreshIndicator(
            onRefresh: () async {
              ref.invalidate(tasksProvider);
            },
            color: AppColors.primary,
            backgroundColor: AppColors.surface,
            child: Column(
              children: [
                _buildWeekHeader(),
                Expanded(
                  child: ListView.builder(
                    padding:
                        const EdgeInsets.symmetric(horizontal: AppSpacing.lg)
                            .copyWith(bottom: 120),
                    physics: const BouncingScrollPhysics(),
                    itemCount: 7,
                    itemBuilder: (context, index) {
                      final dayDate = _weekStart.add(Duration(days: index));
                      final isToday = DateTime.now().isSameDay(dayDate);
                      final tasksForDay = scheduledTasks[dayDate] ?? [];

                      return _buildDaySection(dayDate, tasksForDay, isToday)
                          .animateEntrance(delay: index * 50);
                    },
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildWeekHeader() {
    final theme = context.theme;
    final t = AppLocalizations.of(context);
    final localeTag = Localizations.localeOf(context).toString();
    final monthFormat = DateFormat('MMMM yyyy', localeTag);
    final startMonth = monthFormat.format(_weekStart);
    final monthYear = startMonth[0].toUpperCase() + startMonth.substring(1);

    return Container(
      padding: const EdgeInsets.fromLTRB(24, 12, 24, 20),
      decoration: BoxDecoration(
        color: theme.surface,
        borderRadius: const BorderRadius.vertical(
          bottom: Radius.circular(AppRadii.modal),
        ),
        boxShadow: [
          BoxShadow(
            color: theme.shadowBase.withValues(
              alpha: theme.isDarkMode ? 0.22 : 0.03,
            ),
            blurRadius: 20,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      t.calendarWeekOf,
                      style: AppTypography.eyebrow.copyWith(
                        fontSize: 12,
                        color: theme.textMuted,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      monthYear,
                      style: AppTypography.sectionTitle.copyWith(
                        fontSize: 22,
                        letterSpacing: -0.8,
                        color: theme.textPrimary,
                      ),
                    ),
                  ],
                ),
              ),
              Row(
                children: [
                  _buildArrowButton(
                    icon: Icons.chevron_left_rounded,
                    onTap: _previousWeek,
                    label: t.calendarPreviousWeek,
                  ),
                  const SizedBox(width: 12),
                  _buildArrowButton(
                    icon: Icons.chevron_right_rounded,
                    onTap: _nextWeek,
                    label: t.calendarNextWeek,
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildArrowButton({
    required String label,
    required IconData icon,
    required VoidCallback onTap,
  }) {
    final theme = context.theme;
    return AnimatedPress(
      onTap: onTap,
      semanticLabel: label,
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: theme.elevatedSurface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: theme.border.withValues(alpha: theme.isDarkMode ? 0.9 : 0.5),
          ),
        ),
        child: Icon(icon, color: theme.textPrimary, size: 20),
      ),
    );
  }

  Widget _buildDaySection(DateTime date, List<TaskModel> tasks, bool isToday) {
    final theme = context.theme;
    final t = AppLocalizations.of(context);
    final localeTag = Localizations.localeOf(context).toString();
    final dayNameFull = DateFormat('EEEE', localeTag).format(date);
    final dayName = dayNameFull[0].toUpperCase() + dayNameFull.substring(1);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding:
              const EdgeInsets.only(top: AppSpacing.xl, bottom: AppSpacing.md),
          child: Row(
            children: [
              Text(
                isToday ? '${t.tasksSectionToday}, $dayName' : dayName,
                style: AppTypography.cardTitle.copyWith(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  color: isToday ? AppColors.primary : theme.textPrimary,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Container(
                  height: 1,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [
                        AppColors.primary.withValues(
                          alpha: theme.isDarkMode ? 0.22 : 0.18,
                        ),
                        AppColors.primary.withValues(alpha: 0),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        if (tasks.isEmpty)
          Container(
            padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 20),
            decoration: BoxDecoration(
              color: theme.surfaceVariant.withValues(
                alpha: theme.isDarkMode ? 0.72 : 0.5,
              ),
              borderRadius: BorderRadius.circular(AppRadii.xl),
              border: Border.all(
                color: theme.border
                    .withValues(alpha: theme.isDarkMode ? 0.75 : 0.3),
              ),
            ),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: theme.textMuted.withValues(alpha: 0.12),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    Icons.wb_sunny_rounded,
                    color: theme.textMuted,
                    size: 18,
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Text(
                    t.calendarNoTasksScheduled,
                    style: AppTypography.body.copyWith(
                      fontWeight: FontWeight.w600,
                      color: theme.textMuted,
                    ),
                  ),
                ),
              ],
            ),
          )
        else
          ...tasks.map(
            (task) => _CalendarTaskCard(
              task: task,
              onEdit: () => widget.onEdit(task),
              onSchedule: () => widget.onSchedule(task),
            ),
          ),
      ],
    );
  }
}

class _CalendarTaskCard extends ConsumerStatefulWidget {
  final TaskModel task;
  final VoidCallback onEdit;
  final VoidCallback onSchedule;

  const _CalendarTaskCard({
    required this.task,
    required this.onEdit,
    required this.onSchedule,
  });

  @override
  ConsumerState<_CalendarTaskCard> createState() => _CalendarTaskCardState();
}

class _CalendarTaskCardState extends ConsumerState<_CalendarTaskCard> {
  bool _isExpanded = false;

  @override
  Widget build(BuildContext context) {
    final task = widget.task;
    final theme = context.theme;
    final isCompleted = task.isVerified;
    final xp = task.xpReward;
    final showGamification =
        ref.watch(householdCapabilitiesProvider).type != HouseholdType.couple;
    final category = task.category ?? 'general';
    final normalizedCategory = CategoryMapping.normaliseCategory(category);

    final categoriesAsync = ref.watch(categoriesProvider);
    final categoryData = categoriesAsync.maybeWhen(
      data: (list) {
        final normalizedTaskCategory =
            CategoryMapping.normaliseCategory(category);
        for (final categoryOption in list) {
          if (CategoryMapping.normaliseCategory(categoryOption.id) ==
              normalizedTaskCategory) {
            return categoryOption;
          }
        }
        return null;
      },
      orElse: () => null,
    );

    final categoryColor = categoryData != null
        ? AppColors.fromHex(categoryData.color)
        : CategoryMapping.getCategoryColor(category);
    final categoryIcon =
        CategoryMapping.getCategoryMaterialIcon(normalizedCategory);

    if (!showGamification) {
      final members = ref.watch(householdMembersProvider).value;
      final assigned = members
          ?.where((member) => member.userId == task.assignedTo)
          .firstOrNull;
      return CoupleTaskTile(
        task: task,
        assigned: assigned,
        currentUserId: ref.watch(currentUserIdProvider),
        categoryLabel: categoryData == null
            ? localizedCategoryName(AppLocalizations.of(context), category)
            : localizedTaskCategoryName(
                AppLocalizations.of(context),
                categoryData,
              ),
        busy: false,
        expanded: _isExpanded,
        horizontalPadding: 0,
        showCompletion: false,
        onToggle: () => setState(() => _isExpanded = !_isExpanded),
        onComplete: () {},
        onEdit: widget.onEdit,
        onSchedule: widget.onSchedule,
      );
    }
    return AnimatedContainer(
      duration: const Duration(milliseconds: 400),
      curve: Curves.easeOutCubic,
      margin: const EdgeInsets.only(bottom: AppSpacing.sm),
      decoration: BoxDecoration(
        color: theme.surface,
        borderRadius: BorderRadius.circular(AppRadii.xl),
        border: Border.all(
          color: _isExpanded
              ? categoryColor.withValues(alpha: 0.3)
              : (isCompleted
                  ? AppColors.accentGreen.withValues(alpha: 0.1)
                  : theme.border
                      .withValues(alpha: theme.isDarkMode ? 0.85 : 0.5)),
          width: 1.5,
        ),
        boxShadow: [
          BoxShadow(
            color: theme.shadowBase.withValues(
              alpha: _isExpanded
                  ? (theme.isDarkMode ? 0.3 : 0.06)
                  : (theme.isDarkMode ? 0.2 : 0.02),
            ),
            blurRadius: _isExpanded ? 15 : 10,
            offset: Offset(0, _isExpanded ? 6 : 4),
          ),
        ],
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadii.xl),
        onTap: () {
          setState(() => _isExpanded = !_isExpanded);
        },
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      color: categoryColor.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Center(
                      child: Icon(
                        categoryIcon,
                        size: 22,
                        color: categoryColor,
                      ),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          localizedTaskTitle(
                            AppLocalizations.of(context),
                            task,
                          ),
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: isCompleted
                                ? theme.textMuted
                                : theme.textPrimary,
                            decoration:
                                isCompleted ? TextDecoration.lineThrough : null,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            if (showGamification)
                              Text(
                                '+$xp XP',
                                style: AppTypography.caption.copyWith(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.accentGold,
                                ),
                              ),
                            if (showGamification) const SizedBox(width: 8),
                            if (task.recurrenceType != null)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: AppColors.accentTeal
                                      .withValues(alpha: 0.1),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Text(
                                  task.recurrenceLabel(
                                    AppLocalizations.of(context),
                                  ),
                                  style: AppTypography.caption.copyWith(
                                    fontSize: 8,
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.accentTeal,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  if (isCompleted && !_isExpanded)
                    const Icon(
                      Icons.check_circle_rounded,
                      color: AppColors.accentGreen,
                      size: 24,
                    ),
                ],
              ),
              ClipRect(
                child: AnimatedAlign(
                  duration: const Duration(milliseconds: 350),
                  curve: Curves.easeOutCubic,
                  alignment: Alignment.topCenter,
                  heightFactor: _isExpanded ? 1.0 : 0.0,
                  child: Padding(
                    padding: const EdgeInsets.only(top: AppSpacing.md),
                    child: Column(
                      children: [
                        Divider(
                          height: 1,
                          color: AppColors.primary.withValues(
                            alpha: theme.isDarkMode ? 0.18 : 0.12,
                          ),
                        ),
                        const SizedBox(height: 16),
                        Row(
                          children: [
                            Expanded(
                              child: _buildActionTile(
                                icon: Icons.edit_rounded,
                                label: AppLocalizations.of(context).commonEdit,
                                color: AppColors.primary,
                                onTap: widget.onEdit,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: _buildActionTile(
                                icon: Icons.schedule_rounded,
                                label: AppLocalizations.of(context)
                                    .tasksActionSchedule,
                                color: AppColors.accentGold,
                                onTap: widget.onSchedule,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildActionTile({
    required IconData icon,
    required String label,
    required Color color,
    required VoidCallback onTap,
  }) {
    return AnimatedPress(
      onTap: () {
        setState(() => _isExpanded = false);
        onTap();
      },
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(AppRadii.md),
          border: Border.all(color: color.withValues(alpha: 0.15)),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, color: color, size: 18),
            const SizedBox(width: 8),
            Text(
              label,
              style: AppTypography.caption.copyWith(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
