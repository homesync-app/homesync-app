import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:homesync_client/core/providers/core_providers.dart';
import 'package:homesync_client/core/providers/currency_provider.dart';
import 'package:homesync_client/core/providers/parent_mode_provider.dart';
import 'package:homesync_client/core/providers/premium_provider.dart';
import 'package:homesync_client/core/services/logger_service.dart';
import 'package:homesync_client/core/services/ocr_log_service.dart';
import 'package:homesync_client/core/services/receipt_scan_service.dart';
import 'package:homesync_client/core/theme/app_colors.dart';
import 'package:homesync_client/core/theme/app_design_tokens.dart';
import 'package:homesync_client/core/theme/app_spacing.dart';
import 'package:homesync_client/core/theme/app_theme_extension.dart';
import 'package:homesync_client/core/theme/category_mapping.dart';
import 'package:homesync_client/core/utils/amount_input.dart';
import 'package:homesync_client/core/utils/app_haptics.dart';
import 'package:homesync_client/core/utils/date_extensions.dart';
import 'package:homesync_client/core/utils/receipt_matcher.dart';
import 'package:homesync_client/features/expenses/domain/models/expense_model.dart';
import 'package:homesync_client/features/expenses/domain/models/receipt_scan_result.dart';
import 'package:homesync_client/features/expenses/domain/repositories/expense_repository.dart';
import 'package:homesync_client/features/expenses/domain/utils/expense_dates.dart';
import 'package:homesync_client/features/expenses/presentation/providers/expense_detail_cache.dart';
import 'package:homesync_client/features/expenses/presentation/providers/expense_provider.dart';
import 'package:homesync_client/features/expenses/presentation/providers/finance_refresh.dart';
import 'package:homesync_client/features/expenses/presentation/providers/movement_memory_provider.dart';
import 'package:homesync_client/features/expenses/presentation/providers/pool_provider.dart';
import 'package:homesync_client/features/expenses/presentation/utils/budget_alert.dart';
import 'package:homesync_client/features/expenses/presentation/utils/expense_actions.dart';
import 'package:homesync_client/features/expenses/presentation/utils/finance_localization.dart';
import 'package:homesync_client/features/expenses/presentation/utils/movement_memory.dart';
import 'package:homesync_client/features/expenses/presentation/widgets/new_items_suggestion_banner.dart';
import 'package:homesync_client/features/household/domain/models/household_capabilities.dart';
import 'package:homesync_client/features/household/domain/models/member.dart';
import 'package:homesync_client/features/household/presentation/providers/household_providers.dart';
import 'package:homesync_client/features/shopping/domain/models/shopping_model.dart';
import 'package:homesync_client/features/shopping/presentation/providers/shopping_provider.dart';
import 'package:homesync_client/l10n/generated/app_localizations.dart';
import 'package:homesync_client/shared/widgets/animated_press.dart';
import 'package:homesync_client/shared/widgets/app_shake.dart';
import 'package:homesync_client/shared/widgets/app_sheet.dart';
import 'package:homesync_client/shared/widgets/app_snack_bar.dart';
import 'package:homesync_client/shared/widgets/app_state_views.dart';
import 'package:homesync_client/shared/widgets/inline_error_banner.dart';
import 'package:homesync_client/shared/widgets/premium_paywall.dart';
import 'package:homesync_client/shared/widgets/user_avatar.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import 'allowance_sheet.dart';
import 'expense_category_matcher.dart';
import 'expense_form_components.dart';
import 'expense_form_data.dart';
import 'expense_form_selectors.dart';
import 'expense_shopping_components.dart';
import 'expense_split_builder.dart';
import 'expense_split_components.dart';
import 'expense_split_state.dart';

part 'expense_form_sheet_builders.dart';

class ExpenseFormSheet extends ConsumerStatefulWidget {
  final ExpenseModel? expense;

  /// Usa [expense] como plantilla de un movimiento nuevo, con fecha de hoy.
  final bool asCopy;
  final bool defaultOnlyMe;
  final bool triggerScanOnOpen;
  final ValueChanged<bool?>? onCloseWithResult;

  const ExpenseFormSheet({
    super.key,
    this.expense,
    this.asCopy = false,
    this.defaultOnlyMe = false,
    this.triggerScanOnOpen = false,
    this.onCloseWithResult,
  });

  @override
  ConsumerState<ExpenseFormSheet> createState() => _ExpenseFormSheetState();

  static Future<void> show(
    BuildContext context, {
    ExpenseModel? expense,
    bool asCopy = false,
    bool defaultOnlyMe = false,
    bool triggerScanOnOpen = false,
  }) async {
    final t = AppLocalizations.of(context);
    final deleted = await AppSheet.show<bool>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => Align(
        alignment: Alignment.bottomCenter,
        child: FractionallySizedBox(
          heightFactor: 0.92,
          child: ExpenseFormSheet(
            expense: expense,
            asCopy: asCopy,
            defaultOnlyMe: defaultOnlyMe,
            triggerScanOnOpen: triggerScanOnOpen,
            onCloseWithResult: (result) {
              Navigator.of(sheetContext).pop(result);
            },
          ),
        ),
      ),
    );
    if (deleted == true && context.mounted) {
      AppSnackBar.show(
        context,
        message: t.expensesDeletedSnack,
        type: AppSnackBarType.success,
      );
    }
  }
}

enum _ShoppingRevealPhase { idle, preparing, revealing, revealed }

class _ExpenseFormSheetState extends ConsumerState<ExpenseFormSheet> {
  final _formKey = GlobalKey<FormState>();
  final _formScrollController = ScrollController();
  final _shoppingSectionKey = GlobalKey();
  // Incremented on failed validation to play the error shake (see AppShake).
  int _shakeTrigger = 0;
  bool _isLoading = false;
  bool _showSuccessState = false;
  // Surfaced INLINE (not via a snackbar that would hide behind the sheet).
  String? _errorMessage;
  bool _isIncome = false;
  Map<String, dynamic>? _selectedCategory;

  // Form fields
  DateTime _selectedDate = DateTime.now();
  String _paidByUserId = '';

  /// Fondo de gasto seleccionado (modo convivencia); null = sin fondo.
  String? _selectedPoolId;
  final _amountController = TextEditingController();
  final _titleController = TextEditingController();

  // Lo que la persona eligió a mano ya no lo cambia el título.
  bool _typePicked = false;
  bool _categoryPicked = false;
  // El listener del título también salta al mover el cursor.
  String _lastMatchedTitle = '';

  /// Movimiento anterior que se tomó como base desde las sugerencias.
  LearnedMovement? _appliedMemory;
  String _appliedToken = '';

  /// Partes del reparto fijo sugerido: siguen al monto hasta que se tocan.
  Map<String, double>? _suggestedShares;

  // Shopping items integration
  final Set<ShoppingItemModel> _selectedShoppingItems = {};
  bool _isScanningReceipt = false;
  ReceiptScanResult? _scanResult;
  List<String> _unmatchedOcrItems = [];
  final Set<ShoppingItemModel> _ocrMatchedShoppingItems = {};
  int _amountRevealEpoch = 0;
  int _shoppingRevealEpoch = 0;
  _ShoppingRevealPhase _shoppingRevealPhase = _ShoppingRevealPhase.idle;
  bool _waitForAmountRevealBeforeShopping = false;
  bool _userTouchedScrollAfterScan = false;
  bool _isAutoScrollingToShopping = false;

