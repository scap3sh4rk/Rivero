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
    if (_isCard(a)) {
      final bill = ref.read(cardBillsProvider)[a.id];
      final r = await showDialog<({int outstanding, int due})>(
        context: context,
        builder: (_) => _UpdateCardDialog(
          card: a,
          outstanding: -a.balanceMinorUnits < 0 ? 0 : -a.balanceMinorUnits,
          due: bill?.due ?? 0,
        ),
      );
      if (r == null) return;
      await ref
          .read(ledgerServiceProvider)
          .updateCard(
            a.id,
            outstandingMinorUnits: r.outstanding,
            dueNowMinorUnits: r.due,
          );
      return;
    }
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
                          'Limit ${money(account.creditLimitMinorUnits)} · '
                          'Available ${money(account.creditLimitMinorUnits + account.balanceMinorUnits < 0 ? 0 : account.creditLimitMinorUnits + account.balanceMinorUnits)}',
                          key: const ValueKey('card-limit'),
                          style: RiveroTypography.bodySmall,
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          if (_isCard(account)) ...[
            const SizedBox(height: RiveroSpacing.md),
            _CardTiles(
              card: account,
              bill: ref.watch(cardBillsProvider)[account.id],
              afford: afford,
              payer: payer,
              money: money,
            ),
            if (account.balanceMinorUnits < 0) ...[
              const SizedBox(height: RiveroSpacing.md),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: FilledButton.icon(
                  key: const ValueKey('record-payment'),
                  onPressed: () => _recordPayment(
                    context,
                    ref,
                    account,
                    ref.read(cardBillsProvider)[account.id]?.due ?? 0,
                    all,
                  ),
                  style: FilledButton.styleFrom(shape: const StadiumBorder()),
                  icon: const Icon(Icons.payments_outlined),
                  label: const Text('Record payment'),
                ),
              ),
            ],
          ],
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
          ...() {
            final cycle = _isCard(account)
                ? CardCycle.of(
                    statementDay: account.statementDay,
                    paymentDueDay: account.paymentDueDay,
                    now: DateTime.now(),
                  )
                : null;
            final windows = cycle == null
                ? const <CycleWindow>[]
                : cycleWindows(cycle, 24);
            final spent = spendsByCycle(account, txns, windows);
            final f = DateFormat('d MMM');
            CycleWindow? shown;
            var started = false;
            return [
              for (final t in txns) ...[
                if (cycle != null &&
                    (!started ||
                        windowOf(windows, t.transactionTimestamp) != shown))
                  () {
                    started = true;
                    shown = windowOf(windows, t.transactionTimestamp);
                    final w = shown;
                    return Padding(
                      key: ValueKey(
                        'cycle-head-${w?.start.toIso8601String() ?? 'earlier'}',
                      ),
                      padding: const EdgeInsets.only(
                        top: RiveroSpacing.md,
                        bottom: RiveroSpacing.xs,
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              w == null
                                  ? 'Earlier'
                                  : '${f.format(w.start)} – '
                                        '${f.format(w.end.subtract(const Duration(days: 1)))}',
                              style: RiveroTypography.labelSmall,
                            ),
                          ),
                          if (w != null)
                            Text(
                              '${money(spent[w]!)} spent',
                              style: RiveroTypography.labelSmall,
                            ),
                        ],
                      ),
                    );
                  }(),
                ActivityRow(
                  t,
                  privacy: privacy,
                  showAccount: false,
                  tint: t.amountMinorUnits > 0
                      ? RiveroColors.success
                      : categoryColor(t.category, categories),
                ),
              ],
            ];
          }(),
        ],
      ),
    );
  }
}

/// A credit card (not a loan): it has a billing cycle and bills.
bool _isCard(PhysicalAccount a) =>
    a.isLiability && !StandardAccountTypes.isLongTermDebt(a.accountType);

