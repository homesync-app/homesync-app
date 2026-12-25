import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:homesync_client/core/errors/failures.dart';
import 'package:homesync_client/core/providers/core_providers.dart';
import 'package:homesync_client/core/providers/parent_mode_provider.dart';
import 'package:homesync_client/core/providers/rpc_providers.dart';
import 'package:homesync_client/core/providers/supabase_provider.dart';
import 'package:homesync_client/core/services/logger_service.dart';
import 'package:homesync_client/core/theme/app_colors.dart';
import 'package:homesync_client/core/theme/app_design_tokens.dart';
import 'package:homesync_client/core/theme/app_spacing.dart';
import 'package:homesync_client/core/theme/app_theme_extension.dart';
import 'package:homesync_client/features/dashboard/presentation/providers/dashboard_provider.dart';
import 'package:homesync_client/features/household/data/repositories/supabase_household_repository.dart';
import 'package:homesync_client/features/household/domain/models/family_role_option.dart';
import 'package:homesync_client/features/household/domain/models/household_capabilities.dart';
import 'package:homesync_client/features/household/domain/models/member.dart';
import 'package:homesync_client/features/household/presentation/providers/household_providers.dart';
import 'package:homesync_client/features/household/presentation/screens/couple_split_strategy_screen.dart';
import 'package:homesync_client/features/household/presentation/utils/invite_share.dart';
import 'package:homesync_client/features/household/presentation/widgets/join_household_dialog.dart';
import 'package:homesync_client/features/settings/presentation/widgets/settings_components.dart';
import 'package:homesync_client/features/settings/presentation/widgets/settings_household_components.dart';
import 'package:homesync_client/features/stats/presentation/providers/stats_provider.dart';
import 'package:homesync_client/features/tasks/presentation/providers/family_member_dashboard_provider.dart';
import 'package:homesync_client/features/tasks/presentation/providers/task_provider.dart';
import 'package:homesync_client/l10n/generated/app_localizations.dart';
import 'package:homesync_client/shared/widgets/app_sheet.dart';

class HouseholdSettingsScreen extends ConsumerStatefulWidget {
  const HouseholdSettingsScreen({super.key});

  @override
  ConsumerState<HouseholdSettingsScreen> createState() =>
      _HouseholdSettingsScreenState();
}