  // Telemetría OCR: id de la fila de log para asociar matcher_result + user_action.
  String? _ocrLogId;
  bool _ocrConfirmed = false;
  // El OCR leyó con baja confianza → borde ámbar en el monto hasta que el
  // usuario lo edite/revise.
  bool _ocrAmountUncertain = false;
  // El matcher corre apenas llega el scan, pero el id del log se inserta en
  // paralelo y puede no estar listo todavía. Guardamos el resultado del matcher
  // acá y lo flusheamos en cuanto ambos (id + resultado) estén disponibles, sin
  // importar cuál gane la carrera. Sin esto, matcher_result quedaba null en el
  // panel admin (match/nuevos/sin/drop todos en 0).
  Map<String, dynamic>? _pendingMatcherResult;

  // Split logic
  SplitType _splitMode = SplitType.equal;
  // Reparto elegido antes de pasar a "Ingreso", para devolverlo al volver.
  SplitType? _splitModeBeforeIncome;
  Set<String> _selectedMembersForSplit = {}; // For 'equal'
  late final ExpenseFixedSplitManager _fixedSplitManager;
  final List<Map<String, dynamic>> _expenseCategories =
      buildExpenseCategories();
  final List<Map<String, dynamic>> _incomeCategories = buildIncomeCategories();

  List<Map<String, dynamic>> get _currentCategories =>
      _isIncome ? _incomeCategories : _expenseCategories;

  /// El movimiento que se está editando; null si es nuevo o una copia.
  ExpenseModel? get _editing => widget.asCopy ? null : widget.expense;

  // Una sola clave por formulario abierto: si guardar falla a mitad de camino
  // (o se corta la conexión) y se reintenta, el servidor cae sobre el mismo
  // gasto en vez de duplicarlo.
  final String _requestId = const Uuid().v4();

  List<MemberModel> _financeMembers(List<MemberModel> members) {
    final caps = ref.read(householdCapabilitiesProvider);
    if (caps.type != HouseholdType.family) return members;

    final adults = members.where((member) => member.isAdult).toList();
    return adults.isNotEmpty ? adults : members;
  }

  /// Quiénes pueden figurar como pagador: los que reparten, más quien está
  /// cargando el gasto (un adolescente en familia no reparte, pero paga lo
  /// suyo) y quien ya figuraba al editar.
  List<MemberModel> _payerCandidates(List<MemberModel> members) {
    final splitters = _financeMembers(members);
    final currentUserId = ref.read(currentUserIdProvider);
    return members
        .where(
          (m) =>
              splitters.contains(m) ||
              m.userId == currentUserId ||
              m.userId == _paidByUserId,
        )
        .toList();
  }

