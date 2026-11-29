import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:rivero/core/currency/currency.dart';
import 'package:rivero/core/database/database.dart';
import 'package:rivero/core/domain/card_cycle.dart';
import 'package:rivero/core/domain/custom_account_types.dart';
import 'package:rivero/core/domain/transaction_enums.dart';
import 'package:rivero/core/ledger/ledger_service.dart';
import 'package:rivero/core/providers/app_providers.dart';
import 'package:rivero/core/utils/amount_parser.dart';
import 'package:rivero/core/utils/currency_formatter.dart';
import 'package:rivero/design_system/rivero_tokens.dart';
import 'package:rivero/design_system/widgets/account_color.dart';
import 'package:rivero/design_system/widgets/balance_mask.dart';
import 'package:rivero/design_system/widgets/bank_badge.dart';
import 'package:rivero/design_system/widgets/rivero_app_bar.dart';
import 'package:rivero/design_system/widgets/rivero_card.dart';
import 'package:rivero/features/accounts/widgets/create_account_sheet.dart';
import 'package:rivero/features/settings/screens/categories_screen.dart';
import 'package:rivero/features/transactions/widgets/activity_row.dart';

/// One account or card: its balance, the autopays charged to it, and every
/// transaction made with it.
class AccountDetailScreen extends ConsumerWidget {
  const AccountDetailScreen({required this.accountId, super.key});

  final String accountId;