String _amountText(int v) => v % 100 == 0
    ? '${v ~/ 100}'
    : '${v ~/ 100}.${(v % 100).toString().padLeft(2, '0')}';

/// Due now and this cycle, side by side. Amounts shrink to fit, never cut.
class _CardTiles extends StatelessWidget {
  const _CardTiles({
    required this.card,
    required this.bill,
    required this.afford,
    required this.payer,
    required this.money,
  });

  final PhysicalAccount card;
  final CardBill? bill;
  final CardAffordability? afford;
  final PhysicalAccount? payer;
  final String Function(int) money;

  Widget _tile(Key key, String label, int value, List<Widget> lines) =>
      Expanded(
        child: RiveroCard(
          key: key,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: RiveroTypography.labelSmall),
              const SizedBox(height: RiveroSpacing.xs),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  money(value),
                  style: RiveroTypography.financialMedium,
                ),
              ),
              const SizedBox(height: RiveroSpacing.xs),
              ...lines,
            ],
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final cycle = CardCycle.of(
      statementDay: card.statementDay,
      paymentDueDay: card.paymentDueDay,
      now: DateTime.now(),
    );
    final f = DateFormat('d MMM');
    final b = bill;
    final owes = card.balanceMinorUnits < 0 ? -card.balanceMinorUnits : 0;
    final due = b?.due ?? owes;
    Text small(String t, {Key? key, Color? color}) => Text(
      t,
      key: key,
      style: RiveroTypography.bodySmall.copyWith(color: color),
    );
    final a = afford;
    final dueLines = <Widget>[
      if (cycle == null)
        small('No billing dates set')
      else if (due == 0)
        small('Nothing due')
      else if (b?.overdueSince != null)
        small(
          'Overdue since ${f.format(b!.overdueSince!)}',
          color: RiveroColors.danger,
        )
      else
        small(
          'By ${f.format(cycle.lastDue)} · '
          '${cycle.daysToDue == 0 ? 'today' : 'in ${cycle.daysToDue} days'}',
        ),
      if (due > 0 && a != null)
        small(
          '${payer?.name ?? 'Your accounts'} · '
          '${a.canPay ? 'enough' : 'short ${money(a.shortBy)}'}',
          key: const ValueKey('card-payer'),
          color: a.canPay ? RiveroColors.success : RiveroColors.danger,
        ),
    ];
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _tile(const ValueKey('card-due'), 'Due now', due, dueLines),
          if (cycle != null) ...[
            const SizedBox(width: RiveroSpacing.md),
            _tile(const ValueKey('card-cycle'), 'This cycle', b?.spent ?? 0, [
              small(
                '${f.format(cycle.lastStatement)} – '
                '${f.format(cycle.nextStatement.subtract(const Duration(days: 1)))}',
              ),
              if ((b?.settledEarly ?? 0) > 0)
                small(
                  '${money(b!.settledEarly)} paid early',
                  color: RiveroColors.success,
                )
              else
                small(
                  cycle.daysToStatement == 0
                      ? 'Statement today'
                      : '${cycle.daysToStatement} days to statement',
                ),
            ]),
          ],
        ],
      ),
    );
  }
}

/// What the card's own app says: owed in all, and the generated bill still
/// to pay (see LedgerService.updateCard).
class _UpdateCardDialog extends StatefulWidget {
  const _UpdateCardDialog({
    required this.card,
    required this.outstanding,
    required this.due,
  });

  final PhysicalAccount card;
  final int outstanding;
  final int due;

  @override
  State<_UpdateCardDialog> createState() => _UpdateCardDialogState();
}

class _UpdateCardDialogState extends State<_UpdateCardDialog> {
  late final _owed = TextEditingController(
    text: _amountText(widget.outstanding),
  );
  late final _due = TextEditingController(text: _amountText(widget.due));

