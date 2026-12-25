import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:homesync_client/core/errors/failures.dart';
import 'package:homesync_client/core/providers/core_providers.dart';
import 'package:homesync_client/core/services/logger_service.dart';
import 'package:homesync_client/core/theme/app_design_tokens.dart';
import 'package:homesync_client/core/theme/app_theme_extension.dart';
import 'package:homesync_client/features/household/data/repositories/supabase_household_repository.dart';
import 'package:homesync_client/features/household/presentation/providers/household_providers.dart';
import 'package:homesync_client/features/household/presentation/providers/household_usecase_providers.dart';
import 'package:homesync_client/features/household/presentation/utils/invite_code_formatter.dart';
import 'package:homesync_client/l10n/generated/app_localizations.dart';
import 'package:homesync_client/shared/widgets/app_snack_bar.dart';

/// El hogar que la persona dejaría al unirse a otro.
///
/// El servidor lo borra con todo su contenido si no queda nadie más, así que
/// hay que avisarlo antes y no después.
@immutable
class HouseholdBeingLeft {
  final String? name;

  /// null cuando no se pudo averiguar cuánta gente hay.
  final int? memberCount;

  const HouseholdBeingLeft({this.name, this.memberCount});

  /// Hay otras personas confirmadas: el hogar sigue existiendo.
  bool get staysAlive => (memberCount ?? 0) > 1;
}

/// Unirse a otro hogar desde adentro de la app: pide el código, avisa qué pasa
/// con el hogar actual y refresca lo que depende de él. Devuelve true si se
/// unió.
Future<bool> showJoinHouseholdFlow(BuildContext context) async {
  // El contenedor sobrevive a la pantalla que abrió el diálogo: al cambiar de
  // hogar, esa tarjeta puede desmontarse antes de terminar.
  final container = ProviderScope.containerOf(context, listen: false);
  final joined = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => JoinHouseholdDialog(
      loadCurrentHousehold: () => _loadCurrentHousehold(container),
      onJoin: (code) async {
        final result =
            await container.read(joinHouseholdUseCaseProvider).call(code);
        return result.fold((failure) => failure, (_) => null);
      },
    ),
  );
  if (joined != true) return false;

  unawaited(
    container
        .read(analyticsServiceProvider)
        .trackInviteAccepted(mode: 'switched'),
  );
  container
    ..invalidate(householdIdProvider)
    ..invalidate(userProfileProvider)
    ..invalidate(currentHouseholdProvider)
    ..invalidate(userBalanceProvider)
    ..invalidate(householdMembersProvider)
    ..invalidate(memberOnboardingProvider);

  if (context.mounted) {
    AppSnackBar.show(
      context,
      message: AppLocalizations.of(context).settingsHouseholdJoinSuccess,
      type: AppSnackBarType.success,
    );
  }
  return true;
}

Future<HouseholdBeingLeft?> _loadCurrentHousehold(
  ProviderContainer container,
) async {
  final householdId = await container.read(householdIdProvider.future);
  if (householdId == null) return null;

  // Se consulta al servidor y no a lo que haya en memoria: alguien pudo
  // sumarse o irse desde que se abrió la app.
  final repository = container.read(householdRepositoryProvider);
  final (household, members) = await (
    repository.getHousehold(householdId),
    repository.getHouseholdMembersRaw(
      householdId: householdId,
      viewerUserId: container.read(currentUserIdProvider),
    ),
  ).wait;
  final count = members.fold<int?>((_) => null, (list) => list.length);
  return HouseholdBeingLeft(
    name: household.fold((_) => null, (value) => value?.name),
    memberCount: count == 0 ? null : count,
  );
}

/// Texto para el rechazo de un código, según el motivo que dio el servidor.
String joinHouseholdErrorMessage(AppLocalizations t, Failure failure) {
  final reason = failure is JoinHouseholdFailure ? failure.reason : null;
  return switch (reason) {
    'invalid_code' => t.joinHouseholdInvalidCode,
    'already_member' => t.joinHouseholdAlreadyMember,
    'household_full' => t.joinHouseholdFull,
    _ => t.setupJoinHouseholdError,
  };
}

class JoinHouseholdDialog extends StatefulWidget {
  static const _lookupTimeout = Duration(seconds: 6);

  /// El hogar actual, o null si la persona no está en ninguno.
  final Future<HouseholdBeingLeft?> Function() loadCurrentHousehold;

  /// Devuelve null si se unió, o el motivo del rechazo.
  final Future<Failure?> Function(String code) onJoin;

  const JoinHouseholdDialog({
    super.key,
    required this.loadCurrentHousehold,
    required this.onJoin,
  });

  @override
  State<JoinHouseholdDialog> createState() => _JoinHouseholdDialogState();
}

class _JoinHouseholdDialogState extends State<JoinHouseholdDialog> {
  final _codeController = TextEditingController();
  String? _errorText;
  bool _isLoading = false;

  @override
  void dispose() {
    _codeController.dispose();
    super.dispose();
  }