  static Future<void> open(BuildContext context, String accountId) =>
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => AccountDetailScreen(accountId: accountId),
        ),
      );

  Future<void> _updateBalance(
    BuildContext context,
    WidgetRef ref,
    PhysicalAccount a,
  ) async {
    final current = a.isLiability ? -a.balanceMinorUnits : a.balanceMinorUnits;
    String shown(int v) => v % 100 == 0
        ? '${v ~/ 100}'
        : '${v ~/ 100}.${(v % 100).toString().padLeft(2, '0')}';
    final controller = TextEditingController(
      text: current > 0 ? shown(current) : '',
    );
    final value = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(a.isLiability ? 'Amount outstanding' : 'Current balance'),
        content: TextField(
          key: const ValueKey('balance-field'),
          controller: controller,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(
            prefixText: '₹',
            helperText: a.isLiability
                ? 'What you owe on this card right now'
                : 'What the account shows right now',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.pop(ctx, parseAmountMinorUnits(controller.text)),
            child: const Text('Update'),
          ),
        ],
      ),
    );
    // Not disposed here: the dialog is still animating out and uses it.
    if (value == null) return;
    await ref
        .read(ledgerServiceProvider)
        .setBalance(a.id, a.isLiability ? -value : value);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final all = ref.watch(activePhysicalAccountsProvider).value ?? const [];
    final account = all.where((a) => a.id == accountId).firstOrNull;
    // A card's bills-paid-from account (see CreateAccountSheet).
    final payer = account?.isLiability ?? false
        ? all.where((a) => a.id == account!.billsPaidFromAccountId).firstOrNull
        : null;
    // Same rule as the Accounts page (cards sharing an account share it).
    final afford = account == null
        ? null
        : CardBills.of(
            ref.watch(exchangeRatesProvider).inHome(all),
            due: ref.watch(cardBillsProvider),
          ).byCard[account.id];
    if (account == null) {
      // Removed (or still loading): nothing to show.
      return Scaffold(
        backgroundColor: RiveroColors.background,
        appBar: RiveroAppBar(
          title: '',
          showProfile: false,
          leading: BackButton(onPressed: () => Navigator.of(context).pop()),
        ),
      );
    }
    // Privacy mode, or this account's own balance hidden on Accounts.
    final privacy = accountMasked(ref, accountId);
    String money(int v) => privacy ? '••••' : CurrencyFormatter.format(v);
    final txns = (ref.watch(allTransactionsStreamProvider).value ?? const [])
        .where(
          (t) =>
              t.physicalAccountId == accountId &&
              t.transactionState != TransactionState.ignored,
        )
        .toList();
    final mandates = (ref.watch(allMandatesProvider).value ?? const [])
        .where(
          (m) =>
              m.physicalAccountId == accountId &&
              m.status == MandateStatus.active,
        )
        .toList();
    final categories = ref.watch(logCategoriesProvider);
    final tint = accountColor(account);

    return Scaffold(
      backgroundColor: RiveroColors.background,
      appBar: RiveroAppBar(
        title: account.name,
        showProfile: false,
        leading: BackButton(onPressed: () => Navigator.of(context).pop()),
        actions: [
          IconButton(
            key: const ValueKey('detail-hide'),
            tooltip: privacy ? 'Show balance' : 'Hide balance',
            onPressed: () => toggleAccountMask(ref, accountId),
            icon: Icon(
              privacy
                  ? Icons.visibility_off_outlined
                  : Icons.visibility_outlined,
            ),
          ),
          IconButton(
            key: const ValueKey('update-balance'),
            tooltip: 'Update balance',
            onPressed: () => _updateBalance(context, ref, account),
            icon: const Icon(Icons.edit_note_rounded),
          ),
          IconButton(
            tooltip: 'Edit account',
            onPressed: () =>
                CreateAccountSheet.show(context, existing: account),
            icon: const Icon(Icons.edit_outlined),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          RiveroSpacing.xl,
          0,
          RiveroSpacing.xl,
          RiveroSpacing.huge,
        ),
        children: [
          RiveroCard(
            isElevated: true,
            borderColor: tint.withValues(alpha: 0.5),
            padding: const EdgeInsets.all(RiveroSpacing.xl),
            child: Row(
              children: [
                BankBadge(
                  name: account.institution,
                  color: tint,
                  imagePath: account.imagePath,
                  size: 52,
                ),
                const SizedBox(width: RiveroSpacing.lg),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        account.isLiability ? 'Outstanding' : 'Balance',
                        style: RiveroTypography.bodySmall,
                      ),
                      Text(
                        accountMoney(
                          account,
                          account.isLiability
                              ? account.balanceMinorUnits.abs()
                              : account.balanceMinorUnits,
                          money,
                        ),
                        style: RiveroTypography.financialLarge,
                      ),
                      Text(
                        '${account.institution} ••${account.accountMask}'
                        ' · ${account.accountType}',
                        style: RiveroTypography.bodySmall,
                      ),
                      if (account.isLiability &&
                          account.creditLimitMinorUnits > 0)
                        Text(
                          '${money(account.creditLimitMinorUnits)} limit',
                          style: RiveroTypography.bodySmall,
                        ),
                      if (payer != null) ...[
                        const SizedBox(height: RiveroSpacing.xs),
                        Text(
                          // Is the money kept for this card's bill enough?
                          'Paid from ${payer.name}, which holds '
                          '${money(payer.balanceMinorUnits)}'
                          '${afford == null
                              ? ''
                              : afford.owed == 0
                              ? ' · no bill due now'
                              : afford.canPay
                              ? ' · enough for the ${money(afford.owed)} bill'
                              : ' · ${money(afford.shortBy)} short for the '
                                    '${money(afford.owed)} bill'}',
                          key: const ValueKey('card-payer'),
                          style: RiveroTypography.bodySmall.copyWith(
                            color: afford?.canPay ?? true
                                ? RiveroColors.success
                                : RiveroColors.warning,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
          // A card's bill: mark it paid (it then stops asking).
          if (account.isLiability &&
              (ref.watch(cardBillsProvider)[account.id]?.due ?? 0) > 0) ...[
            const SizedBox(height: RiveroSpacing.md),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: FilledButton.icon(
                key: const ValueKey('mark-bill-paid'),
                onPressed: () => _markBillPaid(
                  context,
                  ref,
                  account,
                  ref.watch(cardBillsProvider)[account.id]!.due,
                  all,
                ),
                style: FilledButton.styleFrom(shape: const StadiumBorder()),
                icon: const Icon(Icons.check_circle_outline_rounded),
                label: Text(
                  'Mark the ${money(ref.watch(cardBillsProvider)[account.id]!.due)} bill paid',
                ),
              ),
            ),
          ],
          // The bank's statement differs (a fee, interest, a payment Rivero
          // missed): use the statement's amount for the bill.
          if (account.isLiability &&
              !StandardAccountTypes.isLongTermDebt(account.accountType))
            Center(
              child: TextButton(
                key: const ValueKey('statement-amount'),
                onPressed: () => _useStatementAmount(
                  context,
                  ref,
                  account,
                  ref.read(cardBillsProvider)[account.id]?.due ?? 0,
                ),
                child: const Text('My statement says a different amount'),
              ),
            ),
          if (mandates.isNotEmpty) ...[
            const SizedBox(height: RiveroSpacing.xl),
            Text(
              'Autopay on this account',
              style: RiveroTypography.titleMedium,
            ),
            const SizedBox(height: RiveroSpacing.sm),
            for (final m in mandates)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: BankBadge(name: m.payee, size: 36, circle: true),
                title: Text(m.payee),
                subtitle: m.nextExecutionDate == null
                    ? null
                    : Text(
                        'Next ${DateFormat('d MMM').format(m.nextExecutionDate!)}',
                      ),
                trailing: Text(
                  money(
                    m.isVariableAmount
                        ? (m.maxCapMinorUnits ?? m.amountMinorUnits)
                        : m.amountMinorUnits,
                  ),
                ),
              ),
          ],
          const SizedBox(height: RiveroSpacing.xl),
          Text(
            txns.isEmpty ? 'No transactions yet' : 'Transactions',
            style: RiveroTypography.titleMedium,
          ),
          for (final t in txns)
            ActivityRow(
              t,
              privacy: privacy,
              showAccount: false,
              tint: t.amountMinorUnits > 0
                  ? RiveroColors.success
                  : categoryColor(t.category, categories),
            ),
        ],
      ),
    );
  }
}

/// What the card's statement says is due; the bill and what the card owes
/// follow it (see LedgerService.setStatementAmount).
Future<void> _useStatementAmount(
  BuildContext context,
  WidgetRef ref,
  PhysicalAccount card,
  int due,
) async {
  final amount = await showDialog<int>(
    context: context,
    builder: (_) => _StatementDialog(card: card, due: due),
  );
  if (amount == null) return;
  await ref.read(ledgerServiceProvider).setStatementAmount(card.id, amount);
  if (context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('${card.name}: the bill now follows your statement'),
      ),
    );
  }
}