class _HouseholdSettingsScreenState
    extends ConsumerState<HouseholdSettingsScreen> {
  static const _loadTimeout = Duration(seconds: 10);
  static const _refreshInterval = Duration(seconds: 8);

  Timer? _refreshTimer;
  bool _refreshing = false;
  int _loadRevision = 0;
  bool _isLoading = false;
  bool _hasLoadedOnce = false;
  bool _loadFailed = false;
  String? _householdId;
  String? _invitationCode;
  List<Map<String, dynamic>> _members = [];
  String? _householdName;
  String? _householdType;
  bool _tasksEnabled = true;

  /// Tipo normalizado para las claves ICU ('roommates' es legacy de friends).
  String get _normalizedHouseholdType => switch (_householdType) {
        'roommates' => 'friends',
        null => 'solo',
        final String type => type,
      };

  @override
  void initState() {
    super.initState();
    unawaited(_loadData());
    // These tables aren't in the Realtime publication. Read only while the
    // household screen is in use, including in an open second session.
    _refreshTimer = Timer.periodic(_refreshInterval, (_) {
      final lifecycle = WidgetsBinding.instance.lifecycleState;
      if (lifecycle != null && lifecycle != AppLifecycleState.resumed) return;
      if (ModalRoute.of(context)?.isCurrent == false) return;
      if (!_refreshing && !_isLoading) {
        unawaited(_loadData(refreshInvitation: false));
      }
    });
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    super.dispose();
  }

  Future<void> _loadData({bool refreshInvitation = true}) async {
    if (!mounted) return;
    final revision = ++_loadRevision;
    _refreshing = true;
    try {
      await _loadHousehold(revision, refreshInvitation: refreshInvitation)
          .timeout(_loadTimeout);
    } catch (error, stackTrace) {
      if (!mounted || revision != _loadRevision) return;
      log.w(
        'Error loading household settings',
        error: error,
        stackTrace: stackTrace,
      );
      if (_householdId == null) {
        setState(() {
          _hasLoadedOnce = true;
          _loadFailed = true;
        });
      }
    } finally {
      if (revision == _loadRevision) {
        // A timed-out request can still finish. Ignore its result.
        _loadRevision++;
        _refreshing = false;
      }
    }
  }

  Future<void> _loadHousehold(
    int revision, {
    required bool refreshInvitation,
  }) async {
    final householdId = await ref.read(householdIdProvider.future);
    if (!mounted || revision != _loadRevision) return;
    final viewerId = ref.read(currentUserIdProvider);
    if (householdId == null || viewerId == null) {
      setState(() {
        _householdId = null;
        _householdName = null;
        _householdType = null;
        _invitationCode = null;
        _members = [];
        _tasksEnabled = true;
        _hasLoadedOnce = true;
        _loadFailed = false;
      });
      return;
    }

    final repo = ref.read(householdRepositoryProvider);
    final (householdResult, membersResult) = await (
      repo.getHousehold(householdId),
      repo.getHouseholdMembersRaw(
        householdId: householdId,
        viewerUserId: viewerId,
      ),
    ).wait;
    if (!mounted || revision != _loadRevision) return;
    final household =
        householdResult.fold((failure) => throw failure, (value) => value);
    final members =
        membersResult.fold((failure) => throw failure, (value) => value);
    if (household == null) {
      throw StateError('Household details are unavailable');
    }

    final householdChanged = _householdId != householdId;
    setState(() {
      _householdId = householdId;
      _householdName = household.name;
      _householdType = household.householdType;
      _tasksEnabled = household.tasksEnabled;
      _members = members;
      _hasLoadedOnce = true;
      _loadFailed = false;
      if (householdChanged) _invitationCode = null;
    });
    if (householdChanged || refreshInvitation) {
      unawaited(_loadInvitation(householdId));
    }
  }

  Future<void> _loadInvitation(String householdId) async {
    final previousCode = _invitationCode;
    try {
      final invitation = await ref
          .read(supabaseClientProvider)
          .from('household_invitations')
          .select('code')
          .eq('household_id', householdId)
          .isFilter('used_at', null)
          .order('created_at', ascending: false)
          .limit(1)
          .maybeSingle()
          .timeout(_loadTimeout);
      if (!mounted ||
          _householdId != householdId ||
          _invitationCode != previousCode) {
        return;
      }
      final code = invitation?['code'] as String?;
      if (code != previousCode) setState(() => _invitationCode = code);
    } catch (error) {
      log.w('Could not read active household invitation', error: error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final t = AppLocalizations.of(context);
    return Scaffold(
      backgroundColor: theme.scaffoldBackground,
      appBar: AppBar(
        backgroundColor: theme.scaffoldBackground,
        elevation: 0,
        scrolledUnderElevation: 0,
        title: Text(
          t.settingsSectionHouseholdTitle,
          style: AppTypography.sectionTitle.copyWith(
            color: theme.textPrimary,
          ),
        ),
      ),
      body: SafeArea(
        top: false,
        child: RefreshIndicator(
          onRefresh: _loadData,
          color: theme.primary,
          backgroundColor: theme.surface,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(
              parent: BouncingScrollPhysics(),
            ),
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
            children: [
              if (_householdId != null) ...[
                _buildCombinedHouseholdCard(),
                // Sola en su hogar: puede que alguien ya la haya invitado al
                // suyo. En pareja el acceso también está en Inicio.
                if (_members.length == 1)
                  Center(
                    child: TextButton(
                      onPressed: _showJoinDialog,
                      child: Text(t.setupStartJoin),
                    ),
                  ),
              ] else if (!_hasLoadedOnce)
                const SettingsLoadingCard(height: 220)
              else if (_loadFailed)
                _buildLoadErrorCard()
              else
                _buildNoHouseholdCard(),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _generateNewCode() async {
    final t = AppLocalizations.of(context);
    try {
      final result =
          await ref.read(householdRepositoryProvider).generateInvitationCode();
      if (!mounted) return;

      result.fold(
        (failure) {
          log.e(
            'Household invitation code generation failed',
            error: failure,
          );
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(t.settingsHouseholdCodeGenerateError),
              backgroundColor: AppColors.error,
            ),
          );
        },
        (code) {
          setState(() => _invitationCode = code);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(t.settingsHouseholdCodeGenerated),
              backgroundColor: AppColors.success,
            ),
          );
        },
      );
    } catch (error, stackTrace) {
      log.e(
        'Household invitation code generation threw unexpectedly',
        error: error,
        stackTrace: stackTrace,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(t.settingsHouseholdCodeGenerateError),
          backgroundColor: AppColors.error,
        ),
      );
    }
  }

  void _copyCode() {
    final code = _invitationCode;
    if (code == null) return;
    Clipboard.setData(ClipboardData(text: code));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(AppLocalizations.of(context).settingsHouseholdCodeCopied),
        backgroundColor: AppColors.success,
      ),
    );
  }

  Future<void> _shareViaWhatsApp() async {
    final t = AppLocalizations.of(context);
    final code = _invitationCode;
    if (code == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(t.settingsHouseholdCodeGenerateFirst)),
      );
      return;
    }

    final type = HouseholdType.fromString(_normalizedHouseholdType);
    unawaited(
      ref.read(analyticsServiceProvider).trackInviteSent(
            mode: type.name,
            channel: 'whatsapp',
          ),
    );
    final outcome = await shareInviteViaWhatsApp(t, code: code, type: type);
    if (!mounted || outcome != InviteShareOutcome.copiedFallback) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(t.partnerInviteMessageCopied)),
    );
  }

  Future<void> _showJoinDialog() async {
    if (await showJoinHouseholdFlow(context)) await _loadData();
  }

  Widget _buildCombinedHouseholdCard() {
    final t = AppLocalizations.of(context);
    const typeEmojis = {
      'couple': '💑',
      'family': '👨‍👩‍👧‍👦',
      'friends': '🏠',
      'solo': '👤',
    };
    final normalizedType = _normalizedHouseholdType;
    final typeLabel =
        '${typeEmojis[normalizedType] ?? '🏠'} ${t.setupModeName(normalizedType)}';
    final memberCount = _members.length;
    final currentUserId = ref.read(currentUserIdProvider);
    final isOwner = _members.any(
      (member) =>
          member['user_id'] == currentUserId && member['role'] == 'owner',
    );
    final isAdminQaUser = ref.watch(adminProvider).isAdminUser;
    final currentMember = ref.watch(currentMemberProvider);
    final canManageMemberRoles =
        (currentMember?.canManageHousehold ?? false) || isAdminQaUser;

    // Determinar si mostrar el toggle según tipo de hogar
    // Family NO puede ocultar tareas, los demás SÍ pueden
    final householdType = HouseholdType.fromString(_householdType);
    final showTasksToggle = householdType != HouseholdType.family;

    final members = buildSettingsHouseholdMemberData(
      context: context,
      members: _members,
      currentUserId: currentUserId,
      isAdminQaUser: isAdminQaUser,
      canManageMemberRoles: canManageMemberRoles,
      allowCurrentUserRoleEdit: _householdType != 'family',
      roleLabelBuilder: _getMemberRoleLabel,
      onEditRole: _updateMemberRole,
      onRemoveMember: _confirmRemoveMember,
      onDeleteDummyMember: _confirmDeleteDummyMember,
      isOwner: isOwner,
    );

    return buildSettingsCombinedHouseholdCard(
      context,
      householdName: _householdName ?? t.settingsHouseholdFallbackName,
      householdTypeLabel: typeLabel,
      onEdit: _showEditHouseholdMenu,
      memberCount: memberCount,
      members: members,
      tasksEnabled: _tasksEnabled,
      showTasksToggle: showTasksToggle,
      onTasksEnabledChanged: (showTasksToggle && (isOwner || isAdminQaUser))
          ? _onTasksToggled
          : null,
    );
  }

  void _onTasksToggled(bool enabled) {
    _confirmAndUpdateTasksEnabled(enabled);
  }

  Future<void> _confirmAndUpdateTasksEnabled(bool enabled) async {
    final t = AppLocalizations.of(context);
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(t.financeOnlyConfirmTitle),
        content: Text(
          t.financeOnlyConfirmBody(enabled ? 'enable' : 'disable'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(t.commonCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(t.commonConfirm),
          ),
        ],
      ),
    );

    if (confirm == true) {
      await _updateTasksEnabled(enabled);
    }
  }

  Future<void> _updateTasksEnabled(bool enabled) async {
    final householdId = _householdId;
    if (householdId == null || _tasksEnabled == enabled) return;

    final t = AppLocalizations.of(context);
    setState(() => _isLoading = true);
    try {
      final result = await ref
          .read(householdRepositoryProvider)
          .updateTasksEnabled(householdId, enabled);
      result.fold((failure) => throw failure, (_) {});

      ref.invalidate(currentHouseholdProvider);
      ref.invalidate(householdCapabilitiesProvider);
      ref.invalidate(todayTasksProvider);
      ref.invalidate(tasksProvider);
      ref.invalidate(statsControllerProvider);
      ref.invalidate(recentActivityProvider);

      if (!enabled) {
        ref.read(bottomNavIndexProvider.notifier).setIndex(0);
      }

      if (mounted) {
        setState(() => _tasksEnabled = enabled);
      }
      await _loadData();

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            enabled
                ? t.settingsHouseholdTasksEnabledSnack
                : t.settingsHouseholdFinanceModeSnack,
          ),
          backgroundColor: AppColors.success,
        ),
      );
    } catch (error, stackTrace) {
      log.e(
        'Error updating household tasks visibility',
        error: error,
        stackTrace: stackTrace,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(t.settingsHouseholdUpdateError('$error')),
          backgroundColor: AppColors.error,
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  Future<void> _confirmRemoveMember(String userId, String name) async {
    final theme = context.theme;
    final t = AppLocalizations.of(context);
    final confirm = await showSettingsRemoveMemberDialog(
      context,
      memberName: name,
    );

    if (confirm == true) {
      setState(() => _isLoading = true);
      try {
        final result =
            await ref.read(householdRepositoryProvider).removeMember(userId);
        final failure =
            result.fold<Failure?>((failure) => failure, (_) => null);
        if (failure != null) throw failure;
        // Quitar a alguien anula los códigos abiertos: el que está en pantalla
        // ya no sirve.
        if (mounted) setState(() => _invitationCode = null);
        ref.invalidate(householdMembersProvider);
        await _loadData();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(t.settingsMemberRemoved(name)),
              backgroundColor: theme.success,
            ),
          );
        }
      } catch (error, stackTrace) {
        log.e('Remove member failed', error: error, stackTrace: stackTrace);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(t.settingsMemberRemoveError(name)),
              backgroundColor: AppColors.error,
            ),
          );
        }
      } finally {
        if (mounted) setState(() => _isLoading = false);
      }
    }
  }

  Future<void> _confirmDeleteDummyMember(String userId, String name) async {
    final householdId = _householdId;
    if (householdId == null) return;

    final confirm = await showSettingsDeleteDummyMemberDialog(
      context,
      memberName: name,
    );

    if (confirm != true) return;

    setState(() => _isLoading = true);
    try {
      final result =
          await ref.read(householdRepositoryProvider).qaDeleteDummyMember(
                householdId: householdId,
                userId: userId,
              );

      result.fold(
        (failure) => throw failure,
        (_) {},
      );

      ref.invalidate(householdMembersProvider);
      await _loadData();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Dummy QA eliminado: $name'),
          backgroundColor: AppColors.success,
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('No pudimos eliminar el dummy: $e'),
          backgroundColor: AppColors.error,
          behavior: SnackBarBehavior.floating,
        ),
      );
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _showRenameHouseholdDialog() async {
    final t = AppLocalizations.of(context);
    final newName = await showSettingsRenameHouseholdDialog(
      context,
      initialName: _householdName,
    );

    if (newName == null || newName.isEmpty || newName == _householdName) return;

    try {
      final hId = _householdId;
      if (hId == null) return;

      await ref
          .read(supabaseClientProvider)
          .from('households')
          .update({'name': newName})
          .eq('id', hId)
          .select('id')
          .single();
      if (!mounted) return;
      ref.invalidate(currentHouseholdProvider);

      setState(() => _householdName = newName);
      unawaited(_loadData());
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(t.settingsHouseholdRenamed),
          backgroundColor: AppColors.success,
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(t.commonErrorWithDetails('$e')),
            backgroundColor: AppColors.error,
          ),
        );
      }
    }
  }

  String _getMemberRoleLabel(Map<String, dynamic> member, String? role) {
    final t = AppLocalizations.of(context);
    if (_householdType == 'family') {
      return _memberTypeLabel(
        _memberTypeFromRaw(member['member_type'] as String?),
        t,
      );
    }

    final displayRole = member['display_role'] as String?;
    if (displayRole != null && displayRole.isNotEmpty) {
      return displayRole;
    }
    if (role == 'owner') return t.settingsMemberRoleOwner;
    return switch (_householdType) {
      'couple' => t.settingsMemberRoleCouple,
      'friends' => t.settingsMemberRoleFriends,
      _ => t.settingsMemberRoleDefault,
    };
  }

  Future<void> _updateMemberRole(Map<String, dynamic> member) async {
    if (_householdType == 'family') {
      await _updateFamilyMemberType(member);
      return;
    }

    final theme = context.theme;
    final t = AppLocalizations.of(context);
    final userId = member['user_id'];
    final currentLabel = member['display_role'] ?? '';
    // La rama family no llega acá (va por _updateFamilyMemberType arriba).
    final suggestions = switch (_householdType) {
      'couple' => t.settingsRoleSuggestionsCouple.split(','),
      'friends' => t.settingsRoleSuggestionsFriends.split(','),
      _ => const <String>[],
    };

    final ctrl = TextEditingController(text: currentLabel);

    final String? newRole = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.lg),
        ),
        title: Text(
          t.settingsAssignRoleTitle,
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: ctrl,
              autofocus: true,
              textCapitalization: TextCapitalization.words,
              decoration: InputDecoration(
                labelText:
                    t.settingsAssignRoleFieldLabel(_normalizedHouseholdType),
                filled: true,
                fillColor: theme.primary.withValues(alpha: 0.05),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(AppRadii.sm),
                ),
              ),
            ),
            if (suggestions.isNotEmpty) ...[
              const SizedBox(height: 16),
              Text(
                t.settingsAssignRoleSuggestionsLabel,
                style: AppTypography.caption.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: suggestions
                    .map(
                      (s) => ActionChip(
                        label: Text(
                          s,
                          style: AppTypography.caption.copyWith(
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        onPressed: () => ctrl.text = s,
                      ),
                    )
                    .toList(),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(t.commonCancel),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: Text(t.commonConfirm),
          ),
        ],
      ),
    );

    if (newRole == null || newRole == currentLabel) return;

    try {
      setState(() => _isLoading = true);
      final repo = ref.read(householdRepositoryProvider);
      final result = await repo.updateMemberDisplayRole(userId, newRole);

      result.fold(
        (l) => throw l,
        (r) {
          if (mounted) {
            setState(() {
              member['display_role'] = newRole;
            });
            // El resto de la app (home, sheets de detalle) lee el rol desde
            // householdMembersProvider; sin esto quedaba el rol viejo.
            ref.invalidate(householdMembersProvider);
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(t.settingsHouseholdRoleUpdated),
                backgroundColor: AppColors.success,
              ),
            );
          }
        },
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(t.commonErrorWithDetails('$e')),
            backgroundColor: AppColors.error,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _updateFamilyMemberType(Map<String, dynamic> member) async {
    final t = AppLocalizations.of(context);
    final theme = context.theme;
    final userId = member['user_id'] as String?;
    if (userId == null || userId.isEmpty) return;

    final userData = (member['users'] is Map) ? member['users'] as Map : {};
    final name = (userData['full_name'] as String?) ??
        (userData['email'] as String?)?.split('@').first ??
        t.settingsHouseholdMemberFallbackName;
    final currentType = _memberTypeFromRaw(member['member_type'] as String?);
    final current = FamilyRoleOption.fromMember(
      displayRole: member['display_role'] as String?,
      type: currentType,
    );
    final options = _familyRoleOptionsFor(currentType);

    final selected = await AppSheet.show<FamilyRoleOption>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (context) => Container(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.78,
        ),
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 24),
        decoration: BoxDecoration(
          color: theme.background,
          borderRadius:
              const BorderRadius.vertical(top: Radius.circular(AppRadii.xxl)),
        ),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                t.membersRolePickerTitle(name),
                style: AppTypography.sectionTitle.copyWith(
                  color: theme.textPrimary,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                t.membersRolePickerSubtitle,
                style: AppTypography.caption.copyWith(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  height: 1.35,
                  color: theme.textSecondary,
                ),
              ),
              const SizedBox(height: 16),
              Flexible(
                child: SingleChildScrollView(
                  physics: const BouncingScrollPhysics(),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final option in options)
                        _buildMemberTypeOption(option, current, theme, t),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    if (selected == null || selected == current) return;

    try {
      setState(() => _isLoading = true);
      final repo = ref.read(householdRepositoryProvider);
      final result = await repo.updateMemberType(
        userId,
        selected.memberType.name,
        displayRole: selected.displayRole,
      );

      result.fold(
        (failure) => throw failure,
        (_) {
          if (mounted) {
            setState(() {
              member['member_type'] = selected.memberType.name;
              member['display_role'] = selected.displayRole;
            });
            ref.invalidate(householdMembersProvider);
            ref.invalidate(currentHouseholdProvider);
            ref.invalidate(familyMemberDashboardProvider);
            ref.invalidate(homeBootstrapProvider);
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(t.membersRoleUpdated),
                backgroundColor: AppColors.success,
              ),
            );
          }
        },
      );
    } catch (e, stack) {
      await ref.read(adminRpcServiceProvider).logApplicationError(
        message: 'Family member role update failed',
        stackTrace: stack.toString(),
        context: {
          'source': 'settings_update_family_member_type',
          'household_type': _householdType,
          'member_user_id': userId,
          'member_name': name,
          'current_member_type': currentType.name,
          'selected_member_type': selected.memberType.name,
          'error': e.toString(),
        },
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(t.membersRoleUpdateError),
            backgroundColor: AppColors.error,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Widget _buildMemberTypeOption(
    FamilyRoleOption option,
    FamilyRoleOption? current,
    AppThemeColors theme,
    AppLocalizations t,
  ) {
    final isCurrent = option == current;
    final subtitle = switch (option.memberType) {
      MemberType.parent ||
      MemberType.guardian =>
        t.membersRoleParentGuardianDesc,
      MemberType.teen => t.membersRoleTeenDesc,
      MemberType.child => t.membersRoleChildDesc,
    };

    return InkWell(
      onTap: () => Navigator.pop(context, option),
      borderRadius: BorderRadius.circular(AppRadii.md),
      child: Container(
        margin: const EdgeInsets.only(bottom: AppSpacing.xs),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: isCurrent
              ? theme.primary.withValues(alpha: 0.08)
              : theme.surfaceContainer,
          borderRadius: BorderRadius.circular(AppRadii.md),
          border: Border.all(
            color: isCurrent
                ? theme.primary.withValues(alpha: 0.4)
                : theme.divider.withValues(alpha: 0.1),
          ),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    option.label(t),
                    style: AppTypography.cardTitle.copyWith(
                      fontSize: 15,
                      color: theme.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: AppTypography.caption.copyWith(
                      fontWeight: FontWeight.w500,
                      color: theme.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            if (isCurrent)
              Icon(Icons.check_rounded, color: theme.primary, size: 20),
          ],
        ),
      ),
    );
  }

  String _memberTypeLabel(MemberType type, AppLocalizations t) {
    return switch (type) {
      MemberType.parent => t.membersRoleParent,
      MemberType.guardian => t.membersRoleGuardian,
      MemberType.teen => t.membersRoleTeen,
      MemberType.child => t.membersRoleChild,
    };
  }

  void _showEditHouseholdMenu() {
    showSettingsEditHouseholdMenu(
      context,
      householdName: _householdName ??
          AppLocalizations.of(context).settingsHouseholdFallbackName,
      invitationCode: _invitationCode,
      householdType: _householdType,
      onEditName: _showRenameHouseholdDialog,
      onInvitationCode: _showInvitationCodeSheet,
      onCoupleSplit: () {
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (context) => const CoupleSplitStrategyScreen(),
          ),
        );
      },
    );
  }

  void _showInvitationCodeSheet() {
    showSettingsInvitationCodeSheet(
      context,
      invitationCode: _invitationCode,
      onShareWhatsApp: _shareViaWhatsApp,
      onCopyCode: _copyCode,
      onGenerateCode: (refreshSheet) async {
        refreshSheet();
        await _generateNewCode();
        refreshSheet();
      },
    );
  }

  Widget _buildNoHouseholdCard() {
    return SettingsNoHouseholdCard(
      onJoin: _showJoinDialog,
    );
  }

  /// Card de error con retry: un fallo de red no debe mostrar el empty state
  /// de "unite con un código" a alguien que sí tiene hogar.
  Widget _buildLoadErrorCard() {
    final theme = context.theme;
    final t = AppLocalizations.of(context);
    return Container(
      padding: const EdgeInsets.all(AppSpacing.xl),
      decoration: BoxDecoration(
        color: theme.surface,
        borderRadius: BorderRadius.circular(AppRadii.xxl),
        border: Border.all(color: theme.border.withValues(alpha: 0.5)),
      ),
      child: Column(
        children: [
          Icon(
            Icons.wifi_off_rounded,
            size: 40,
            color: theme.textMuted,
          ),
          const SizedBox(height: 16),
          Text(
            t.settingsHouseholdLoadError,
            textAlign: TextAlign.center,
            style: AppTypography.body.copyWith(
              fontWeight: FontWeight.w600,
              height: 1.4,
              color: theme.textSecondary,
            ),
          ),
          const SizedBox(height: 20),
          OutlinedButton.icon(
            onPressed: _loadData,
            icon: const Icon(Icons.refresh_rounded, size: 18),
            label: Text(t.commonRetry),
            style: OutlinedButton.styleFrom(
              foregroundColor: theme.primary,
              side: BorderSide(color: theme.primary),
            ),
          ),
        ],
      ),
    );
  }

  List<FamilyRoleOption> _familyRoleOptionsFor(MemberType currentType) {
    return switch (currentType) {
      MemberType.child || MemberType.teen => const [
          FamilyRoleOption.teen,
          FamilyRoleOption.son,
          FamilyRoleOption.daughter,
        ],
      MemberType.parent || MemberType.guardian => const [
          FamilyRoleOption.father,
          FamilyRoleOption.mother,
          FamilyRoleOption.guardianMale,
          FamilyRoleOption.guardianFemale,
        ],
    };
  }

  MemberType _memberTypeFromRaw(String? rawType) {
    return MemberType.values.firstWhere(
      (value) => value.name == rawType,
      orElse: () => MemberType.parent,
    );
  }
}
