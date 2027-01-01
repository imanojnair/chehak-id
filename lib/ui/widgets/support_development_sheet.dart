import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import '../../services/tip_billing_service.dart';
import 'chehak_bottom_sheet_frame.dart';

/// Opens the optional Google Play Billing tip jar sheet.
Future<void> showSupportDevelopmentSheet(
  BuildContext context, {
  required ChehakTokens tokens,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => SupportDevelopmentSheet(tokens: tokens),
  );
}

class SupportDevelopmentSheet extends StatefulWidget {
  final ChehakTokens tokens;

  const SupportDevelopmentSheet({super.key, required this.tokens});

  @override
  State<SupportDevelopmentSheet> createState() =>
      _SupportDevelopmentSheetState();
}

class _SupportDevelopmentSheetState extends State<SupportDevelopmentSheet> {
  final TipBillingService _billing = TipBillingService();

  @override
  void initState() {
    super.initState();
    _billing.addListener(_onBillingChanged);
    _billing.loadProducts();
  }

  @override
  void dispose() {
    _billing.removeListener(_onBillingChanged);
    _billing.dispose();
    super.dispose();
  }

  void _onBillingChanged() {
    if (mounted) setState(() {});
  }

  IconData _iconForProduct(String productId) {
    return switch (productId) {
      TipBillingService.tipSmallId => Icons.local_cafe_outlined,
      TipBillingService.tipMediumId => Icons.eco_outlined,
      TipBillingService.tipLargeId => Icons.volunteer_activism_outlined,
      _ => Icons.favorite_outline_rounded,
    };
  }

  @override
  Widget build(BuildContext context) {
    final tokens = widget.tokens;
    final status = _billing.status;
    final products = _billing.products;
    final thankYouTitle = _billing.thankYouProductTitle;
    final onPrimary = Theme.of(context).colorScheme.onPrimary;

    return ChehakBottomSheetFrame(
      title: 'Buy me a Coffee',
      tokens: tokens,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Chehak ID is a free app with every feature included. If you enjoy using this app, you can buy me a coffee as a thank you.',
            style: TextStyle(fontSize: 13, height: 1.4, color: tokens.muted),
          ),
          const SizedBox(height: 14),

          if (thankYouTitle != null) ...[
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: tokens.accentSoft,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: tokens.accent.withValues(alpha: 0.35)),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.favorite_rounded,
                    color: Color(0xFFB3261E),
                    size: 22,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Thank you for the coffee!',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: tokens.accentText,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Your $thankYouTitle was received via Google Play. Happy birding!',
                          style: TextStyle(
                            fontSize: 12,
                            color: tokens.accentText.withValues(alpha: 0.85),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
          ],

          if (status == TipBillingStatus.loading)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 26),
              child: Column(
                children: [
                  SizedBox(
                    width: 24,
                    height: 24,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.4,
                      color: tokens.accent,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'Loading coffee options from Google Play…',
                    style: TextStyle(fontSize: 12.5, color: tokens.muted),
                  ),
                ],
              ),
            )
          else if (products.isEmpty)
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: tokens.surfaceTint,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: tokens.border),
              ),
              child: Column(
                children: [
                  Icon(
                    Icons.storefront_outlined,
                    size: 26,
                    color: tokens.mutedSoft,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    _billing.errorMessage ??
                        'Coffee options are unavailable right now.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.35,
                      color: tokens.muted,
                    ),
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: _billing.loadProducts,
                    icon: const Icon(Icons.refresh_rounded, size: 17),
                    label: const Text('Try Again'),
                  ),
                ],
              ),
            )
          else ...[
            if (_billing.errorMessage != null) ...[
              Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 9,
                ),
                decoration: BoxDecoration(
                  color: tokens.dangerBg,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: tokens.dangerFg.withValues(alpha: 0.35),
                  ),
                ),
                child: Text(
                  _billing.errorMessage!,
                  style: TextStyle(fontSize: 12, color: tokens.dangerFg),
                ),
              ),
            ],
            for (var i = 0; i < products.length; i++) ...[
              if (i > 0) const SizedBox(height: 8),
              _TipTierCard(
                product: products[i],
                icon: _iconForProduct(products[i].id),
                tokens: tokens,
                onPrimary: onPrimary,
                isPurchasing:
                    status == TipBillingStatus.purchasing &&
                    _billing.activeProductId == products[i].id,
                disabled: status == TipBillingStatus.purchasing,
                onTap: () => _billing.buyTip(products[i]),
              ),
            ],
          ],

          const SizedBox(height: 14),
          Text(
            'Note: This does not unlock anything',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 11.5,
              height: 1.35,
              color: tokens.mutedSoft,
            ),
          ),
        ],
      ),
    );
  }
}

class _TipTierCard extends StatelessWidget {
  final ProductDetails product;
  final IconData icon;
  final ChehakTokens tokens;
  final Color onPrimary;
  final bool isPurchasing;
  final bool disabled;
  final VoidCallback onTap;

  const _TipTierCard({
    required this.product,
    required this.icon,
    required this.tokens,
    required this.onPrimary,
    required this.isPurchasing,
    required this.disabled,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final title = TipBillingService.cleanProductTitle(product.title);
    return Container(
      decoration: BoxDecoration(
        color: tokens.surfaceTint,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: tokens.border),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: disabled ? null : onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
          child: Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: tokens.accentSoft,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, size: 19, color: tokens.accentText),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: tokens.text,
                      ),
                    ),
                    if (product.description.trim().isNotEmpty) ...[
                      const SizedBox(height: 1),
                      Text(
                        product.description.trim(),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, color: tokens.muted),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Container(
                constraints: const BoxConstraints(minWidth: 72),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 7,
                ),
                decoration: BoxDecoration(
                  color: disabled
                      ? tokens.accent.withValues(alpha: 0.45)
                      : tokens.accent,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: isPurchasing
                    ? Center(
                        child: SizedBox(
                          width: 15,
                          height: 15,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: onPrimary,
                          ),
                        ),
                      )
                    : Text(
                        product.price,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: onPrimary,
                          fontFeatures: const [FontFeature.tabularFigures()],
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
