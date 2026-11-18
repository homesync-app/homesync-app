import 'package:flutter/material.dart';
import 'package:homesync_client/core/providers/currency_provider.dart';
import 'package:homesync_client/core/theme/app_colors.dart';
import 'package:homesync_client/core/theme/app_design_tokens.dart';
import 'package:homesync_client/core/theme/app_spacing.dart';
import 'package:homesync_client/core/theme/app_theme_extension.dart';
import 'package:homesync_client/core/utils/amount_input.dart';
import 'package:homesync_client/l10n/generated/app_localizations.dart';

class ExpenseFormHeader extends StatelessWidget {
  final bool isEditing;
  final bool isIncome;
  final VoidCallback onClose;
  final VoidCallback? onDelete;

  const ExpenseFormHeader({
    super.key,
    required this.isEditing,
    required this.isIncome,
    required this.onClose,
    this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final t = AppLocalizations.of(context);
    final title = isEditing
        ? (isIncome
            ? t.expensesFormHeaderEditIncome
            : t.expensesFormHeaderEditExpense)
        : (isIncome
            ? t.expensesFormHeaderNewIncome
            : t.expensesFormHeaderNewExpense);

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              IconButton(
                tooltip: t.commonClose,
                icon: const Icon(
                  Icons.close_rounded,
                  color: AppColors.textPrimary,
                ),
                onPressed: onClose,
              ),
              if (isEditing)
                IconButton(
                  tooltip: t.commonDelete,
                  icon: const Icon(
                    Icons.delete_outline_rounded,
                    color: AppColors.accentRed,
                  ),
                  onPressed: onDelete,
                )
              else
                const SizedBox(width: 48),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            title,
            textAlign: TextAlign.center,
            style: AppTypography.heroAmount.copyWith(
              fontSize: 24,
              color: theme.textPrimary,
            ),
          ),
        ],
      ),
    );
  }
}

class ExpenseSectionIntro extends StatelessWidget {
  final String eyebrow;
  final String title;

  const ExpenseSectionIntro({
    super.key,
    required this.eyebrow,
    required this.title,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          eyebrow.toUpperCase(),
          style: AppTypography.eyebrow.copyWith(
            color: AppColors.textSecondary,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          title,
          style: AppTypography.cardTitle.copyWith(
            fontSize: 18,
            fontWeight: FontWeight.w800,
            color: AppColors.textPrimary,
          ),
        ),
      ],
    );
  }
}

class ExpenseTypeOption extends StatelessWidget {
  final String label;
  final bool isSelected;
  final VoidCallback onTap;

  const ExpenseTypeOption({
    super.key,
    required this.label,
    required this.isSelected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: SizedBox(
        height: 52,
        child: Center(
          child: AnimatedDefaultTextStyle(
            duration: const Duration(milliseconds: 200),
            style: TextStyle(
              color: isSelected ? Colors.white : theme.textSecondary,
              fontWeight: isSelected ? FontWeight.w900 : FontWeight.w700,
              fontSize: 16,
              letterSpacing: isSelected ? -0.2 : 0,
            ),
            child: Text(label),
          ),
        ),
      ),
    );
  }
}

class ExpenseActionTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  final VoidCallback onTap;

  const ExpenseActionTile({
    super.key,
    required this.icon,
    required this.label,
    required this.value,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(AppSpacing.md),
        decoration: BoxDecoration(
          color: theme.surface,
          borderRadius: BorderRadius.circular(AppRadii.lg),
          border: Border.all(color: theme.border.withValues(alpha: 0.85)),
          boxShadow: [
            BoxShadow(
              color: theme.shadowBase.withValues(
                alpha: theme.isDarkMode ? 0.18 : 0.02,
              ),
              blurRadius: 10,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: AppTypography.caption.copyWith(
                fontWeight: FontWeight.w500,
                color: theme.textSecondary,
              ),
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                Icon(icon, size: 16, color: AppColors.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    value,
                    style: TextStyle(
                      color: theme.textPrimary,
                      fontWeight: FontWeight.w700,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class ExpenseInfoBox extends StatelessWidget {
  final String text;
  final Color color;

  const ExpenseInfoBox({
    super.key,
    required this.text,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.045),
        border: Border.all(color: color.withValues(alpha: 0.12)),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Text(
        text,
        style: AppTypography.caption.copyWith(
          fontSize: 13,
          fontWeight: FontWeight.w500,
          color: color == theme.textSecondary
              ? theme.textSecondary
              : color.withValues(alpha: 0.82),
        ),
      ),
    );
  }
}

class ExpenseAmountField extends StatefulWidget {
  final TextEditingController controller;

  /// Symbol, separators and decimals of the field.
  final AppCurrency currency;
  final ValueChanged<String> onChanged;
  final bool showScanAction;
  final bool isScanningReceipt;
  final bool hasScanResult;
  final int ocrRevealTrigger;
  final VoidCallback? onOcrRevealComplete;
  final VoidCallback? onScanReceipt;

  /// Long-press en el botón de scan: escanear desde la galería.
  final VoidCallback? onScanReceiptLongPress;

  /// El OCR leyó el ticket con baja confianza: resaltar el campo en ámbar
  /// hasta que el usuario revise/edite el monto.
  final bool uncertainAmount;

  const ExpenseAmountField({
    super.key,
    required this.controller,
    required this.currency,
    required this.onChanged,
    this.showScanAction = false,
    this.isScanningReceipt = false,
    this.hasScanResult = false,
    this.ocrRevealTrigger = 0,
    this.onOcrRevealComplete,
    this.onScanReceipt,
    this.onScanReceiptLongPress,
    this.uncertainAmount = false,
  });

  @override
  State<ExpenseAmountField> createState() => _ExpenseAmountFieldState();
}

class _ExpenseAmountFieldState extends State<ExpenseAmountField>
    with SingleTickerProviderStateMixin {
  late final AnimationController _revealController;
  final FocusNode _amountFocusNode = FocusNode();
  double _ocrStartAmount = 0;
  double _ocrTargetAmount = 0;
  String _ocrTargetText = '';
  bool _isAnimatingOcrAmount = false;

  @override
  void initState() {
    super.initState();
    _revealController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 820),
      value: 1,
    )
      ..addListener(_syncAnimatedOcrAmount)
      ..addStatusListener((status) {
        if (status == AnimationStatus.completed) {
          if (_isAnimatingOcrAmount && _ocrTargetText.isNotEmpty) {
            widget.controller.value = TextEditingValue(
              text: _ocrTargetText,
              selection: TextSelection.collapsed(offset: _ocrTargetText.length),
            );
          }
          _isAnimatingOcrAmount = false;
          widget.onOcrRevealComplete?.call();
        }
      });
  }

  @override
  void didUpdateWidget(covariant ExpenseAmountField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.ocrRevealTrigger != oldWidget.ocrRevealTrigger &&
        widget.ocrRevealTrigger > 0) {
      // didUpdateWidget corre DURANTE el build del padre. Mutar el controller
      // acá dispara el listener del Form ancestro → setState() durante build.
      // Diferimos el arranque del count-up al post-frame, cuando el árbol ya
      // está montado y mutar el controller es seguro.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _startOcrAmountCountUp();
        _revealController.forward(from: 0);
      });
    }
  }

  @override
  void dispose() {
    _revealController.removeListener(_syncAnimatedOcrAmount);
    _revealController.dispose();
    _amountFocusNode.dispose();
    super.dispose();
  }

  void _startOcrAmountCountUp() {
    final targetText = widget.controller.text;
    final target = _parseAmountText(targetText);
    if (target <= 0) {
      _isAnimatingOcrAmount = false;
      return;
    }

    final current = _parseAmountText(widget.controller.text);
    _ocrStartAmount = current > 0 && current != target ? current : 0;
    _ocrTargetAmount = target;
    _ocrTargetText = targetText;
    _isAnimatingOcrAmount = true;

    final initialText = _formatAnimatedAmount(_ocrStartAmount);
    widget.controller.value = TextEditingValue(
      text: initialText,
      selection: TextSelection.collapsed(offset: initialText.length),
    );
  }

  void _syncAnimatedOcrAmount() {
    if (!_isAnimatingOcrAmount || _ocrTargetAmount <= 0) return;
    final eased = Curves.easeOutCubic.transform(_revealController.value);
    final value =
        _ocrStartAmount + (_ocrTargetAmount - _ocrStartAmount) * eased;
    final formatted = _formatAnimatedAmount(value);
    if (widget.controller.text == formatted) return;
    widget.controller.value = TextEditingValue(
      text: formatted,
      selection: TextSelection.collapsed(offset: formatted.length),
    );
  }

  double _parseAmountText(String value) =>
      widget.currency.inputFormat.parse(value);

  String _formatAnimatedAmount(double value) {
    final format = widget.currency.inputFormat;
    // Whole numbers while rolling, unless the target itself has cents.
    if (_ocrTargetAmount == _ocrTargetAmount.roundToDouble()) {
      return format.format(value.round());
    }
    return format.format(value.clamp(0, _ocrTargetAmount));
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(24, 14, 24, 14),
      decoration: BoxDecoration(
        color: theme.surface,
        borderRadius: BorderRadius.circular(AppRadii.xxl),
        border: Border.all(
          color: widget.uncertainAmount
              ? AppColors.warning.withValues(alpha: 0.55)
              : theme.border.withValues(alpha: 0.82),
          width: 1,
        ),
        boxShadow: theme.cardShadow,
      ),
      child: Stack(
        alignment: Alignment.center,
        children: [
          Column(
            children: [
              Text(
                AppLocalizations.of(context).expensesFormAmountTotalLabel,
                style: AppTypography.caption.copyWith(
                  fontSize: 13,
                  color: theme.textSecondary,
                ),
              ),
              const SizedBox(height: 8),
              GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: _amountFocusNode.requestFocus,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    const SizedBox(width: double.infinity, height: 42),
                    AnimatedBuilder(
                      animation: _revealController,
                      builder: (context, child) {
                        final curved = Curves.easeOutCubic.transform(
                          _revealController.value,
                        );
                        return Transform.translate(
                          offset: Offset(0, (1 - curved) * 4),
                          child: Transform.scale(
                            scale: 0.985 + curved * 0.015,
                            child: child,
                          ),
                        );
                      },
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(right: 10, top: 2),
                            child: Text(
                              widget.currency.symbol,
                              style: AppTypography.sectionTitle.copyWith(
                                fontSize: 26,
                                fontWeight: FontWeight.w700,
                                color: theme.textMuted,
                              ),
                            ),
                          ),
                          // IntrinsicWidth: el campo abraza los dígitos, así el
                          // grupo "$ 123" queda realmente centrado (con ancho
                          // fijo el hueco vacío del campo corría todo a la
                          // izquierda y el subrayado quedaba descentrado).
                          ConstrainedBox(
                            constraints: const BoxConstraints(
                              minWidth: 28,
                              maxWidth: 150,
                            ),
                            child: IntrinsicWidth(
                              child: TextFormField(
                                autofocus: true,
                                focusNode: _amountFocusNode,
                                controller: widget.controller,
                                onChanged: widget.onChanged,
                                keyboardType:
                                    widget.currency.inputFormat.keyboardType,
                                inputFormatters: [
                                  AmountInputFormatter(
                                    widget.currency.inputFormat,
                                  ),
                                ],
                                style: AppTypography.heroAmount.copyWith(
                                  letterSpacing: -1.2,
                                  color: theme.textPrimary,
                                ),
                                textAlign: TextAlign.start,
                                decoration: InputDecoration(
                                  hintText: '0',
                                  hintStyle: TextStyle(
                                    color: theme.textMuted,
                                    fontWeight: FontWeight.w700,
                                  ),
                                  filled: false,
                                  fillColor: Colors.transparent,
                                  hoverColor: Colors.transparent,
                                  focusColor: Colors.transparent,
                                  border: InputBorder.none,
                                  enabledBorder: InputBorder.none,
                                  focusedBorder: InputBorder.none,
                                  disabledBorder: InputBorder.none,
                                  errorBorder: InputBorder.none,
                                  focusedErrorBorder: InputBorder.none,
                                  isCollapsed: true,
                                  contentPadding: EdgeInsets.zero,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 2),
              AnimatedBuilder(
                animation: _revealController,
                builder: (context, _) {
                  final value = Curves.easeOutCubic.transform(
                    _revealController.value,
                  );
                  return Container(
                    width: 72 + value * 18,
                    height: 1,
                    decoration: BoxDecoration(
                      color: theme.primary.withValues(
                        alpha: 0.12 + value * 0.12,
                      ),
                      borderRadius: BorderRadius.circular(AppRadii.pill),
                    ),
                  );
                },
              ),
              if (widget.showScanAction)
                TextButton.icon(
                  onPressed: widget.onScanReceipt,
                  onLongPress: widget.onScanReceiptLongPress,
                  icon: widget.isScanningReceipt
                      ? const SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : Icon(widget.hasScanResult
                          ? Icons.check_rounded
                          : Icons.document_scanner_outlined),
                  label:
                      Text(AppLocalizations.of(context).expensesFormScanTicket),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class ExpenseScanButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool isLoading;
  final VoidCallback? onTap;

  const ExpenseScanButton({
    super.key,
    required this.icon,
    required this.label,
    required this.isLoading,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 14),
        decoration: BoxDecoration(
          color: AppColors.accentBlue.withValues(alpha: 0.07),
          border: Border.all(
            color: AppColors.accentBlue.withValues(alpha: 0.25),
          ),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (isLoading)
              const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            else
              Icon(icon, size: 18, color: AppColors.accentBlue),
            const SizedBox(width: 8),
            Text(
              label,
              style: AppTypography.caption.copyWith(
                fontSize: 13,
                color: AppColors.accentBlue,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class ExpenseTitleField extends StatelessWidget {
  final bool isIncome;
  final TextEditingController controller;

  const ExpenseTitleField({
    super.key,
    required this.isIncome,
    required this.controller,
  });

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 16),
      decoration: BoxDecoration(
        color: theme.surface,
        borderRadius: BorderRadius.circular(AppRadii.lg),
        border: Border.all(color: theme.border.withValues(alpha: 0.82)),
        boxShadow: theme.cardShadow,
      ),
      child: Row(
        children: [
          Icon(
            isIncome
                ? Icons.account_balance_wallet_outlined
                : Icons.shopping_bag_outlined,
            color: theme.textSecondary,
            size: 24,
          ),
          const SizedBox(width: 14),
          Expanded(
            child: TextField(
              controller: controller,
              style: AppTypography.body.copyWith(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: theme.textPrimary,
              ),
              decoration: InputDecoration(
                hintText: isIncome
                    ? AppLocalizations.of(context).expensesFormTitleHintIncome
                    : AppLocalizations.of(context).expensesFormTitleHintExpense,
                hintStyle: AppTypography.body.copyWith(
                  fontSize: 16,
                  color: theme.textMuted,
                ),
                filled: false,
                fillColor: Colors.transparent,
                hoverColor: Colors.transparent,
                focusColor: Colors.transparent,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                disabledBorder: InputBorder.none,
                errorBorder: InputBorder.none,
                focusedErrorBorder: InputBorder.none,
                isDense: true,
                contentPadding:
                    const EdgeInsets.symmetric(vertical: AppSpacing.xxs),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