class _StatementDialog extends StatefulWidget {
  const _StatementDialog({required this.card, required this.due});

  final PhysicalAccount card;
  final int due;

  @override
  State<_StatementDialog> createState() => _StatementDialogState();
}

class _StatementDialogState extends State<_StatementDialog> {
  late final _amount = TextEditingController(
    text: widget.due % 100 == 0
        ? '${widget.due ~/ 100}'
        : '${widget.due ~/ 100}.${(widget.due % 100).toString().padLeft(2, '0')}',
  );

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final text = _amount.text.trim();
    final value = parseAmountMinorUnits(text);
    final ok = value > 0 || text == '0';
    return AlertDialog(
      title: const Text('Amount on your statement'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            "The total due on ${widget.card.name}'s latest statement. Fees, "
            'interest or a payment Rivero did not see can make it differ; '
            'the bill and what the card owes then follow it. Payments made '
            'since the statement are taken off.',
            style: RiveroTypography.bodySmall,
          ),
          const SizedBox(height: RiveroSpacing.field),
          TextField(
            key: const ValueKey('statement-amount-field'),
            controller: _amount,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              labelText: 'Total due',
              prefixText: '₹ ',
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('statement-amount-save'),
          onPressed: ok ? () => Navigator.pop(context, value) : null,
          child: const Text('Use it'),
        ),
      ],
    );
  }
}