  Future<HouseholdBeingLeft?> _currentHousehold() async {
    try {
      return await widget
          .loadCurrentHousehold()
          .timeout(JoinHouseholdDialog._lookupTimeout);
    } catch (error, stackTrace) {
      log.w(
        'Join household: current household lookup failed',
        error: error,
        stackTrace: stackTrace,
      );
      // Sin datos se avisa igual, con el texto que cubre los dos casos.
      return const HouseholdBeingLeft();
    }
  }

  Future<void> _join() async {
    if (_isLoading) return;
    final t = AppLocalizations.of(context);
    final code = _codeController.text.trim().toUpperCase();
    if (code.length != 6) {
      setState(() => _errorText = t.settingsHouseholdJoinCodeLength);
      return;
    }

    setState(() {
      _isLoading = true;
      _errorText = null;
    });

    final current = await _currentHousehold();
    if (!mounted) return;
    if (current != null) {
      setState(() => _isLoading = false);
      final accepted = await _confirmLeaving(context, current);
      if (!mounted || !accepted) return;
      setState(() => _isLoading = true);
    }

    Failure? failure;
    try {
      failure = await widget.onJoin(code);
    } catch (error, stackTrace) {
      log.e('Join household failed', error: error, stackTrace: stackTrace);
      failure = const ServerFailure('join_household_failed');
    }
    if (!mounted) return;
    if (failure == null) {
      Navigator.pop(context, true);
      return;
    }
    setState(() {
      _isLoading = false;
      _errorText = joinHouseholdErrorMessage(t, failure!);
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final t = AppLocalizations.of(context);
    return AlertDialog(
      backgroundColor: theme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.lg),
      ),
      title: Row(
        children: [
          Icon(Icons.login_rounded, color: theme.primary, size: 22),
          const SizedBox(width: 10),
          Expanded(child: Text(t.settingsHouseholdJoinDialogTitle)),
        ],
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            t.settingsHouseholdJoinDialogBody,
            style: AppTypography.body.copyWith(
              fontWeight: FontWeight.w400,
              color: theme.textSecondary,
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _codeController,
            textAlign: TextAlign.center,
            enabled: !_isLoading,
            style: AppTypography.screenTitle.copyWith(
              fontSize: 28,
              letterSpacing: 10,
              color: theme.primary,
            ),
            maxLength: 6,
            inputFormatters: const [InviteCodeFormatter()],
            onChanged: (_) {
              if (_errorText != null) setState(() => _errorText = null);
            },
            onSubmitted: (_) => _join(),
            decoration: InputDecoration(
              counterText: '',
              hintText: 'ABC123',
              hintStyle: AppTypography.body.copyWith(
                fontSize: 22,
                fontWeight: FontWeight.w400,
                letterSpacing: 4,
                color: theme.textMuted,
              ),
              filled: true,
              fillColor: theme.primary.withValues(alpha: 0.05),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide(color: theme.primary, width: 2),
              ),
              errorText: _errorText,
              errorMaxLines: 3,
            ),
            textCapitalization: TextCapitalization.characters,
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: _isLoading ? null : () => Navigator.pop(context, false),
          child: Text(t.commonCancel),
        ),
        ElevatedButton(
          onPressed: _isLoading ? null : _join,
          style: ElevatedButton.styleFrom(
            backgroundColor: theme.primary,
            foregroundColor: Colors.white,
            minimumSize: const Size(100, 48),
          ),
          child: _isLoading
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    color: Colors.white,
                    strokeWidth: 2,
                  ),
                )
              : Text(
                  t.settingsHouseholdJoinDialogConfirm,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
        ),
      ],
    );
  }
}

Future<bool> _confirmLeaving(
  BuildContext context,
  HouseholdBeingLeft current,
) async {
  final theme = context.theme;
  final t = AppLocalizations.of(context);
  final trimmed = current.name?.trim() ?? '';
  final name = trimmed.isEmpty ? t.joinHouseholdUnnamed : trimmed;
  final shared = current.staysAlive;

  final accepted = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: theme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.xl),
      ),
      title: Text(
        shared || current.memberCount == null
            ? t.joinHouseholdLeaveSharedTitle
            : t.joinHouseholdLeaveAloneTitle,
        style: const TextStyle(fontWeight: FontWeight.w900),
      ),
      content: Text(
        switch (current.memberCount) {
          null => t.joinHouseholdLeaveUnknownBody,
          _ when shared => t.joinHouseholdLeaveSharedBody(name),
          _ => t.joinHouseholdLeaveAloneBody(name),
        },
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: Text(t.commonCancel),
        ),
        ElevatedButton(
          onPressed: () => Navigator.pop(ctx, true),
          style: ElevatedButton.styleFrom(
            backgroundColor: shared ? theme.primary : theme.error,
            foregroundColor: Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppRadii.sm),
            ),
            minimumSize: const Size(100, 48),
          ),
          child: Text(
            shared || current.memberCount == null
                ? t.joinHouseholdLeaveSharedConfirm
                : t.joinHouseholdLeaveAloneConfirm,
          ),
        ),
      ],
    ),
  );
  return accepted ?? false;
}
