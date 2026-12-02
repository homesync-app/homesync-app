import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:homesync_client/core/theme/app_colors.dart';
import 'package:homesync_client/core/theme/app_design_tokens.dart';
import 'package:homesync_client/core/theme/app_spacing.dart';
import 'package:homesync_client/core/theme/app_theme_extension.dart';
import 'package:homesync_client/core/utils/app_animations.dart';
import 'package:homesync_client/core/utils/app_haptics.dart';
import 'package:homesync_client/l10n/generated/app_localizations.dart';
import 'package:homesync_client/shared/widgets/app_completion_feedback.dart';
import 'package:homesync_client/shared/widgets/app_state_views.dart';
import 'package:homesync_client/shared/widgets/edge_fade.dart';

import '../../data/shopping_predefined.dart';
import '../../domain/models/shopping_categories.dart';
import '../../domain/models/shopping_model.dart';
import '../../utils/shopping_localization.dart';
import '../providers/shopping_provider.dart';
import '../widgets/shopping_icon.dart';
import '../widgets/shopping_item_sheet.dart';
import 'supermarket_screen.dart';

// -----------------------------------------------------------------------------
// ShoppingListScreen - Lista de compras interactiva (Estilo Bring!)
// -----------------------------------------------------------------------------

class ShoppingListScreen extends ConsumerStatefulWidget {
  const ShoppingListScreen({super.key});

  @override
  ConsumerState<ShoppingListScreen> createState() => _ShoppingListScreenState();
}

class _ShoppingListScreenState extends ConsumerState<ShoppingListScreen> {
  final _scrollController = ScrollController();
  final _inputController = TextEditingController();
  final FocusNode _inputFocus = FocusNode();

  // 'recent' empieza expandida para que los artículos recién comprados sean visibles
  // inmediatamente (ej: después de vincular con un ticket escaneado).
  final Set<String> _expandedSections = {'recent'};
  final Set<String> _completedThisSession = {};
  final ValueNotifier<List<Map<String, String>>> _suggestionsVal =
      ValueNotifier([]);
  Timer? _debounce;
  Timer? _addSuccessTimer;
  String _lastQuery = '';
  bool _showAddSuccess = false;

  @override
  void initState() {
    super.initState();
    _inputController.addListener(_onSearchChanged);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _addSuccessTimer?.cancel();
    _suggestionsVal.dispose();
    _scrollController.dispose();
    _inputController.dispose();
    _inputFocus.dispose();
    super.dispose();
  }

  void _triggerAddSuccessFeedback() {
    if (!mounted) return;
    _addSuccessTimer?.cancel();
    AppHaptics.success();
    setState(() => _showAddSuccess = true);
    _addSuccessTimer = Timer(const Duration(milliseconds: 520), () {
      if (!mounted) return;
      setState(() => _showAddSuccess = false);
    });
  }

  void _keepInputReadyForNextItem() {
    void requestIfMounted() {
      if (!mounted) return;
      _inputFocus.requestFocus();
      SystemChannels.textInput.invokeMethod<void>('TextInput.show');
    }

    WidgetsBinding.instance.addPostFrameCallback((_) => requestIfMounted());
    Future<void>.delayed(
      const Duration(milliseconds: 120),
      requestIfMounted,
    );
    Future<void>.delayed(
      const Duration(milliseconds: 260),
      requestIfMounted,
    );
  }

  double _pendingGridNewRowExtent() {
    final viewportWidth = MediaQuery.sizeOf(context).width;
    final gridWidth = viewportWidth - (AppSpacing.md * 2);
    final tileWidth = (gridWidth - 20) / 3;
    return (tileWidth / 0.85) + 10;
  }

  void _preserveCatalogViewportAfterPendingInsert(int pendingCountBefore) {
    if (!_scrollController.hasClients || pendingCountBefore <= 0) return;

    final rowsBefore = (pendingCountBefore + 2) ~/ 3;
    final rowsAfter = (pendingCountBefore + 3) ~/ 3;
    if (rowsAfter == rowsBefore) return;

    final delta = _pendingGridNewRowExtent();
    _scrollController.position.correctBy(delta);
  }

  void _onSearchChanged() {
    final query = _inputController.text.toLowerCase().trim();
    if (query == _lastQuery) return;
    _lastQuery = query;

    if (_debounce?.isActive ?? false) _debounce!.cancel();
    _debounce = Timer(const Duration(milliseconds: 200), () {
      if (!mounted) return;
      _performSearch();
    });
  }

