import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:homesync_client/core/theme/app_design_tokens.dart';
import 'package:homesync_client/core/theme/app_spacing.dart';
import 'package:homesync_client/core/theme/app_theme_extension.dart';
import 'package:homesync_client/shared/widgets/animated_press.dart';

/// Wrap the tab content of the main shell with this when the outer Scaffold
/// uses `extendBody` + a floating [CustomBottomNav].
///
/// `extendBody` raises MediaQuery.padding.bottom to the nav height, but nested
/// Scaffolds ignore that padding when placing their FloatingActionButtons
/// (the FAB slot only respects viewPadding). Raising viewPadding.bottom to the
/// same clearance makes inner Scaffolds float their FABs above the nav pill
/// using Flutter's own safe-area logic.
class NavClearance extends StatelessWidget {
  final Widget child;

  const NavClearance({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    // Always return the SAME tree shape (a MediaQuery wrapping `child`),
    // varying only its data. A conditional `return child` vs
    // `return MediaQuery(child: child)` would change the element type at this
    // position whenever the branch flips — and it flips every time the soft
    // keyboard opens, because the IME collapses padding.bottom below
    // viewPadding.bottom. That remounted the entire tab subtree, dropping
    // focus on any open TextField and snapping the keyboard shut (e.g. the
    // shopping search field would open then immediately close the IME).
    final raiseClearance = mq.padding.bottom > mq.viewPadding.bottom;
    return MediaQuery(
      data: raiseClearance
          ? mq.copyWith(
              viewPadding: mq.viewPadding.copyWith(bottom: mq.padding.bottom),
            )
          : mq,
      child: child,
    );
  }
}

class CustomBottomNavItem {
  final int index;
  final IconData icon;
  final IconData selectedIcon;
  final String label;

  /// Optional anchor key — used by the onboarding coachmark tour to spotlight
  /// a specific tab. Attached to the tile's outermost widget so its global
  /// rect can be measured.
  final GlobalKey? anchorKey;

  const CustomBottomNavItem({
    required this.index,
    required this.icon,
    required this.selectedIcon,
    required this.label,
    this.anchorKey,
  });
}

class CustomBottomNav extends StatelessWidget {
  final int currentIndex;
  final List<CustomBottomNavItem> items;
  final ValueChanged<int> onTap;
  final VoidCallback? onAction;
  final String? actionLabel;

  const CustomBottomNav({
    super.key,
    required this.currentIndex,
    required this.items,
    required this.onTap,
    this.onAction,
    this.actionLabel,
  });

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;

    return SafeArea(
      minimum: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Container(
        // Shadow lives outside the ClipRRect so the blur doesn't erase it.
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(AppRadii.xl),
          boxShadow: AppElevation.floating(
            color: theme.shadowBase,
            isDarkMode: theme.isDarkMode,
          ),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(AppRadii.xl),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
            child: Container(
              constraints: const BoxConstraints(minHeight: 60),
              padding: const EdgeInsets.all(AppSpacing.xs),
              decoration: BoxDecoration(
                // Translucent so the page content reads through the blur.
                color: theme.navigationSurface.withValues(
                  alpha: theme.isDarkMode ? 0.62 : 0.70,
                ),
                borderRadius: BorderRadius.circular(AppRadii.xl),
                border: Border.all(
                  color: theme.border
                      .withValues(alpha: theme.isDarkMode ? 0.48 : 0.72),
                ),
              ),
              child: Row(
                children: [
                  for (var index = 0; index < items.length; index++) ...[
                    if (onAction != null && index == items.length ~/ 2)
                      Expanded(
                        child: Center(
                          heightFactor: 1,
                          child: AnimatedPress(
                            onTap: onAction,
                            semanticLabel: actionLabel,
                            excludeChildSemantics: true,
                            child: Container(
                              width: 48,
                              height: 48,
                              decoration: BoxDecoration(
                                color: theme.primary,
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(
                                Icons.add_rounded,
                                color: Colors.white,
                                size: 28,
                              ),
                            ),
                          ),
                        ),
                      ),
                    Expanded(
                      child: _CustomBottomNavTile(
                        item: items[index],
                        isSelected: currentIndex == items[index].index,
                        onTap: () => onTap(items[index].index),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _CustomBottomNavTile extends StatelessWidget {
  final CustomBottomNavItem item;
  final bool isSelected;
  final VoidCallback onTap;

  const _CustomBottomNavTile({
    required this.item,
    required this.isSelected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    // textSecondary y no textMuted: los tabs no seleccionados tienen que
    // leerse igual (textMuted no llega a contraste AA sobre la barra).
    final foreground = isSelected ? theme.primary : theme.textSecondary;

    // Un solo nodo por tab: sin excludeSemantics el lector leía la etiqueta
    // dos veces (la del Semantics y la del Text de abajo).
    return Semantics(
      button: true,
      selected: isSelected,
      label: item.label,
      onTap: onTap,
      excludeSemantics: true,
      child: AnimatedPress(
        key: item.anchorKey,
        scale: 0.94,
        onTap: onTap,
        child: AnimatedContainer(
          duration: AppMotion.normal,
          curve: AppMotion.standard,
          margin: const EdgeInsets.symmetric(horizontal: 2),
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 7),
          decoration: BoxDecoration(
            color: isSelected
                ? theme.primary
                    .withValues(alpha: theme.isDarkMode ? 0.18 : 0.10)
                : Colors.transparent,
            borderRadius: AppRadii.inner(AppRadii.xl, AppSpacing.xs),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedSwitcher(
                duration: AppMotion.fast,
                switchInCurve: Curves.easeOutBack,
                switchOutCurve: Curves.easeInCubic,
                transitionBuilder: (child, animation) => FadeTransition(
                  opacity: animation,
                  child: ScaleTransition(scale: animation, child: child),
                ),
                child: Icon(
                  isSelected ? item.selectedIcon : item.icon,
                  key: ValueKey('${item.label}-$isSelected'),
                  color: foreground,
                  size: 20,
                ),
              ),
              const SizedBox(height: 4),
              // En pantallas de 360 dp "Finanzas" no entra a 11 sp: se achica
              // un poco antes que cortarse con puntos suspensivos.
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  item.label,
                  maxLines: 1,
                  style: TextStyle(
                    color: isSelected ? theme.textPrimary : theme.textSecondary,
                    fontSize: 12,
                    fontWeight: isSelected ? FontWeight.w700 : FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
