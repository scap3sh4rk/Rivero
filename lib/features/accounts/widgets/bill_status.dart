import 'package:flutter/material.dart';
import 'package:rivero/core/database/database.dart';
import 'package:rivero/core/domain/card_cycle.dart';
import 'package:rivero/design_system/rivero_tokens.dart';

/// One card's bill in words: which account pays it and whether that account
/// holds enough. Cards paid from the same account are judged together, so
/// the line names the others and the total ("with HDFC, ₹12,000 in all").
/// Null when nothing is owed.
({String text, bool ok})? billStatus(
  CardBills bills,
  PhysicalAccount card,
  String Function(int) money,
) {
  final a = bills.byCard[card.id];
  if (a == null || card.balanceMinorUnits >= 0) return null;
  final payer = bills.payerOf[card.id];
  final from = payer == null ? 'your other accounts' : payer.name;
  final others = [
    for (final c in bills.sharing[card.id] ?? const <PhysicalAccount>[])
      if (c.id != card.id && c.balanceMinorUnits < 0) c.name,
  ];
  final group = others.isEmpty
      ? ''
      : ', with ${others.join(', ')} (${money(a.owed)} in all)';
  return (
    text: a.canPay
        ? 'From $from$group: enough'
        : 'From $from$group: short by ${money(a.shortBy)}',
    ok: a.canPay,
  );
}

/// A small box on a card: the account that pays it, ticked when it holds
/// enough, and how much it holds over (+) or under (−) the bill.
class PayerBox extends StatelessWidget {
  const PayerBox({
    required this.afford,
    required this.payer,
    required this.money,
    super.key,
  });

  final CardAffordability afford;
  final PhysicalAccount? payer;
  final String Function(int) money;

  @override
  Widget build(BuildContext context) {
    final ok = afford.canPay;
    final color = ok ? RiveroColors.success : RiveroColors.danger;
    final from = payer?.name ?? 'Your accounts';
    final diff = ok
        ? '+${money(afford.margin)}'
        : '\u2212${money(-afford.margin)}';
    return Semantics(
      label: ok
          ? '$from holds enough, ${money(afford.margin)} spare'
          : '$from is short by ${money(-afford.margin)}',
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: RiveroSpacing.sm,
          vertical: RiveroSpacing.xs,
        ),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          borderRadius: RiveroRadii.borderSm,
          border: Border.all(color: color.withValues(alpha: 0.4)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              ok ? Icons.check_circle_rounded : Icons.error_rounded,
              size: 14,
              color: color,
            ),
            const SizedBox(width: RiveroSpacing.xs),
            Flexible(
              child: Text(
                from,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: RiveroTypography.bodySmall,
              ),
            ),
            const SizedBox(width: RiveroSpacing.sm),
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  diff,
                  style: RiveroTypography.labelLarge.copyWith(color: color),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