  void _performSearch() {
    final query = _lastQuery;
    if (query.isEmpty) {
      if (_suggestionsVal.value.isNotEmpty) _suggestionsVal.value = [];
      return;
    }

    final List<Map<String, String>> matches = [];

// Buscar por nombre de item y por nombre de categoria
    final itemsMap = ShoppingPredefined.allItems(context);
    itemsMap.forEach((catId, catList) {
      final catName =
          localizedShoppingCategoryName(context, catId).toLowerCase();
      final catMatchesQuery = catName.contains(query);

      for (final item in catList) {
        if (item['name']!.toLowerCase().contains(query) || catMatchesQuery) {
          if (!matches.any((m) => m['name'] == item['name'])) {
            final name = item['name'] ?? '';
            matches.add({
              ...item,
              'category': catId,
              'nameKey': shoppingCatalogKeyForName(name) ?? '',
            });
          }
        }
      }
    });

    _suggestionsVal.value = matches.take(5).toList();
  }

  // -- Actions --------------------------------------------------------------

  void _showMutationError() {
    if (!mounted) return;
    final t = AppLocalizations.of(context);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(t.commonError)),
    );
  }

  Future<bool> _toggleItem(ShoppingItemModel item) async {
    AppHaptics.tap();
    final willBeCompleted = !item.completed;
    var succeeded = false;
    try {
      succeeded = await ref.read(shoppingItemsProvider.notifier).toggleItem(
            item.id,
            willBeCompleted,
          );
    } catch (_) {
      succeeded = false;
    }
    if (!mounted) return succeeded;
    if (!succeeded) {
      _showMutationError();
      return false;
    }
    setState(() {
      if (willBeCompleted) {
        _completedThisSession.add(item.id);
      } else {
        _completedThisSession.remove(item.id);
      }
    });
    return true;
  }

  Future<void> _deleteItem(ShoppingItemModel item) async {
    var succeeded = false;
    try {
      succeeded =
          await ref.read(shoppingItemsProvider.notifier).deleteItem(item.id);
    } catch (_) {
      succeeded = false;
    }
    if (!mounted) return;
    if (succeeded) {
      AppHaptics.success();
    } else {
      _showMutationError();
    }
  }

  void _toggleSection(String id) {
    setState(() {
      if (_expandedSections.contains(id)) {
        _expandedSections.remove(id);
      } else {
        _expandedSections.add(id);
      }
    });

    // Si estaba buscando algo, limpiamos al navegar por secciones
    if (_inputController.text.isNotEmpty) {
      _inputController.clear();
      _lastQuery = '';
      _suggestionsVal.value = [];
    }
  }

  Future<void> _handleSelection(
    String name,
    List<ShoppingItemModel> pending,
    List<ShoppingItemModel> done, {
    String? emoji,
    String? category,
    String? nameKey,
    bool keepKeyboardReady = false,
    bool preserveCatalogScroll = false,
  }) async {
    final val = name.trim();
    if (val.isEmpty) return;
    AppHaptics.tap();

    // Keep the keyboard open only for search-driven additions. Catalog taps
    // should not open and immediately close the IME.
    _inputController.clear();
    _lastQuery = '';
    _suggestionsVal.value = [];
    if (keepKeyboardReady) {
      _keepInputReadyForNextItem();
    }

    // Find if already exists in pending
    final effectiveNameKey = nameKey ?? shoppingCatalogKeyForName(val);
    final existing = pending.where((i) {
      return i.name.toLowerCase() == val.toLowerCase() ||
          (effectiveNameKey != null && i.nameKey == effectiveNameKey);
    }).firstOrNull;
    if (existing != null) {
      final messenger = ScaffoldMessenger.of(context);
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(SnackBar(
          content:
              Text(AppLocalizations.of(context).shoppingAlreadyListed(val))));
      return;
    }

    // Find if already exists in done (bring it back)
    final doneMatch = done.where((i) {
      return i.name.toLowerCase() == val.toLowerCase() ||
          (effectiveNameKey != null && i.nameKey == effectiveNameKey);
    }).firstOrNull;
    if (doneMatch != null) {
      if (preserveCatalogScroll) {
        _preserveCatalogViewportAfterPendingInsert(pending.length);
      }
      final succeeded = await _toggleItem(doneMatch);
      if (succeeded) _triggerAddSuccessFeedback();
      return;
    }

    String categoryId = category ?? 'general';
    String finalEmoji = emoji ?? '';

    if (category == null) {
      final itemsMap = ShoppingPredefined.allItems(context);
      for (final catKey in itemsMap.keys) {
        final list = itemsMap[catKey]!;
        for (final p in list) {
          if (p['name']!.toLowerCase() == val.toLowerCase()) {
            categoryId = catKey;
            finalEmoji = p['emoji']!;
            break;
          }
        }
      }
    }

    if (preserveCatalogScroll) {
      _preserveCatalogViewportAfterPendingInsert(pending.length);
    }
    var succeeded = false;
    try {
      succeeded = await ref.read(shoppingItemsProvider.notifier).addItem(
            name: val,
            nameKey: effectiveNameKey,
            category: categoryId,
            emoji: finalEmoji,
          );
    } catch (_) {
      succeeded = false;
    }
    if (!mounted) return;
    if (succeeded) {
      _triggerAddSuccessFeedback();
    } else {
      _showMutationError();
    }
  }

  // -- Build -----------------------------------------------------------------

  Widget _buildSectionHeader(
    String title,
    String sectionId, {
    bool isAccent = false,
    String? emoji,
    int? count,
    Color? accentColor,
    String? categoryId,
    // Los contadores de categorías son tamaño de catálogo (productos
    // disponibles), no items del usuario: se atenúan para no competir con los
    // contadores de "Lista actual" / "Comprar de nuevo", que sí son suyos.
    bool mutedCount = false,
  }) {
    final isExpanded = _expandedSections.contains(sectionId);
    final theme = context.theme;
    final highlightColor =
        accentColor ?? (isAccent ? AppColors.accentGreen : theme.textPrimary);
    final backgroundColor = isExpanded
        ? highlightColor.withValues(alpha: theme.isDarkMode ? 0.14 : 0.10)
        : theme.surface;

    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 4),
        child: InkWell(
          onTap: () => _toggleSection(sectionId),
          borderRadius: BorderRadius.circular(22),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: BoxDecoration(
              color: backgroundColor,
              borderRadius: BorderRadius.circular(22),
              border: Border.all(
                color: isExpanded
                    ? highlightColor.withValues(alpha: 0.26)
                    : theme.border.withValues(alpha: 0.55),
              ),
              boxShadow: [
                BoxShadow(
                  color: theme.shadowBase.withValues(
                    alpha: theme.isDarkMode ? 0.12 : 0.025,
                  ),
                  blurRadius: 10,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Row(
              children: [
                if (emoji != null || categoryId != null) ...[
                  Container(
                    width: 34,
                    height: 34,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: highlightColor.withValues(alpha: 0.10),
                      borderRadius: BorderRadius.circular(AppRadii.sm),
                    ),
                    child: ShoppingIcon(
                      categoryId: categoryId,
                      fallbackEmoji: emoji,
                      allowCategoryFallback: true,
                      size: 30,
                      color: highlightColor,
                    ),
                  ),
                  const SizedBox(width: 12),
                ],
                Expanded(
                  child: Text(
                    title,
                    style: AppTypography.cardTitle.copyWith(
                      fontSize: 17,
                      color: isExpanded ? highlightColor : theme.textPrimary,
                    ),
                  ),
                ),
                if (count != null) ...[
                  const SizedBox(width: 10),
                  if (mutedCount)
                    Text(
                      '$count',
                      style: AppTypography.caption.copyWith(
                        fontWeight: FontWeight.w700,
                        color: theme.textMuted.withValues(
                          alpha: isExpanded ? 0.9 : 0.7,
                        ),
                      ),
                    )
                  else
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: highlightColor.withValues(alpha: 0.10),
                        borderRadius: BorderRadius.circular(AppRadii.pill),
                      ),
                      child: Text(
                        '$count',
                        style: AppTypography.caption.copyWith(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: highlightColor.withValues(
                            alpha: isExpanded ? 1 : 0.82,
                          ),
                        ),
                      ),
                    ),
                ],
                const SizedBox(width: 8),
                AnimatedRotation(
                  turns: isExpanded ? 0.5 : 0.0,
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOutCubic,
                  child: Icon(
                    Icons.keyboard_arrow_down_rounded,
                    color: isExpanded ? highlightColor : theme.textSecondary,
                    size: 22,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildStaticSectionTitle(
    String title, {
    String? emoji,
    int? count,
    Color? accentColor,
  }) {
    final color = accentColor ?? context.theme.textPrimary;

    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 10, 20, 8),
        child: Row(
          children: [
            if (emoji != null) ...[
              Text(
                emoji,
                style: AppTypography.body.copyWith(
                  fontSize: 18,
                  fontWeight: FontWeight.w400,
                ),
              ),
              const SizedBox(width: 10),
            ],
            Expanded(
              child: Text(
                title,
                style: AppTypography.sectionTitle.copyWith(
                  color: color,
                ),
              ),
            ),
            if (count != null)
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(AppRadii.pill),
                ),
                child: Text(
                  '$count',
                  style: AppTypography.caption.copyWith(
                    fontWeight: FontWeight.w700,
                    color: color,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildPredefinedGrid(
    Map<String, dynamic> cat,
    List<ShoppingItemModel> pending,
    List<ShoppingItemModel> done,
  ) {
    final predefined = ShoppingPredefined.itemsForCategory(cat['id'], context);
    if (predefined.isEmpty) {
      return const SliverToBoxAdapter(child: SizedBox());
    }

    final catColor = Color(cat['color'] as int);

    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.md,
        AppSpacing.sm,
        AppSpacing.md,
        AppSpacing.md,
      ),
      sliver: SliverGrid(
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 3,
          childAspectRatio: 0.85,
          crossAxisSpacing: 10,
          mainAxisSpacing: 10,
        ),
        delegate: SliverChildBuilderDelegate(
          (ctx, i) {
            final prefItem = predefined[i];
            final name = prefItem['name']!;
            final nameKey = shoppingCatalogKeyForName(name);
            final isPending = pending.any((item) {
              return item.name.toLowerCase() == name.toLowerCase() ||
                  (nameKey != null && item.nameKey == nameKey);
            });

            return _PredefinedItemTile(
              item: prefItem,
              categoryId: cat['id'] as String,
              nameKey: nameKey,
              catColor: catColor,
              isPending: isPending,
              onTap: () => _handleSelection(
                name,
                pending,
                done,
                emoji: prefItem['emoji'],
                category: cat['id'],
                nameKey: nameKey,
                preserveCatalogScroll: true,
              ),
            );
          },
          childCount: predefined.length,
        ),
      ),
    );
  }

  Widget _buildBottomOverlay(
    List<ShoppingItemModel> pending,
    List<ShoppingItemModel> done,
  ) {
    final t = AppLocalizations.of(context);
    final isKeyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
    final maxSuggestionsHeight = isKeyboardOpen ? 320.0 : 420.0;
    return TextFieldTapRegion(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ValueListenableBuilder<List<Map<String, String>>>(
            valueListenable: _suggestionsVal,
            builder: (context, suggestions, child) {
              if (suggestions.isEmpty) return const SizedBox();
              return ConstrainedBox(
                constraints: BoxConstraints(maxHeight: maxSuggestionsHeight),
                child: Padding(
                  padding: const EdgeInsets.all(AppSpacing.xs),
                  child: Material(
                    color: context.theme.surface,
                    elevation: 3,
                    borderRadius: BorderRadius.circular(AppRadii.md),
                    clipBehavior: Clip.antiAlias,
                    child: Scrollbar(
                      thumbVisibility: suggestions.length > 4,
                      child: ListView.builder(
                        padding: EdgeInsets.zero,
                        shrinkWrap: true,
                        physics: suggestions.length > 4
                            ? const BouncingScrollPhysics()
                            : const NeverScrollableScrollPhysics(),
                        itemCount: suggestions.length,
                        itemBuilder: (context, index) {
                          final s = suggestions[index];
                          final nameKey = s['nameKey'];
                          final alreadyListed = pending.any((item) =>
                              (nameKey != null &&
                                  nameKey.isNotEmpty &&
                                  item.nameKey == nameKey) ||
                              item.name.toLowerCase() ==
                                  s['name']!.toLowerCase());
                          return ListTile(
                            leading: ShoppingIcon(
                              productKey: nameKey == null || nameKey.isEmpty
                                  ? null
                                  : nameKey,
                              categoryId: s['category'],
                              fallbackEmoji: s['emoji'],
                              allowProductAsset: true,
                              size: 34,
                            ),
                            title: Text(
                              s['name']!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style:
                                  TextStyle(color: context.theme.textPrimary),
                            ),
                            trailing: Icon(
                              alreadyListed
                                  ? Icons.check_rounded
                                  : Icons.add_circle_outline,
                              color: alreadyListed
                                  ? context.theme.textSecondary
                                  : context.theme.primary,
                            ),
                            onTap: () => _handleSelection(
                              s['name']!,
                              pending,
                              done,
                              emoji: s['emoji'],
                              category: s['category'],
                              nameKey: nameKey == null || nameKey.isEmpty
                                  ? null
                                  : nameKey,
                              keepKeyboardReady: true,
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
          Container(
            padding: const EdgeInsets.only(
              left: AppSpacing.md,
              right: AppSpacing.md,
              top: AppSpacing.sm,
              bottom: AppSpacing.md,
            ),
            decoration: BoxDecoration(
              color: context.theme.surface,
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.1),
                  blurRadius: 10,
                  offset: const Offset(0, -4),
                ),
              ],
            ),
            child: SafeArea(
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _inputController,
                      focusNode: _inputFocus,
                      style: TextStyle(color: context.theme.textPrimary),
                      onTapOutside: (_) {},
                      onEditingComplete: () {},
                      decoration: InputDecoration(
                        hintText: t.shoppingSearchHint,
                        hintStyle: TextStyle(color: context.theme.textMuted),
                        filled: true,
                        fillColor: context.theme.surfaceVariant.withValues(
                          alpha: context.theme.isDarkMode ? 0.72 : 1,
                        ),
                        prefixIcon: Icon(
                          Icons.search_outlined,
                          color: context.theme.textMuted,
                        ),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 20,
                          vertical: 14,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(AppRadii.xl),
                          borderSide: BorderSide.none,
                        ),
                      ),
                      onSubmitted: (val) => _handleSelection(
                        val,
                        pending,
                        done,
                        keepKeyboardReady: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  ValueListenableBuilder<TextEditingValue>(
                    valueListenable: _inputController,
                    builder: (context, value, child) => AnimatedPress(
                      scale: 0.93,
                      semanticLabel: t.shoppingFocusInput,
                      onTap: value.text.trim().isEmpty
                          ? null
                          : () => _handleSelection(
                                value.text,
                                pending,
                                done,
                                keepKeyboardReady: true,
                              ),
                      child: child!,
                    ),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 220),
                      curve: Curves.easeOutCubic,
                      width: 52,
                      height: 52,
                      decoration: BoxDecoration(
                        color: _showAddSuccess
                            ? AppColors.primary
                            : context.theme.elevatedSurface,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: _showAddSuccess
                              ? AppColors.primary.withValues(alpha: 0.82)
                              : AppColors.primary.withValues(alpha: 0.20),
                          width: 1.2,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: (_showAddSuccess
                                    ? AppColors.primary
                                    : context.theme.shadowBase)
                                .withValues(
                              alpha: _showAddSuccess
                                  ? 0.22
                                  : (context.theme.isDarkMode ? 0.18 : 0.06),
                            ),
                            blurRadius: _showAddSuccess ? 18 : 12,
                            offset: Offset(0, _showAddSuccess ? 6 : 4),
                          ),
                        ],
                      ),
                      child: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 180),
                        switchInCurve: Curves.easeOutBack,
                        switchOutCurve: Curves.easeInCubic,
                        transitionBuilder: (child, animation) {
                          return FadeTransition(
                            opacity: animation,
                            child: ScaleTransition(
                              scale: animation,
                              child: child,
                            ),
                          );
                        },
                        child: _showAddSuccess
                            ? const Icon(
                                Icons.check_rounded,
                                key: ValueKey('success'),
                                color: Colors.white,
                                size: 26,
                              )
                            : const Icon(
                                Icons.add_rounded,
                                key: ValueKey('idle'),
                                color: AppColors.primary,
                                size: 28,
                              ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final shoppingState = ref.watch(shoppingItemsProvider);

    return Scaffold(
      backgroundColor: context.theme.scaffoldBackground,
      body: shoppingState.when(
        skipLoadingOnReload: true,
        loading: () => _buildShimmerGrid(),
        error: (error, stackTrace) => AppErrorState(
          message: t.commonError,
          onRetry: () => ref.invalidate(shoppingItemsProvider),
        ),
        data: (items) {
          final pending = items.where((i) => !i.completed).toList();
          // Deduplicate completed items by name (case-insensitive), keeping the latest
          final seenNames = <String>{};
          final done = items.where((i) => i.completed).where((i) {
            final key = i.name.toLowerCase().trim();
            return seenNames.add(key);
          }).toList();

          return Column(
            children: [
              Expanded(
                child: GestureDetector(
                  onTap: () => FocusScope.of(context).unfocus(),
                  child: RefreshIndicator(
                    onRefresh: () async {
                      ref.invalidate(shoppingItemsProvider);
                    },
                    color: AppColors.primary,
                    child: EdgeFade(
                      fadeStart: false,
                      fadeEnd: true,
                      child: CustomScrollView(
                        controller: _scrollController,
                        physics: const BouncingScrollPhysics(
                          parent: AlwaysScrollableScrollPhysics(),
                        ),
                        slivers: [
                          _buildStaticSectionTitle(
                            t.shoppingListTitle,
                            count: pending.length,
                            accentColor: AppColors.primary,
                          ),
                          SliverToBoxAdapter(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: AppSpacing.lg,
                              ),
                              child: Align(
                                alignment: AlignmentDirectional.centerStart,
                                child: OutlinedButton.icon(
                                  icon:
                                      const Icon(Icons.shopping_cart_outlined),
                                  label: Text(t.shoppingSupermarketMode),
                                  onPressed: () {
                                    _inputFocus.unfocus();
                                    Navigator.of(context).push<void>(
                                      MaterialPageRoute(
                                        builder: (_) => SupermarketScreen(
                                          onToggle: _toggleItem,
                                          startedAt: DateTime.now(),
                                        ),
                                      ),
                                    );
                                  },
                                ),
                              ),
                            ),
                          ),
                          // -- EMPTY STATE / PENDING LIST HEADER ------------------------
                          // Card compacta a propósito: cuando la lista quedó
                          // resuelta, lo accionable ("Comprar de nuevo" y las
                          // categorías) debe quedar arriba del fold, no un
                          // hero de pantalla completa.
                          if (pending.isEmpty)
                            SliverToBoxAdapter(
                              child: Padding(
                                padding:
                                    const EdgeInsets.fromLTRB(20, 8, 20, 6),
                                child: TweenAnimationBuilder<double>(
                                  duration: const Duration(milliseconds: 450),
                                  tween: Tween(begin: 0.0, end: 1.0),
                                  curve: Curves.easeOutCubic,
                                  builder: (context, value, child) => Opacity(
                                    opacity: value,
                                    child: Transform.translate(
                                      offset: Offset(0, 8 * (1 - value)),
                                      child: child,
                                    ),
                                  ),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 16,
                                      vertical: 14,
                                    ),
                                    decoration: BoxDecoration(
                                      color: context.theme.surface,
                                      borderRadius: BorderRadius.circular(22),
                                      border: Border.all(
                                        color: AppColors.accentGreen
                                            .withValues(alpha: 0.22),
                                      ),
                                      boxShadow: context.theme.cardShadow,
                                    ),
                                    child: Row(
                                      children: [
                                        Container(
                                          width: 44,
                                          height: 44,
                                          decoration: BoxDecoration(
                                            gradient: LinearGradient(
                                              begin: Alignment.topLeft,
                                              end: Alignment.bottomRight,
                                              colors: [
                                                AppColors.primary
                                                    .withValues(alpha: 0.14),
                                                AppColors.accentGreen
                                                    .withValues(alpha: 0.12),
                                              ],
                                            ),
                                            shape: BoxShape.circle,
                                          ),
                                          child: const Icon(
                                            Icons.shopping_basket_outlined,
                                            size: 22,
                                            color: AppColors.primary,
                                          ),
                                        ),
                                        const SizedBox(width: 12),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                done.isEmpty
                                                    ? t.shoppingEmptyFirstLineDone
                                                    : t.shoppingEmptyFirstLineBought,
                                                maxLines: 2,
                                                overflow: TextOverflow.ellipsis,
                                                style: AppTypography.cardTitle
                                                    .copyWith(
                                                  fontSize: 15.5,
                                                  height: 1.2,
                                                  color:
                                                      context.theme.textPrimary,
                                                ),
                                              ),
                                              const SizedBox(height: 3),
                                              Text(
                                                t.shoppingEmptyHint,
                                                maxLines: 2,
                                                overflow: TextOverflow.ellipsis,
                                                style: AppTypography.caption
                                                    .copyWith(
                                                  fontSize: 12.5,
                                                  height: 1.3,
                                                  color: context
                                                      .theme.textSecondary,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            )
                          else ...[
                            // Mostramos la grilla de pendientes si no esta vacio.
                            SliverPadding(
                              padding: const EdgeInsets.fromLTRB(
                                AppSpacing.md,
                                AppSpacing.md,
                                AppSpacing.md,
                                AppSpacing.lg,
                              ),
                              sliver: SliverGrid(
                                gridDelegate:
                                    const SliverGridDelegateWithFixedCrossAxisCount(
                                  crossAxisCount: 3,
                                  childAspectRatio: 0.85,
                                  crossAxisSpacing: 10,
                                  mainAxisSpacing: 10,
                                ),
                                delegate: SliverChildBuilderDelegate(
                                  (ctx, i) {
                                    final item = pending[i];
                                    return TweenAnimationBuilder<double>(
                                      key: ValueKey(item.id),
                                      duration:
                                          const Duration(milliseconds: 300),
                                      tween: Tween(begin: 0.0, end: 1.0),
                                      curve: Curves.easeOutCubic,
                                      builder: (context, value, child) =>
                                          Opacity(
                                        opacity: value,
                                        child: Transform.translate(
                                          offset: Offset(0, 15 * (1 - value)),
                                          child: child,
                                        ),
                                      ),
                                      child: _ShoppingItemTile(
                                        item: item,
                                        onToggle: () => _toggleItem(item),
                                        onDelete: () => _deleteItem(item),
                                      ),
                                    );
                                  },
                                  childCount: pending.length,
                                ),
                              ),
                            ),
                          ],
                          if (done.isNotEmpty) ...[
                            _buildSectionHeader(
                              t.shoppingRecentSection,
                              'recent',
                              accentColor: AppColors.accentGreen,
                              count: done.length,
                            ),
                            if (_expandedSections.contains('recent'))
                              SliverPadding(
                                padding: const EdgeInsets.fromLTRB(
                                  AppSpacing.md,
                                  AppSpacing.sm,
                                  AppSpacing.md,
                                  AppSpacing.md,
                                ),
                                sliver: SliverGrid(
                                  gridDelegate:
                                      const SliverGridDelegateWithFixedCrossAxisCount(
                                    crossAxisCount: 4,
                                    childAspectRatio: 0.85,
                                    crossAxisSpacing: 10,
                                    mainAxisSpacing: 10,
                                  ),
                                  delegate: SliverChildBuilderDelegate(
                                    (ctx, i) {
                                      final item = done[i];
                                      return TweenAnimationBuilder<double>(
                                        key: ValueKey(item.id),
                                        duration:
                                            const Duration(milliseconds: 300),
                                        tween: Tween(begin: 0.0, end: 1.0),
                                        curve: Curves.easeOutCubic,
                                        builder: (context, value, child) =>
                                            Opacity(
                                          opacity: value,
                                          child: child,
                                        ),
                                        child: _ShoppingItemTile(
                                          item: item,
                                          onToggle: () => _toggleItem(item),
                                          onDelete: () => _deleteItem(item),
                                          isCompleted: true,
                                          isFreshlyCompleted:
                                              _completedThisSession.contains(
                                            item.id,
                                          ),
                                        ),
                                      );
                                    },
                                    childCount: done.length,
                                  ),
                                ),
                              ),
                          ],

                          _buildStaticSectionTitle(
                            t.shoppingCategoriesSection,
                          ),
                          // -- CATEGORIES SECTIONS ---------------------------------
                          for (final cat in ShoppingCategories.all
                              .where((cat) => cat['id'] != 'general')) ...[
                            _buildSectionHeader(
                              localizedShoppingCategoryName(
                                context,
                                cat['id'] as String,
                                fallback: cat['name'] as String?,
                              ),
                              cat['id'],
                              emoji: cat['emoji'],
                              accentColor: Color(cat['color'] as int),
                              categoryId: cat['id'] as String,
                              count: ShoppingPredefined.itemsForCategory(
                                cat['id'],
                                context,
                              ).length,
                              mutedCount: true,
                            ),
                            if (_expandedSections.contains(cat['id']))
                              _buildPredefinedGrid(cat, pending, done),
                          ],

                          const SliverToBoxAdapter(
                            child: SizedBox(height: 100),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              _buildBottomOverlay(pending, done),
            ],
          );
        },
      ),
    );
  }

  Widget _buildShimmerGrid() {
    return ShimmerLoading(
      child: GridView.builder(
        padding: const EdgeInsets.all(AppSpacing.md),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 3,
          childAspectRatio: 0.85,
          crossAxisSpacing: 10,
          mainAxisSpacing: 10,
        ),
        itemCount: 9,
        itemBuilder: (context, index) => Container(
          decoration: BoxDecoration(
            color: context.theme.surface,
            borderRadius: BorderRadius.circular(AppRadii.lg),
          ),
        ),
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// Components
// -----------------------------------------------------------------------------

class _PredefinedItemTile extends StatelessWidget {
  final Map<String, String> item;
  final String categoryId;
  final String? nameKey;
  final Color catColor;
  final bool isPending;
  final VoidCallback onTap;

  const _PredefinedItemTile({
    required this.item,
    required this.categoryId,
    required this.nameKey,
    required this.catColor,
    required this.isPending,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedPress(
      onTap: () {
        AppHaptics.tap();
        onTap.call();
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        decoration: BoxDecoration(
          color: isPending
              ? context.theme.surfaceContainer.withValues(alpha: 0.22)
              : catColor.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: isPending
                ? context.theme.border.withValues(alpha: 0.40)
                : catColor.withValues(alpha: 0.28),
            width: 1.2,
          ),
          boxShadow: [
            BoxShadow(
              color: context.theme.shadow.withValues(alpha: 0.025),
              blurRadius: 10,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            ShoppingIcon(
              productKey: nameKey,
              categoryId: categoryId,
              fallbackEmoji: item['emoji'],
              allowProductAsset: true,
              size: 48,
              opacity: isPending ? 0.42 : 1,
            ),
            const SizedBox(height: 6),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xxs),
              child: Text(
                item['name']!,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: AppTypography.caption.copyWith(
                  fontSize: 11,
                  height: 1.1,
                  color: isPending
                      ? context.theme.textMuted
                      : context.theme.textPrimary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ShoppingItemTile extends StatelessWidget {
  final ShoppingItemModel item;
  final VoidCallback onToggle;
  final VoidCallback onDelete;
  final bool isCompleted;
  final bool isFreshlyCompleted;

  const _ShoppingItemTile({
    required this.item,
    required this.onToggle,
    required this.onDelete,
    this.isCompleted = false,
    this.isFreshlyCompleted = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final catInfo = ShoppingCategories.all.firstWhere(
      (c) => c['id'] == item.category,
      orElse: () => ShoppingCategories.all.first,
    );
    final catColor = Color(catInfo['color'] as int);
    final pendingBackground = theme.isDarkMode
        ? theme.surface
        : Color.alphaBlend(
            theme.surfaceVariant.withValues(alpha: 0.72),
            theme.surface,
          );
    final pendingBorder = theme.isDarkMode
        ? theme.border.withValues(alpha: 0.72)
        : theme.border.withValues(alpha: 0.85);

    final baseSurface = isCompleted
        ? theme.surfaceContainer.withValues(alpha: 0.28)
        : pendingBackground;
    final baseBorder =
        isCompleted ? theme.border.withValues(alpha: 0.52) : pendingBorder;
    final baseShadow = isCompleted
        ? <BoxShadow>[]
        : [
            BoxShadow(
              color: theme.shadowBase.withValues(
                alpha: theme.isDarkMode ? 0.14 : 0.03,
              ),
              blurRadius: 14,
              offset: const Offset(0, 7),
            ),
            BoxShadow(
              color: catColor.withValues(
                alpha: theme.isDarkMode ? 0.04 : 0.018,
              ),
              blurRadius: 6,
              offset: const Offset(0, 2),
            ),
          ];

    return AppCompletionFeedback(
      isCompleting: isFreshlyCompleted,
      accentColor: catColor,
      surfaceColor: baseSurface,
      borderColor: baseBorder,
      boxShadow: baseShadow,
      borderRadius: BorderRadius.circular(22),
      borderWidth: isCompleted ? 1.0 : 1.2,
      popScale: 0.018,
      completionSurfaceAlpha: 0.075,
      completionBorderAlpha: 0.32,
      shadowBaseAlpha: 0.035,
      shadowPulseAlpha: 0.050,
      shadowPulseBlur: 9,
      builder: (context, progress, pulse, completionColor) {
        return AnimatedPress(
          scale: 0.96,
          onTap: () {
            AppHaptics.tap();
            onToggle();
          },
          onLongPress: () {
            ShoppingItemSheet.show(context, item: item);
          },
          child: Stack(
            children: [
              Align(
                alignment: Alignment.center,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    ShoppingIcon(
                      // Items viejos (pre-nameKey) tienen nameKey=null en DB;
                      // derivamos la clave del nombre para que igual matcheen
                      // el manifest de iconos remotos.
                      productKey:
                          item.nameKey ?? shoppingCatalogKeyForName(item.name),
                      categoryId: item.category,
                      fallbackEmoji: item.emoji.isNotEmpty
                          ? item.emoji
                          : catInfo['emoji'] as String,
                      allowProductAsset: true,
                      size: isCompleted ? 34 : 56,
                      opacity: isCompleted ? 0.78 : 1,
                    ),
                    const SizedBox(height: 8),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.xxs,
                      ),
                      child: Text(
                        localizedShoppingItemName(context, item),
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: isCompleted ? 11 : 13,
                          height: 1.1,
                          color: isCompleted
                              ? theme.textSecondary
                              : theme.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              // La sección "Comprar de nuevo" es un atajo para RE-AGREGAR: el
              // badge muestra "+" (acción) y solo muestra el check como
              // feedback momentáneo cuando el item se acaba de marcar comprado.
              if (isCompleted)
                Positioned(
                  right: 6,
                  top: 6,
                  child: Transform.scale(
                    scale: 1 + (pulse * 0.18),
                    child: Container(
                      padding: const EdgeInsets.all(AppSpacing.xxs),
                      decoration: BoxDecoration(
                        color: Color.lerp(
                          AppColors.accentGreen,
                          completionColor,
                          progress,
                        ),
                        shape: BoxShape.circle,
                        boxShadow: [
                          if (progress > 0)
                            BoxShadow(
                              color: completionColor.withValues(alpha: 0.18),
                              blurRadius: 8,
                              offset: const Offset(0, 4),
                            ),
                        ],
                      ),
                      child: Icon(
                        isFreshlyCompleted ? Icons.check : Icons.add_rounded,
                        size: 12,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