  @override
  void initState() {
    super.initState();
    _selectedCategory = _expenseCategories.first;
    _titleController.addListener(_onTitleChanged);
    _fixedSplitManager = ExpenseFixedSplitManager(
      formatAmount: _formatInputAmount,
      parseAmount: _parseFormattedAmount,
      readTotalInput: () => _amountController.text,
      onStateChanged: () => setState(() {}),
      isMounted: () => mounted,
    );

    if (widget.expense != null) {
      _isIncome = widget.expense!.type == 'income';
      _loadExpenseData(widget.expense!);
    } else if (widget.defaultOnlyMe) {
      _splitMode = SplitType.personal;
    }

    if (widget.expense == null) {
      _initializeDefaultSelections();
    }

    if (widget.triggerScanOnOpen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _scanReceipt(ImageSource.camera);
      });
    }
  }

  @override
  void dispose() {
    // Si hubo scan y el usuario cerró sin confirmar, lo marcamos como cancelled.
    if (_ocrLogId != null && !_ocrConfirmed) {
      OcrLogService(Supabase.instance.client).updateUserAction(
        logId: _ocrLogId!,
        action: 'cancelled',
      );
    }
    _titleController.removeListener(_onTitleChanged);
    _formScrollController.dispose();
    _amountController.dispose();
    _titleController.dispose();
    _fixedSplitManager.dispose();
    super.dispose();
  }

  void _onTitleChanged() {
    if (widget.expense != null) return; // Ya trae su categoría
    final title = _titleController.text;
    if (title == _lastMatchedTitle) return;
    _lastMatchedTitle = title;

    if (_appliedMemory != null) {
      // Agregar algo al título sugerido ("Cena" → "Cena con Ana") conserva lo
      // que trajo; escribir otra cosa vuelve a empezar.
      if (normalizeFinanceToken(title).startsWith(_appliedToken)) {
        setState(() {});
        return;
      }
      _appliedMemory = null;
    }
    setState(_matchCategoryFromTitle);
  }

  /// Deduce tipo y categoría del título, siempre desde cero: así, lo que
  /// sugirió una palabra a medio escribir no queda pegado.
  void _matchCategoryFromTitle() {
    if (_categoryPicked) return;
    final title = _titleController.text;
    final isIncome = _typePicked && _isIncome;
    final categories = isIncome ? _incomeCategories : _expenseCategories;
    // Un título que no reconocemos va a "Otros", no a la primera de la lista.
    final useFirst = title.trim().isEmpty || _selectedShoppingItems.isNotEmpty;

    final match = resolveExpenseCategoryMatch(
      title: title,
      isIncome: isIncome,
      expenseCategories: _expenseCategories,
      incomeCategories: _incomeCategories,
      selectedCategory: useFirst
          ? categories.first
          : categories.firstWhere((c) => c['id'] == 'other'),
      canSwitchType: !_typePicked,
      memory: ref.read(movementMemoryProvider),
    );

    _setIncome(match.isIncome);
    _selectedCategory = match.selectedCategory;
  }

  /// Completa el formulario como la última vez que se cargó ese movimiento. El
  /// monto solo si todavía no se escribió uno.
  Future<void> _applyMemory(LearnedMovement movement, String title) async {
    final category =
        (movement.isIncome ? _incomeCategories : _expenseCategories)
            .where((c) => c['id'] == movement.category)
            .firstOrNull;
    setState(() {
      _appliedMemory = movement;
      _appliedToken = normalizeFinanceToken(title);
      _suggestedShares = null;
      _setIncome(movement.isIncome);
      _lastMatchedTitle = title;
      _titleController.value = TextEditingValue(
        text: title,
        selection: TextSelection.collapsed(offset: title.length),
      );
      if (category != null) _selectedCategory = category;
      if (_parseFormattedAmount(_amountController.text) <= 0) {
        _amountController.text = _formatInputAmount(movement.amount);
      }
    });
    FocusManager.instance.primaryFocus?.unfocus();
    await _applyMemorySplit(movement);
  }

  Future<void> _applyMemorySplit(LearnedMovement movement) async {
    final mode = movement.splitType;
    if (movement.isIncome ||
        mode == null ||
        !_shouldShowSplitControls(ref.read(householdCapabilitiesProvider))) {
      return;
    }
    // "Invito yo" o "solo yo" de otra persona no dicen cómo reparto yo.
    if (mode == SplitType.gift || mode == SplitType.personal) {
      if (movement.payerId != ref.read(currentUserIdProvider)) return;
      setState(() => _splitMode = mode);
      return;
    }

    final cache = ref.read(expenseDetailCacheProvider.notifier);
    await cache.prefetch([movement.expenseId]);
    if (!mounted || _appliedMemory != movement) return;
    final splits =
        ref.read(expenseDetailCacheProvider)[movement.expenseId]?.splits;
    final members =
        _financeMembers(ref.read(householdMembersProvider).value ?? const []);
    final memberIds = {for (final m in members) m.userId};
    final shares = {
      for (final split in splits ?? const <ExpenseSplitModel>[])
        if (split.amount > 0 && memberIds.contains(split.userId))
          split.userId: split.amount,
    };

    // Si alguien ya no está en el hogar, ese reparto no sirve de referencia.
    if (shares.isEmpty || shares.length != (splits?.length ?? 0)) return;
    setState(() {
      if (mode == SplitType.equal) {
        _splitMode = SplitType.equal;
        _selectedMembersForSplit = shares.keys.toSet();
      } else if (shares.length > 1) {
        _splitMode = SplitType.fixed;
        _suggestedShares = shares;
        _fitSuggestedShares();
      }
    });
  }

  /// Reparte el monto actual en la misma proporción que la última vez.
  void _fitSuggestedShares() {
    final shares = _suggestedShares;
    if (shares == null || _splitMode != SplitType.fixed) return;
    _fixedSplitManager.seedAmounts(
      splitInProportion(_parseFormattedAmount(_amountController.text), shares),
    );
  }

  void _loadExpenseData(ExpenseModel exp) {
    _titleController.text = exp.title;
    // Written in the field's own format: `toString()` gave `1500.0`, which
    // saving read back as 15000.
    _amountController.text = _amountFormat.format(exp.amount);
    if (exp.category != null) {
      _selectedCategory = _currentCategories.firstWhere(
        (c) => c['id'] == exp.category,
        orElse: () => _currentCategories.last,
      );
    }
    _selectedDate = widget.asCopy ? DateTime.now() : exp.paidAt;
    _paidByUserId = exp.paidBy;
    _selectedPoolId = exp.poolId;

    if (exp.splitType != null) {
      _splitMode = SplitType.values.firstWhere(
        (e) => e.name == exp.splitType,
        orElse: () => SplitType.equal,
      );
    }

    if (exp.splits != null) {
      final splits = exp.splits!;
      if (_splitMode == SplitType.equal) {
        _selectedMembersForSplit = splits.map((s) => s.userId).toSet();
      } else if (_splitMode == SplitType.fixed) {
        final initialFixedAmounts = <String, double>{};
        for (final s in splits) {
          initialFixedAmounts[s.userId] = s.amount;
        }
        _fixedSplitManager.seedAmounts(initialFixedAmounts);
      }
    }
  }

  Future<void> _initializeDefaultSelections() async {
    try {
      final members = await ref.read(householdMembersProvider.future);
      if (!mounted || members.isEmpty || _paidByUserId.isNotEmpty) return;
      final financeMembers = _financeMembers(members);

      final currentUserId = ref.read(currentUserIdProvider);
      final payer = _payerCandidates(members).firstWhere(
        (m) => m.userId == currentUserId,
        orElse: () => financeMembers.first,
      );

      setState(() {
        _paidByUserId = payer.userId;
        if (!financeMembers.contains(payer)) _splitMode = SplitType.personal;
        if (_selectedMembersForSplit.isEmpty) {
          _selectedMembersForSplit =
              financeMembers.map((m) => m.userId).toSet();
        }
      });
    } catch (error, stackTrace) {
      log.w(
        'ExpenseFormSheet could not initialize default selections',
        error: error,
        stackTrace: stackTrace,
      );
      // Members provider will surface its own loading/error state in build.
    }
  }

  Future<void> _scanReceipt(ImageSource source) async {
    final t = AppLocalizations.of(context);
    if (_isScanningReceipt) return;
    setState(() {
      _isScanningReceipt = true;
      _userTouchedScrollAfterScan = false;
      _shoppingRevealPhase = _ShoppingRevealPhase.idle;
    });
    try {
      final service = ReceiptScanService(Supabase.instance.client);
      final result = await service.scan(source: source);
      if (result == null || !mounted) return;
      _waitForAmountRevealBeforeShopping =
          result.amount != null && result.amount! > 0;
      _prefillFromScan(result);

      // El servidor ya insertó la fila de ocr_scan_logs (merchant, confianza,
      // items y telemetría) y devolvió su id; el cliente solo la actualiza con
      // el resultado del matcher y la acción final del usuario.
      final scanLogId = result.logId;
      if (scanLogId != null) {
        setState(() => _ocrLogId = scanLogId);
        _flushMatcherLog();
      }

      // Solo corremos el matcher para categorías donde tiene sentido vincular
      // con la lista de compras. Para cafeterías, transporte, servicios, etc.
      // el usuario no espera ver productos detectados.
      const shoppingRelevantCategories = {'supermarket', 'health'};
      if (shoppingRelevantCategories.contains(result.category)) {
        setState(() {
          _shoppingRevealPhase = _ShoppingRevealPhase.preparing;
        });
        _matchOcrItemsToShoppingList(result.itemNames);
        if (!_waitForAmountRevealBeforeShopping) {
          _scheduleShoppingReveal();
        }
      }
    } catch (e, st) {
      log.e('[ReceiptScan] error procesando scan', error: e, stackTrace: st);
      if (!mounted) return;
      final message = switch (e) {
        ScanRateLimitException() => t.expensesFormOcrRateLimited,
        ScanImageTooLargeException(:final sizeMb) =>
          t.expensesFormOcrImageTooLarge(sizeMb.toStringAsFixed(1)),
        ScanAuthException() => t.expensesFormOcrSessionExpired,
        ScanTimeoutException() => t.expensesFormOcrTimeout,
        ScanDailyLimitException() => t.expensesFormOcrDailyLimit,
        // ScanFailedException y cualquier otro error: copy amigable, nunca el
        // texto crudo de la excepción (antes se veía "FunctionException(...)").
        _ => t.expensesFormOcrFailed,
      };
      AppSnackBar.show(
        context,
        message: message,
        type: AppSnackBarType.error,
        duration: const Duration(milliseconds: 3200),
      );
    } finally {
      if (mounted) setState(() => _isScanningReceipt = false);
    }
  }

  void _prefillFromScan(ReceiptScanResult result) {
    setState(() {
      _scanResult = result;
      _ocrAmountUncertain = result.amountUncertain;

      final merchant = result.merchant;
      if ((merchant ?? '').isNotEmpty) {
        _titleController.text = merchant!;
      }
      final amount = result.amount;
      if (amount != null) {
        _amountController.text = _formatAmountFromOcr(amount);
        _amountRevealEpoch++;
      }
      if (result.date != null) {
        _selectedDate = expenseInstantForDay(result.date!);
      }
      if (result.category != null) {
        final matched = _expenseCategories
            .where((c) => c['id'] == result.category)
            .toList();
        if (matched.isNotEmpty) {
          _selectedCategory = matched.first;
          // Corregir el nombre del comercio no cambia lo que leyó el ticket.
          _categoryPicked = true;
        }
      }
      _fitSuggestedShares();
    });

    if (!mounted) return;
    // Un solo aviso, el más importante: un snackbar tapa al anterior.
    // 1. Ya hay un gasto con el mismo monto y fecha (otra foto del mismo
    //    ticket, o lo cargó la pareja a mano).
    // 2. La misma imagen ya se escaneó (hash).
    // 3. El total no cierra con las líneas del ticket.
    // 4. La IA se autocalificó baja.
    // Ninguno bloquea: el usuario decide.
    final t = AppLocalizations.of(context);
    final duplicate = result.possibleDuplicate;
    final String? warning;
    if (duplicate != null && duplicate.paidAt != null) {
      warning = t.expensesFormOcrPossibleDuplicate(
        duplicate.title,
        duplicate.paidAt!,
      );
    } else if (duplicate != null || result.isDuplicate) {
      warning = t.expensesFormOcrDuplicate;
    } else if (result.amountCheck == 'mismatch' && result.amount != null) {
      warning = t.expensesFormOcrAmountMismatch;
    } else if (result.hasLowConfidence) {
      warning = t.expensesFormOcrLowConfidence;
    } else {
      warning = null;
    }
    if (warning != null) {
      AppSnackBar.show(
        context,
        message: warning,
        type: AppSnackBarType.warning,
        duration: const Duration(milliseconds: 3200),
      );
    }
  }

  void _matchOcrItemsToShoppingList(List<String> ocrItems) {
    final pending = ref
            .read(shoppingItemsProvider)
            .value
            ?.where((item) => !item.completed)
            .toList() ??
        const <ShoppingItemModel>[];

    final householdId = ref.read(currentHouseholdProvider).value?.id ?? '';

    final result = resolveScanItems(
      ocrItems: ocrItems,
      pendingShoppingItems: pending,
      householdId: householdId,
    );

    // El auto-vínculo OCR → lista de compras es una función premium: para
    // usuarios no-premium solo poblamos _ocrMatchedShoppingItems (muestra
    // gris read-only "esto haría premium"), nunca _selectedShoppingItems, que
    // es lo que realmente se persiste (descripción del gasto + sync de lista).
    final isPremium = ref.read(premiumProvider).value ?? false;
    setState(() {
      _ocrMatchedShoppingItems
        ..clear()
        ..addAll(result.allLinked);
      if (isPremium) {
        _selectedShoppingItems
          ..removeAll(_ocrMatchedShoppingItems)
          ..addAll(result.allLinked);
      }
      _unmatchedOcrItems = result.unrecognized;
    });

    // Telemetría: registramos el resultado del matcher para análisis offline.
    // El insert del log corre en paralelo (puede no haber resuelto todavía),
    // así que guardamos el resultado y lo flusheamos cuando haya logId.
    _pendingMatcherResult = {
      'matched': result.toMarkPurchased.map((i) => i.name).toList(),
      'to_add': result.toAddAndMark.map((i) => i.name).toList(),
      'unrecognized': result.unrecognized,
      'dropped': result.dropped,
    };
    _flushMatcherLog();

    if (result.allLinked.isEmpty && result.unrecognized.isEmpty) {
      setState(() => _shoppingRevealPhase = _ShoppingRevealPhase.idle);
    }
  }

  void _scheduleShoppingReveal() {
    Future<void>.delayed(Duration.zero, () async {
      if (!mounted) return;
      if (_shoppingRevealPhase == _ShoppingRevealPhase.idle) return;
      if (_userTouchedScrollAfterScan) {
        _revealShoppingProducts();
        return;
      }

      final targetContext = _shoppingSectionKey.currentContext;
      if (targetContext == null) {
        if (mounted) _revealShoppingProducts();
        return;
      }
      if (!targetContext.mounted) return;

      _isAutoScrollingToShopping = true;
      try {
        await Scrollable.ensureVisible(
          targetContext,
          duration: const Duration(milliseconds: 820),
          curve: Curves.easeOutCubic,
          alignment: 0.18,
          alignmentPolicy: ScrollPositionAlignmentPolicy.explicit,
        );
      } finally {
        _isAutoScrollingToShopping = false;
      }

      if (!mounted) return;
      _revealShoppingProducts();
    });
  }

  void _revealShoppingProducts() {
    if (_shoppingRevealPhase == _ShoppingRevealPhase.idle) return;
    setState(() {
      _shoppingRevealPhase = _ShoppingRevealPhase.revealing;
      _shoppingRevealEpoch++;
    });
    Future<void>.delayed(const Duration(milliseconds: 900), () {
      if (!mounted) return;
      if (_shoppingRevealPhase == _ShoppingRevealPhase.revealing) {
        setState(() => _shoppingRevealPhase = _ShoppingRevealPhase.revealed);
      }
    });
  }

  void _onAmountRevealComplete() {
    if (!_waitForAmountRevealBeforeShopping) return;
    _waitForAmountRevealBeforeShopping = false;
    _scheduleShoppingReveal();
  }

  /// Envía el resultado del matcher al log de OCR en cuanto estén disponibles
  /// tanto el id del log como el resultado. Idempotente: tras flushear limpia
  /// el pendiente para no reenviar.
  void _flushMatcherLog() {
    final logId = _ocrLogId;
    final pending = _pendingMatcherResult;
    if (logId == null || pending == null) return;
    _pendingMatcherResult = null;
    OcrLogService(Supabase.instance.client).updateMatcherResult(
      logId: logId,
      matcherResult: pending,
    );
  }

  Future<void> _selectDate() async {
    // El calendario exige que la fecha inicial caiga dentro del rango: un pago
    // anotado a futuro o un ticket muy viejo lo hacían fallar al abrir.
    final now = DateTime.now();
    final firstDate = DateTime(2020);
    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate,
      firstDate: _selectedDate.isBefore(firstDate) ? _selectedDate : firstDate,
      lastDate: _selectedDate.isAfter(now) ? _selectedDate : now,
    );
    if (picked != null && !picked.isSameDay(_selectedDate)) {
      setState(() => _selectedDate = expenseInstantForDay(picked));
    }
  }

  Future<void> _saveExpense() async {
    if (_isLoading) return;
    final t = AppLocalizations.of(context);
    if (!_formKey.currentState!.validate()) {
      setState(() {
        _shakeTrigger++;
        _errorMessage = null;
      });
      return;
    }

    final amountParsed = _amountFormat.parse(_amountController.text);
    if (amountParsed <= 0) {
      setState(() {
        _shakeTrigger++;
        _errorMessage = t.expensesFormValidationAmountRequired;
      });
      return;
    }

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final householdId = await ref.read(householdIdProvider.future);
      if (householdId == null) {
        throw StateError('Cannot save an expense without a household');
      }

      final members = await ref.read(householdMembersProvider.future);
      if (!mounted) return;
      final financeMembers = _financeMembers(members);
      final repo = ref.read(expenseRepositoryProvider);

      String computedTitle = _titleController.text.trim();
      if (computedTitle.isEmpty) {
        if (_selectedShoppingItems.isNotEmpty) {
          computedTitle = t.expensesFormAutoTitleSupermarketShopping;
        } else {
          final selectedId = _selectedCategory!['id'] as String;
          computedTitle = _isIncome
              ? localizedIncomeCategoryName(t, selectedId)
              : localizedExpenseCategoryName(t, selectedId);
        }
      }

      final caps = ref.read(householdCapabilitiesProvider);
      final household = ref.read(currentHouseholdProvider).value;
      final showSplit = _shouldShowSplitControls(caps);
      final splitResult = ExpenseSplitBuilder.build(
        showSplit: showSplit,
        splitMode: _splitMode,
        amount: amountParsed,
        paidByUserId: _paidByUserId,
        financeMembers: financeMembers,
        // Una copia no arrastra a quien ya no está en el hogar.
        selectedMembers: _editing != null
            ? _selectedMembersForSplit
            : _selectedMembersForSplit
                .intersection({for (final m in members) m.userId}),
        fixedAmounts: _fixedSplitManager.amounts,
        defaultRatio: household?.defaultSplitRatio ?? 0.5,
        currentUserId: ref.read(currentUserIdProvider),
        splitRatioAnchorId: household?.splitRatioAnchorId,
      );

      if (splitResult.hasValidationError) {
        if (!mounted) return;
        AppSnackBar.show(
          context,
          message: switch (splitResult.validationError!) {
            ExpenseSplitValidationError.noMembersSelected =>
              AppLocalizations.of(context).expenseSplitErrorNoMembers,
            ExpenseSplitValidationError.fixedAmountsMismatch =>
              AppLocalizations.of(context).expenseSplitErrorFixedTotal(
                ref.read(currencyProvider).format(amountParsed),
              ),
          },
          type: AppSnackBarType.error,
        );
        setState(() => _isLoading = false);
        return;
      }

      final splits = splitResult.splits;
      final isSharedEconomy = household?.financeMode == 'shared';
      final effectiveSplitType = isSharedEconomy
          ? SplitType.fixed
          : (!caps.showExpensesSplit ? SplitType.personal : _splitMode);

      // Al editar se conserva la nota o la lista que ya tenía.
      final previousDescription = _editing?.description?.trim() ?? '';
      final descriptionParts = <String>[
        if (previousDescription.isNotEmpty) previousDescription,
      ];
      if (_selectedShoppingItems.isNotEmpty) {
        final itemsStr = _selectedShoppingItems
            .map((e) => '- ${e.emoji} ${e.name}')
            .join('\n');
        descriptionParts.add('Lista de compras:\n$itemsStr');
      }
      final description = descriptionParts.join('\n\n');

      String? receiptPath = _editing?.receiptPath;
      if (_scanResult != null) {
        receiptPath = null;
        log.d('[ExpenseForm] Ticket escaneado sin guardar imagen');
      }

      final saveResult = await repo.saveExpense(
        id: _editing?.id,
        requestId: _editing == null ? _requestId : null,
        householdId: householdId,
        title: computedTitle,
        amount: amountParsed,
        category: _selectedCategory!['id'],
        paidBy: _paidByUserId,
        paidAt: _selectedDate,
        description: description.isEmpty ? null : description,
        splitType: effectiveSplitType,
        type: _isIncome ? 'income' : 'expense',
        splits: splits,
        receiptPath: receiptPath,
        poolId: _isIncome ? null : _selectedPoolId,
      );
      saveResult.fold(
        (failure) => throw failure,
        (_) {},
      );

      int shoppingItemsSynced = 0;
      if (_selectedShoppingItems.isNotEmpty) {
        final shoppingRepo = ref.read(shoppingRepositoryProvider);
        final userId = ref.read(currentUserIdProvider);

        // Paralelizamos todos los items: antes se hacía secuencial (add+toggle
        // por item) y con 14 artículos se iban ~5-6s. Con Future.wait todas las
        // operaciones salen a la vez y el tiempo total ≈ la operación más lenta.
        final futures = _selectedShoppingItems.map((item) async {
          if (item.id.startsWith('temp_')) {
            final addResult = await shoppingRepo.addItem(
              name: item.name,
              category: (item.category != 'general')
                  ? item.category
                  : (_selectedCategory?['id'] ?? 'general'),
              emoji: item.emoji,
              userId: userId ?? '',
              householdId: householdId,
            );
            if (addResult.isRight()) {
              final newItem = addResult.getRight().toNullable()!;
              await shoppingRepo.toggleItem(
                itemId: newItem.id,
                completed: true,
                userId: userId,
              );
              return true;
            }
            return false;
          } else {
            final toggleResult = await shoppingRepo.toggleItem(
              itemId: item.id,
              completed: true,
              userId: userId,
            );
            return toggleResult.isRight();
          }
        });
        final results = await Future.wait(futures);
        shoppingItemsSynced = results.where((ok) => ok).length;
        ref.invalidate(shoppingItemsProvider);
      }

      ref.invalidate(expenseControllerProvider);
      refreshFinance(ref.invalidate);

      // Telemetría OCR: el usuario confirmó el gasto. Registramos también lo
      // que quedó guardado (monto/categoría) para medir precisión del OCR
      // contra ai_amount/ai_category desde el panel admin.
      if (_ocrLogId != null) {
        _ocrConfirmed = true;
        final ocrAmount = _scanResult?.amount;
        OcrLogService(Supabase.instance.client).updateUserAction(
          logId: _ocrLogId!,
          action: 'confirmed',
          finalAmount: amountParsed,
          finalCategory: _selectedCategory?['id'] as String?,
          amountEdited: ocrAmount != null
              ? (amountParsed - ocrAmount).abs() > 0.009
              : null,
        );
      }

      // Recordar cómo nombra el hogar a este comercio (por CUIT): el próximo
      // ticket del mismo comercio llega con este título y categoría.
      final merchantTaxId = _scanResult?.merchantTaxId;
      final savedTitle = _titleController.text.trim();
      if (merchantTaxId != null && !_isIncome && savedTitle.isNotEmpty) {
        unawaited(
          ReceiptScanService(Supabase.instance.client).rememberMerchant(
            taxId: merchantTaxId,
            title: savedTitle,
            category: _selectedCategory?['id'] as String?,
          ),
        );
      }

      if (mounted) {
        AppHaptics.success();
        setState(() => _showSuccessState = true);
        await Future<void>.delayed(const Duration(milliseconds: 220));
        if (!mounted) return;
        final rootContext = Navigator.of(context, rootNavigator: true).context;
        Navigator.pop(context);
        if (!_isIncome) {
          unawaited(
            warnIfBudgetIsTight(
              rootContext,
              category: _selectedCategory!['id'] as String,
              paidAt: _selectedDate,
            ),
          );
        }
        final baseMsg = _editing != null
            ? t.expensesFormUpdatedExpense
            : (_isIncome
                ? t.expensesFormSavedIncome
                : t.expensesFormSavedExpense);
        final shoppingMsg = shoppingItemsSynced > 0
            ? ' · ${t.expensesFormShoppingSynced(shoppingItemsSynced)}'
            : '';
        AppSnackBar.show(
          context,
          message: '$baseMsg$shoppingMsg',
          type: AppSnackBarType.success,
          duration: const Duration(milliseconds: 1500),
        );
      }
    } catch (error, stackTrace) {
      log.e(
        'Expense form save failed for ${_editing?.id ?? 'new expense'}',
        error: error,
        stackTrace: stackTrace,
      );
      if (mounted) {
        // Inline, not a snackbar: the sheet is still open, so a snackbar would
        // render behind the modal barrier and look like nothing happened.
        setState(() {
          _errorMessage = t.expensesFormSaveError;
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _showSuccessState = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final membersAsync = ref.watch(householdMembersProvider);
    final shoppingItemsAsync = ref.watch(shoppingItemsProvider);

    return membersAsync.when(
      loading: () => const Center(child: AppLoader()),
      error: (error, stackTrace) => AppErrorState(
        message: t.expensesFormMembersLoadError,
        onRetry: () => ref.invalidate(householdMembersProvider),
      ),
      data: (members) {
        if (members.isEmpty) {
          return Center(
            child: Text(t.expensesFormMembersEmpty),
          );
        }
        final financeMembers = _financeMembers(members);

        final caps = ref.watch(householdCapabilitiesProvider);
        final showSplit = _shouldShowSplitControls(caps);

        final payers = _payerCandidates(members);
        final payer = payers.firstWhere(
          (m) => m.userId == _paidByUserId,
          orElse: () => payers.first,
        );

        return Container(
          height: MediaQuery.of(context).size.height * 0.9,
          decoration: BoxDecoration(
            color: context.theme.background,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(36)),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.10),
                blurRadius: 28,
                offset: const Offset(0, -10),
              ),
            ],
          ),
          child: SafeArea(
            top: false,
            child: Column(
              children: [
                const SizedBox(height: 12),
                Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: AppColors.divider,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                _buildHeader(context),
                Expanded(
                  child: NotificationListener<ScrollNotification>(
                    onNotification: (notification) {
                      if (notification is ScrollStartNotification &&
                          notification.dragDetails != null &&
                          !_isAutoScrollingToShopping) {
                        _userTouchedScrollAfterScan = true;
                      }
                      return false;
                    },
                    child: SingleChildScrollView(
                      controller: _formScrollController,
                      padding:
                          const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
                      child: Form(
                        key: _formKey,
                        child: AppShake(
                          trigger: _shakeTrigger,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const SizedBox(height: 16),
                              _buildTypeToggle(),
                              if (ref.watch(allowanceEnabledProvider)) ...[
                                const SizedBox(height: 12),
                                _buildAllowanceEntry(context),
                              ],
                              const SizedBox(height: 28),
                              _buildAmountField(),
                              const SizedBox(height: 32),
                              _buildSectionIntro(
                                eyebrow: t.expensesFormSectionDetailEyebrow,
                                title: _isIncome
                                    ? t.expensesFormSectionDetailTitleIncome
                                    : t.expensesFormSectionDetailTitleExpense,
                                subtitle: _isIncome
                                    ? t.expensesFormSectionDetailSubtitleIncome
                                    : t.expensesFormSectionDetailSubtitleExpense,
                              ),
                              const SizedBox(height: 14),
                              _buildTitleField(),
                              _buildTitleSuggestions(context),
                              const SizedBox(height: 28),
                              _buildSectionIntro(
                                eyebrow: t.expensesFormSectionContextEyebrow,
                                title: _isIncome
                                    ? t.expensesFormSectionContextTitleIncome
                                    : t.expensesFormSectionContextTitleExpense,
                                subtitle: t.expensesFormSectionContextSubtitle,
                              ),
                              const SizedBox(height: 14),
                              _buildDateAndPayerRow(
                                context,
                                payer,
                                payers,
                              ),
                              const SizedBox(height: 28),
                              KeyedSubtree(
                                key: _shoppingSectionKey,
                                child: _buildShoppingIntegration(
                                  context,
                                  shoppingItemsAsync,
                                ),
                              ),
                              if (_unmatchedOcrItems.isNotEmpty &&
                                  _shoppingRevealPhase !=
                                      _ShoppingRevealPhase.preparing &&
                                  (ref.watch(premiumProvider).value ??
                                      false)) ...[
                                const SizedBox(height: 12),
                                NewItemsSuggestionBanner(
                                  animationTrigger: _shoppingRevealEpoch,
                                  items: _unmatchedOcrItems,
                                  onDismiss: () =>
                                      setState(() => _unmatchedOcrItems = []),
                                ),
                              ],
                              const SizedBox(height: 28),
                              _buildSectionIntro(
                                eyebrow: t.expensesFormSectionCategoryEyebrow,
                                title: _isIncome
                                    ? t.expensesFormSectionCategoryTitleIncome
                                    : t.expensesFormSectionCategoryTitleExpense,
                                subtitle: t.expensesFormSectionCategorySubtitle,
                              ),
                              const SizedBox(height: 14),
                              _buildCategorySelector(context),
                              const SizedBox(height: 28),
                              _buildPoolSelector(context),
                              if (showSplit) ...[
                                _buildSectionIntro(
                                  eyebrow: t.expensesFormSectionSplitEyebrow,
                                  title: _isIncome
                                      ? t.expensesFormSectionSplitTitleIncome
                                      : t.expensesFormSectionSplitTitleExpense,
                                  subtitle: t.expensesFormSectionSplitSubtitle,
                                ),
                                const SizedBox(height: 14),
                                _buildSplitConfiguration(
                                  context,
                                  financeMembers,
                                ),
                              ],
                              const SizedBox(height: 32),
                              const SizedBox(height: 48),
                              if (_errorMessage != null) ...[
                                InlineErrorBanner(message: _errorMessage!),
                                const SizedBox(height: 16),
                              ],
                              _buildSaveButton(),
                              const SizedBox(height: 40),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// Entry to the allowance ("mesada") flow — shown only when the premium
  /// Parent Mode toggle is on (family + premium + allowance_enabled), via
  /// allowanceEnabledProvider. Opens the dedicated AllowanceSheet rather than
  /// reusing the expense form body (a transfer ≠ an expense).
  void _closeSheet([bool? result]) {
    final close = widget.onCloseWithResult;
    if (close != null) {
      close(result);
      return;
    }
    Navigator.of(context).pop(result);
  }

  Future<void> _confirmDelete() async {
    FocusManager.instance.primaryFocus?.unfocus();
    unawaited(SystemChannels.textInput.invokeMethod<void>('TextInput.hide'));
    final bool? confirm = await showDialog<bool>(
      context: context,
      builder: (context) {
        final t = AppLocalizations.of(context);
        return AlertDialog(
          backgroundColor: AppColors.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadii.xxl),
          ),
          title: Text(
            t.expensesFormDeleteDialogTitle,
            style: const TextStyle(fontWeight: FontWeight.w900),
          ),
          content: Text(t.expensesFormDeleteDialogBody),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(
                t.commonCancel,
                style: const TextStyle(color: AppColors.textSecondary),
              ),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              style: TextButton.styleFrom(foregroundColor: AppColors.accentRed),
              child: Text(
                t.commonDelete,
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
          ],
        );
      },
    );

    if (confirm == true) {
      if (!mounted) return;
      final rootContext = Navigator.of(context, rootNavigator: true).context;
      final expenseId = _editing!.id;
      _closeSheet();
      if (!rootContext.mounted) return;
      unawaited(deleteExpenseWithFeedback(rootContext, expenseId));
    }
  }

  void _onAmountChanged(String val) {
    // El usuario tocó el monto: si estaba resaltado por baja confianza del
    // OCR, ya lo revisó — apagar el ámbar.
    if (_ocrAmountUncertain || _suggestedShares != null) {
      setState(() {
        _ocrAmountUncertain = false;
        _fitSuggestedShares();
      });
    }
  }

  /// Separators and decimals of the amount fields, from the user's currency.
  /// The field's formatter already groups thousands as the user types.
  AmountInputFormat get _amountFormat => ref.read(currencyProvider).inputFormat;

  double _parseFormattedAmount(String value) => _amountFormat.parse(value);

  String _formatInputAmount(double value) => _amountFormat.format(value);

  /// Formatea el monto detectado por OCR para el input del formulario. En
  /// pesos se redondea (los tickets traen centavos que en la carga diaria
  /// solo agregan ruido); en monedas con centavos se conservan.
  String _formatAmountFromOcr(double amount) => _amountFormat.format(amount);

  void _dismissKeyboard() {
    _fixedSplitManager.dismissKeyboard();
  }

  bool _shouldShowSplitControls(HouseholdCapabilities caps) {
    final household = ref.read(currentHouseholdProvider).value;
    // Integrated/shared economy (couple or family): expenses are logged for the
    // whole household and don't create debt, so split controls are hidden.
    if (household?.financeMode == 'shared') {
      return false;
    }
    return caps.showExpensesSplit;
  }

  void _selectExpenseType() => _pickType(isIncome: false);

  void _selectIncomeType() => _pickType(isIncome: true);

  void _pickType({required bool isIncome}) {
    _typePicked = true;
    if (isIncome == _isIncome) return;
    setState(() {
      _setIncome(isIncome);
      // Las categorías son otras: se vuelve a deducir dentro del tipo elegido.
      _categoryPicked = false;
      _appliedMemory = null;
      _selectedCategory = _currentCategories.first;
      if (widget.expense == null) _matchCategoryFromTitle();
    });
  }

  /// Cambia entre gasto e ingreso. Un ingreso arranca en "Solo yo"; al volver
  /// a gasto se recupera el reparto que había (antes quedaba en "Solo yo" y el
  /// gasto compartido se guardaba como personal).
  void _setIncome(bool isIncome) {
    if (isIncome == _isIncome) return;
    _isIncome = isIncome;
    if (isIncome) {
      _splitModeBeforeIncome = _splitMode;
      _splitMode = SplitType.personal;
    } else {
      _splitMode = _splitModeBeforeIncome ?? SplitType.equal;
      _splitModeBeforeIncome = null;
    }
  }

  void _onPayerSelected(MemberModel member) {
    setState(() => _paidByUserId = member.userId);
  }

  void _onCategorySelected(Map<String, dynamic> category) {
    setState(() {
      _categoryPicked = true;
      _selectedCategory = category;
    });
  }

  Widget _buildShoppingIntegration(
    BuildContext context,
    AsyncValue<List<ShoppingItemModel>> shoppingItemsAsync,
  ) {
    if (_isIncome) return const SizedBox.shrink();

    final isPremium = ref.watch(premiumProvider).value ?? false;

    return shoppingItemsAsync.when(
      data: (allItems) {
        final ocrAutoAdded = _ocrMatchedShoppingItems
            .where((i) => i.id.startsWith('temp_'))
            .toSet();

        return ExpenseShoppingIntegrationCard(
          animationTrigger: _shoppingRevealEpoch,
          isPreparing: _shoppingRevealPhase == _ShoppingRevealPhase.preparing,
          isPremium: isPremium,
          linkedItems: isPremium
              ? _selectedShoppingItems.toList()
              : _ocrMatchedShoppingItems.toList(),
          autoAddedItems: ocrAutoAdded,
          detectedItemNames:
              isPremium ? const [] : _scanResult?.detectedItems ?? [],
          onTap: isPremium
              ? () => _showShoppingItemsSelector(context)
              : () => PremiumPaywall.show(context, source: 'expense_form'),
          // Solo permitimos limpiar/quitar si hubo scan (caso tipico:
          // el usuario escaneó pero el ticket no es de un super → quita todo).
          onClearAll: _scanResult != null
              ? () {
                  // Snapshot para deshacer.
                  final prevSelected =
                      Set<ShoppingItemModel>.from(_selectedShoppingItems);
                  final prevMatched =
                      Set<ShoppingItemModel>.from(_ocrMatchedShoppingItems);
                  final prevUnmatched = List<String>.from(_unmatchedOcrItems);

                  setState(() {
                    _selectedShoppingItems.clear();
                    _ocrMatchedShoppingItems.clear();
                    _unmatchedOcrItems = [];
                  });

                  AppSnackBar.show(
                    context,
                    message: AppLocalizations.of(context)
                        .expensesFormShoppingUnlinkedSnack,
                    type: AppSnackBarType.neutral,
                    duration: const Duration(seconds: 4),
                    actionLabel: AppLocalizations.of(context)
                        .expensesFormShoppingUnlinkedUndo,
                    onAction: () {
                      if (!mounted) return;
                      setState(() {
                        _selectedShoppingItems
                          ..clear()
                          ..addAll(prevSelected);
                        _ocrMatchedShoppingItems
                          ..clear()
                          ..addAll(prevMatched);
                        _unmatchedOcrItems = prevUnmatched;
                      });
                    },
                  );
                }
              : null,
          onRemoveItem: _scanResult != null
              ? (item) {
                  setState(() {
                    _selectedShoppingItems.remove(item);
                    _ocrMatchedShoppingItems.remove(item);
                  });
                }
              : null,
        );
      },
      loading: () => const SizedBox.shrink(),
      error: (_, __) => const SizedBox.shrink(),
    );
  }

  /// Vincular productos sugiere la categoría, pero no pisa una elegida ni el
  /// tipo de movimiento.
  void _matchCategoryFromShopping(ShoppingItemModel item) {
    if (_categoryPicked || _appliedMemory != null || widget.expense != null) {
      return;
    }
    final id = inferExpenseCategoryIdFromText(item.name) ?? 'supermarket';
    _selectedCategory = _expenseCategories.firstWhere((c) => c['id'] == id);
  }

  void _showShoppingItemsSelector(BuildContext context) {
    AppSheet.show(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => ShoppingItemsSelectorSheet(
        initialSelected: _selectedShoppingItems,
        onItemsSelected: (selected) {
          setState(() {
            _selectedShoppingItems.clear();
            _selectedShoppingItems.addAll(selected);
            if (selected.isNotEmpty) _matchCategoryFromShopping(selected.last);
          });
        },
      ),
    );
  }

  /// Selector de fondo (modo convivencia): chips "Sin fondo" + fondos
  /// activos. Solo gastos — un ingreso no pertenece a un fondo.
  Widget _buildPoolSelector(BuildContext context) {
    final caps = ref.watch(householdCapabilitiesProvider);
    if (caps.type != HouseholdType.friends || _isIncome) {
      return const SizedBox.shrink();
    }

    final pools = ref.watch(activePoolsProvider).value ?? const [];
    // El gasto puede estar en un fondo ya cerrado (edición): lo mostramos
    // igual para no "perderlo" silenciosamente al guardar.
    final hasSelectionOutsideActives = _selectedPoolId != null &&
        !pools.any((pool) => pool.id == _selectedPoolId);
    if (pools.isEmpty && !hasSelectionOutsideActives) {
      return const SizedBox.shrink();
    }

    final t = AppLocalizations.of(context);
    final theme = context.theme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSectionIntro(
          eyebrow: t.expensesFormSectionPoolEyebrow,
          title: t.expensesFormSectionPoolTitle,
          subtitle: t.expensesFormSectionPoolSubtitle,
        ),
        const SizedBox(height: 14),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            ChoiceChip(
              selected: _selectedPoolId == null,
              onSelected: (_) => setState(() => _selectedPoolId = null),
              showCheckmark: false,
              label: Text(t.expensesFormPoolNone),
              labelStyle: AppTypography.caption.copyWith(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color:
                    _selectedPoolId == null ? Colors.white : theme.textPrimary,
              ),
              selectedColor: theme.primary,
              backgroundColor: theme.surface,
              side: BorderSide(
                color: _selectedPoolId == null
                    ? theme.primary
                    : theme.border.withValues(alpha: 0.6),
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppRadii.pill),
              ),
            ),
            for (final pool in pools)
              ChoiceChip(
                selected: _selectedPoolId == pool.id,
                onSelected: (_) => setState(() => _selectedPoolId = pool.id),
                showCheckmark: false,
                label: Text('${pool.emoji} ${pool.name}'),
                labelStyle: AppTypography.caption.copyWith(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: _selectedPoolId == pool.id
                      ? Colors.white
                      : theme.textPrimary,
                ),
                selectedColor: theme.primary,
                backgroundColor: theme.surface,
                side: BorderSide(
                  color: _selectedPoolId == pool.id
                      ? theme.primary
                      : theme.border.withValues(alpha: 0.6),
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppRadii.pill),
                ),
              ),
          ],
        ),
        const SizedBox(height: 28),
      ],
    );
  }

  Widget _buildSplitConfiguration(
    BuildContext context,
    List<MemberModel> members,
  ) {
    final t = AppLocalizations.of(context);
    final splitModes = _isIncome
        ? const [SplitType.equal, SplitType.personal]
        : SplitType.values;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: splitModes.map((mode) {
            final isSelected = _splitMode == mode;
            String label = '';
            IconData icon = Icons.help_outline;

            final householdAsync = ref.watch(currentHouseholdProvider);
            final household = householdAsync.value;

            switch (mode) {
              case SplitType.equal:
                if (_isIncome) {
                  label = t.expensesFormSplitShared;
                  icon = Icons.groups_rounded;
                } else {
                  final percent =
                      ((household?.defaultSplitRatio ?? 0.5) * 100).round();
                  if (members.length == 2 &&
                      percent != 50 &&
                      household?.splitRatioAnchorId != null) {
                    label = '$percent/${100 - percent}';
                    icon = Icons.pie_chart_rounded;
                  } else {
                    label = members.length == 2
                        ? '50/50'
                        : t.expensesFormSplitEvenly;
                    icon = Icons.balance_rounded;
                  }
                }
                break;
              case SplitType.fixed:
                label = t.expensesFormSplitFixed;
                icon = Icons.calculate_rounded;
                break;
              case SplitType.gift:
                label = t.expensesFormSplitGift;
                icon = Icons.redeem_rounded;
                break;
              case SplitType.personal:
                label = t.expensesFormSplitPersonal;
                icon = Icons.person_rounded;
                break;
            }
            if (label.isEmpty) return const SizedBox.shrink();

            return ExpenseSplitModeChip(
              label: label,
              icon: icon,
              isSelected: isSelected,
              onTap: () {
                _dismissKeyboard();
                setState(() => _splitMode = mode);
              },
            );
          }).toList(),
        ),
        const SizedBox(height: 20),
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 250),
          child: _buildSplitDetails(members),
        ),
      ],
    );
  }

  Widget _buildSplitDetails(List<MemberModel> members) {
    final theme = context.theme;
    final caps = ref.watch(householdCapabilitiesProvider);
    final t = AppLocalizations.of(context);
    if (_splitMode == SplitType.equal) {
      final household = ref.watch(currentHouseholdProvider).value;
      final defaultRatio = household?.defaultSplitRatio ?? 0.5;
      final anchorId = household?.splitRatioAnchorId;

      if (members.length == 2 && defaultRatio != 0.5 && anchorId != null) {
        return Column(
          children: members.map((m) {
            final isAnchor = m.userId == anchorId;
            final memRatio = isAnchor ? defaultRatio : (1.0 - defaultRatio);
            return ListTile(
              dense: true,
              leading: CustomUserAvatar(
                avatarUrl: m.avatarUrl,
                name: m.displayName,
                radius: 14,
                forceCircular: true,
              ),
              title: Text(
                m.displayName,
                style: AppTypography.caption.copyWith(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                ),
              ),
              trailing: Text(
                '${(memRatio * 100).round()}%',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  color: theme.primary,
                ),
              ),
            );
          }).toList(),
        );
      }
      return _buildEqualSelection(members);
    } else if (_splitMode == SplitType.fixed) {
      return Column(
        children: members.map((m) {
          final focusNode =
              _fixedSplitManager.focusNodeForMember(m.userId, members);
          final controller = _fixedSplitManager.controllerForMember(m.userId);
          final currentAmount = _fixedSplitManager.amountFor(m.userId);
          if (!focusNode.hasFocus) {
            _fixedSplitManager.syncControllerTextIfNeeded(
              m.userId,
              currentAmount,
            );
          }

          return ExpenseFixedSplitRow(
            member: m,
            currency: ref.watch(currencyProvider),
            controller: controller,
            focusNode: focusNode,
            onChanged: (val) {
              _suggestedShares = null;
              _fixedSplitManager.onChanged(m.userId, val, members);
            },
          );
        }).toList(),
      );
    } else if (_splitMode == SplitType.gift) {
      return _buildInfoBox(
        t.expensesFormInfoBoxGift(caps.actionMemberLabel(t)),
        AppColors.primary,
      );
    } else if (_splitMode == SplitType.personal) {
      return _buildInfoBox(
        t.expensesFormInfoBoxPersonal,
        theme.textSecondary,
      );
    }
    return const SizedBox.shrink();
  }

  void _toggleSplitMember(String userId) {
    setState(() {
      final isSelected = _selectedMembersForSplit.contains(userId);
      if (isSelected) {
        if (_selectedMembersForSplit.length > 1) {
          _selectedMembersForSplit.remove(userId);
        }
      } else {
        _selectedMembersForSplit.add(userId);
      }
    });
  }
}