  @override
  void dispose() {
    _owed.dispose();
    _due.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final owed = parseAmountMinorUnits(_owed.text.trim());
    final due = parseAmountMinorUnits(_due.text.trim());
    final error = due > owed ? 'More than the outstanding' : null;
    return AlertDialog(
      title: Text(widget.card.name),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            key: const ValueKey('card-outstanding-field'),
            controller: _owed,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              labelText: 'Outstanding',
              prefixText: '₹ ',
            ),
          ),
          const SizedBox(height: RiveroSpacing.md),
          TextField(
            key: const ValueKey('card-due-field'),
            controller: _due,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              labelText: 'Due now',
              prefixText: '₹ ',
              errorText: error,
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
          key: const ValueKey('card-update-save'),
          onPressed: error == null
              ? () => Navigator.pop(context, (outstanding: owed, due: due))
              : null,
          child: const Text('Update'),
        ),
      ],
    );
  }
}

/// A payment to the card: the bill, part of it, or this cycle's spends
/// settled early (see LedgerService.payCardBill).
Future<void> _recordPayment(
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
  // Payments already recorded that could be this one (captured or typed).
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
    builder: (_) => _PaymentDialog(
      card: card,
      due: due,
      outstanding: -card.balanceMinorUnits,
      banks: banks,
      recent: recent,
    ),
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
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text('${card.name}: payment recorded')));
  }
}

class _PaymentDialog extends StatefulWidget {
  const _PaymentDialog({
    required this.card,
    required this.due,
    required this.outstanding,
    required this.banks,
    required this.recent,
  });

  final PhysicalAccount card;
  final int due;
  final int outstanding;
  final List<PhysicalAccount> banks;
  final List<LedgerTransaction> recent;

  @override
  State<_PaymentDialog> createState() => _PaymentDialogState();
}

class _PaymentDialogState extends State<_PaymentDialog> {
  late final _amount = TextEditingController(
    text: _amountText(widget.due > 0 ? widget.due : widget.outstanding),
  );

  /// `tx:ID` (a payment already recorded), `from:ID` (taken out now) or
  /// 'none' (it already left; only the card drops).
  String? _choice;

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final value = parseAmountMinorUnits(_amount.text);
    const money = CurrencyFormatter.format;
    final tooMuch = value > widget.outstanding;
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
              '${DateFormat('d MMM').format(t.transactionTimestamp)}, '
              '${widget.banks.firstWhere((b) => b.id == t.physicalAccountId).name}',
        ),
      for (final b in [?payer, ...widget.banks.where((b) => b != payer)])
        ('from:${b.id}', 'From ${b.name} now'),
      ('none', 'Already left my account'),
    ];
    final selected = choices.any((c) => c.$1 == _choice)
        ? _choice!
        : choices.first.$1;
    void set(int v) => setState(() => _amount.text = _amountText(v));
    return AlertDialog(
      title: const Text('Record payment'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: RiveroSpacing.sm,
              children: [
                if (widget.due > 0)
                  ChoiceChip(
                    key: const ValueKey('pay-due'),
                    label: Text('Due now ${money(widget.due)}'),
                    selected: value == widget.due,
                    onSelected: (_) => set(widget.due),
                  ),
                if (widget.outstanding > widget.due)
                  ChoiceChip(
                    key: const ValueKey('pay-all'),
                    label: Text('All ${money(widget.outstanding)}'),
                    selected: value == widget.outstanding,
                    onSelected: (_) => set(widget.outstanding),
                  ),
              ],
            ),
            const SizedBox(height: RiveroSpacing.sm),
            TextField(
              key: const ValueKey('bill-paid-amount'),
              controller: _amount,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: 'Amount',
                prefixText: '₹ ',
                errorText: tooMuch
                    ? 'More than the card owes (${money(widget.outstanding)})'
                    : null,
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
          onPressed: value > 0 && !tooMuch
              ? () => Navigator.pop(context, (amount: value, choice: selected))
              : null,
          child: const Text('Record'),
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