/// The bill was paid: how, then record it (see LedgerService.payCardBill).
Future<void> _markBillPaid(
  BuildContext context,
  WidgetRef ref,
  PhysicalAccount card,
  int due,
  List<PhysicalAccount> accounts,
) async {
  final since = DateTime.now().subtract(const Duration(days: 21));
  final banks = [
    for (final a in accounts)
      if (!a.isLiability && a.isActive) a,
  ];
  final bankIds = {for (final a in banks) a.id};
  // Payments already recorded that could be this bill (captured or typed).
  final recent = [
    for (final t
        in ref.read(allTransactionsStreamProvider).value ??
            const <LedgerTransaction>[])
      if (bankIds.contains(t.physicalAccountId) &&
          t.amountMinorUnits < 0 &&
          !t.isInternalTransfer &&
          t.linkedTransactionId == null &&
          !LedgerService.historyOnly(t) &&
          (t.transactionState == TransactionState.confirmed ||
              t.transactionState == TransactionState.reconciled) &&
          !t.transactionTimestamp.isBefore(since))
        t,
  ];
  final r = await showDialog<({int amount, String choice})>(
    context: context,
    builder: (_) =>
        _PayBillDialog(card: card, due: due, banks: banks, recent: recent),
  );
  if (r == null) return;
  final (kind, id) = switch (r.choice.split(':')) {
    [final k, final v] => (k, v),
    _ => ('none', ''),
  };
  await ref
      .read(ledgerServiceProvider)
      .payCardBill(
        cardId: card.id,
        amountMinorUnits: r.amount,
        existingPaymentId: kind == 'tx' ? id : null,
        fromAccountId: kind == 'from' ? id : null,
      );
  if (context.mounted) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text('${card.name} bill marked paid')));
  }
}

class _PayBillDialog extends StatefulWidget {
  const _PayBillDialog({
    required this.card,
    required this.due,
    required this.banks,
    required this.recent,
  });

  final PhysicalAccount card;
  final int due;
  final List<PhysicalAccount> banks;
  final List<LedgerTransaction> recent;

  @override
  State<_PayBillDialog> createState() => _PayBillDialogState();
}

class _PayBillDialogState extends State<_PayBillDialog> {
  late final _amount = TextEditingController(
    text: widget.due % 100 == 0
        ? '${widget.due ~/ 100}'
        : '${widget.due ~/ 100}.${(widget.due % 100).toString().padLeft(2, '0')}',
  );

  /// `tx:ID` (a payment already recorded), `from:ID` (taken
  /// out now) or 'none' (it already left; only the card drops).
  String? _choice;

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final value = parseAmountMinorUnits(_amount.text);
    final matches = [
      for (final t in widget.recent)
        if (-t.amountMinorUnits == value) t,
    ];
    final payer = widget.banks
        .where((b) => b.id == widget.card.billsPaidFromAccountId)
        .firstOrNull;
    final choices = <(String, String)>[
      for (final t in matches)
        (
          'tx:${t.id}',
          'Already recorded: ${t.merchant}, '
              '${DateFormat('d MMM').format(t.transactionTimestamp)}, from '
              '${widget.banks.firstWhere((b) => b.id == t.physicalAccountId).name}',
        ),
      for (final b in [?payer, ...widget.banks.where((b) => b != payer)])
        ('from:${b.id}', 'Paid from ${b.name} now'),
      ('none', 'It already left my account (only lower what the card owes)'),
    ];
    final selected = choices.any((c) => c.$1 == _choice)
        ? _choice!
        : choices.first.$1;
    return AlertDialog(
      title: Text('${widget.card.name} bill paid'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              key: const ValueKey('bill-paid-amount'),
              controller: _amount,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                labelText: 'Amount paid',
                prefixText: '₹ ',
              ),
            ),
            const SizedBox(height: RiveroSpacing.md),
            RadioGroup<String>(
              groupValue: selected,
              onChanged: (v) => setState(() => _choice = v),
              child: Column(
                children: [
                  for (final (id, label) in choices)
                    RadioListTile<String>(
                      key: ValueKey('bill-paid-$id'),
                      value: id,
                      contentPadding: EdgeInsets.zero,
                      title: Text(label, style: RiveroTypography.bodyMedium),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('bill-paid-save'),
          onPressed: value > 0
              ? () => Navigator.pop(context, (amount: value, choice: selected))
              : null,
          child: const Text('Mark paid'),
        ),
      ],
    );
  }
}

/// Where the net worth figure comes from.
class NetWorthSheet extends ConsumerWidget {
  const NetWorthSheet({super.key});

  static Future<void> show(BuildContext context) => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: RiveroColors.surface,
    builder: (_) => const NetWorthSheet(),
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final accounts =
        ref.watch(activePhysicalAccountsProvider).value ?? const [];
    final privacy = ref.watch(privacyModeProvider);
    String money(int v) => privacy ? '••••' : CurrencyFormatter.format(v);
    // Only accounts kept in net worth (switch on the account).
    final assets = accounts
        .where((a) => !a.isLiability && a.includeInNetWorth)
        .toList();
    final cards = accounts
        .where((a) => a.isLiability && a.includeInNetWorth)
        .toList();
    final left = accounts.where((a) => !a.includeInNetWorth).toList();
    // Totals in rupees (other currencies at the user's rate).
    final rates = ref.watch(exchangeRatesProvider);
    final assetTotal = rates
        .inHome(assets)
        .fold<int>(0, (s, a) => s + a.balanceMinorUnits);
    final debt = rates
        .inHome(cards)
        .fold<int>(
          0,
          (s, a) => s + (a.balanceMinorUnits < 0 ? -a.balanceMinorUnits : 0),
        );
    final owed = (ref.watch(duesProvider).value ?? const [])
        .where((d) => d.status == DueStatus.open)
        .fold<int>(0, (s, d) => s + d.amountMinorUnits - d.receivedMinorUnits);

    Widget line(PhysicalAccount a, {bool negative = false}) => ListTile(
      contentPadding: EdgeInsets.zero,
      dense: true,
      leading: ColorDot(accountColor(a)),
      title: Text(a.name),
      trailing: Text(
        '${negative ? '− ' : ''}${accountMoney(a, a.balanceMinorUnits.abs(), ref.watch(accountMoneyMaskProvider)(a.id))}',
      ),
      onTap: () {
        Navigator.pop(context);
        AccountDetailScreen.open(context, a.id);
      },
    );

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(RiveroSpacing.xl),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Net worth', style: RiveroTypography.bodyMedium),
              Text(
                money(assetTotal - debt),
                key: const ValueKey('networth-total'),
                style: RiveroTypography.financialLarge,
              ),
              const SizedBox(height: RiveroSpacing.lg),
              Text(
                'Assets · ${money(assetTotal)}',
                style: RiveroTypography.titleMedium,
              ),
              for (final a in assets) line(a),
              if (cards.isNotEmpty) ...[
                const SizedBox(height: RiveroSpacing.md),
                Text(
                  'Cards & loans · − ${money(debt)}',
                  style: RiveroTypography.titleMedium,
                ),
                for (final a in cards) line(a, negative: true),
              ],
              if (left.isNotEmpty) ...[
                const SizedBox(height: RiveroSpacing.md),
                Text(
                  'Left out (switched off on the account): '
                  '${left.map((a) => a.name).join(', ')}',
                  key: const ValueKey('networth-left-out'),
                  style: RiveroTypography.bodySmall,
                ),
              ],
              if (owed > 0) ...[
                const SizedBox(height: RiveroSpacing.md),
                Text(
                  'Not included: ${money(owed)} owed to you',
                  style: RiveroTypography.bodySmall,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
