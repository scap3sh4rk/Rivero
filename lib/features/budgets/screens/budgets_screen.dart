import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rivero/core/database/daos/settings_dao.dart';
import 'package:rivero/core/database/database.dart';
import 'package:rivero/core/domain/account_role.dart';
import 'package:rivero/core/domain/transaction_enums.dart';
import 'package:rivero/core/plan/plan_transfer_service.dart';
import 'package:rivero/core/providers/app_providers.dart';
import 'package:rivero/core/utils/amount_parser.dart';
import 'package:rivero/core/utils/currency_formatter.dart';
import 'package:rivero/design_system/rivero_tokens.dart';
import 'package:rivero/design_system/widgets/rivero_app_bar.dart';
import 'package:rivero/design_system/widgets/rivero_card.dart';
import 'package:rivero/features/goals/goals_screen.dart';
import 'package:rivero/features/plan/salary_plan_screen.dart';

/// Plan: where this month's salary goes. One card for the salary, one short
/// row per category. Editing happens on the Salary plan page.
class BudgetsScreen extends ConsumerWidget {
  const BudgetsScreen({super.key});

  /// A plan-only category (rent, family...): record a payment toward it, out
  /// of the salary account, all of what is left or a part (money sent to
  /// several people). Can be used again until the category is fully paid.
  Future<void> _markPaid(
    BuildContext context,
    WidgetRef ref,
    AllocationBucket b,
  ) async {
    final left = b.allocatedMinorUnits - b.spentMinorUnits;
    if (b.role == AccountRole.expense || left <= 0) return;
    // Read from the database, not a provider that may still be loading.
    final db = ref.read(databaseProvider);
    final accounts = (await db.accountsDao.getAllActivePhysicalAccounts())
        .where((a) => !a.isLiability)
        .toList();
    final salary = PlanTransferService.salaryAccountOf(
      accounts,
      await db.settingsDao.get(SettingKeys.salaryAccount),
    );
    if (salary == null || !context.mounted) return;
    // A category that pays into a tracked account is moved by the plan.
    if (b.linkedPhysicalAccountId != null &&
        b.linkedPhysicalAccountId != salary.id) {
      return;
    }
    final r = await showDialog<({_Paid when, int amount})>(
      context: context,
      builder: (_) => _MarkPaidDialog(bucket: b, salary: salary, left: left),
    );
    if (r == null) return;
    switch (r.when) {
      case _Paid.before:
        // When was it paid? That day's entry appears in Activity.
        if (!context.mounted) return;
        final now = DateTime.now();
        final on = await showDatePicker(
          context: context,
          helpText: 'When did you pay ${b.name}?',
          initialDate: now,
          firstDate: DateTime(now.year - 1),
          lastDate: now,
        );
        if (on == null) return;
        await ref
            .read(salaryPlanServiceProvider)
            .recordPaidOn(
              bucketId: b.id,
              accountId: salary.id,
              on: DateTime(on.year, on.month, on.day, 12),
              amountMinorUnits: r.amount,
            );
      case _Paid.now:
        await ref
            .read(ledgerServiceProvider)
            .recordManual(
              accountId: salary.id,
              amountMinorUnits: -r.amount,
              type: TransactionType.planTransfer,
              merchant: 'Plan: ${b.name}',
              category: b.name,
              bucketId: b.id,
            );
    }
  }

  static Future<void> open(BuildContext context) =>
      Navigator.of(context)
          .push(MaterialPageRoute<void>(builder: (_) => const BudgetsScreen()));

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final buckets = ref.watch(allAllocationBucketsProvider).value ?? const [];
    // The account plan categories are paid out of (as "Tap when paid").
    final salaryId = PlanTransferService.salaryAccountOf([
      for (final a
          in ref.watch(activePhysicalAccountsProvider).value ??
              const <PhysicalAccount>[])
        if (!a.isLiability) a,
    ], ref.watch(salaryAccountIdProvider))?.id;
    final salary = ref.watch(monthlySalaryProvider);
    final privacy = ref.watch(privacyModeProvider);
    // Spending "left" is the same number Home uses (the account's real
    // balance when one is linked), never a separate budget sum.
    final sts = ref.watch(stsBreakdownProvider).value;

    String money(int v) => privacy ? '••••' : CurrencyFormatter.format(v);

    final ordered = [...buckets]
      ..sort((a, b) {
        // Spending first, then the set-aside categories in plan order.
        int rank(AllocationBucket x) => x.role == AccountRole.expense ? 0 : 1;
        final r = rank(a).compareTo(rank(b));
        return r != 0 ? r : a.priorityOrder.compareTo(b.priorityOrder);
      });
    final setAside = buckets
        .where((b) => b.role != AccountRole.expense)
        .fold<int>(0, (s, b) => s + b.allocatedMinorUnits);

    return Scaffold(
      backgroundColor: RiveroColors.background,
      appBar: RiveroAppBar(
        title: 'Plan',
        showProfile: false,
        leading: BackButton(onPressed: () => Navigator.of(context).pop()),
      ),
      body: ListView(
        physics: const BouncingScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(
          RiveroSpacing.xl,
          0,
          RiveroSpacing.xl,
          RiveroSpacing.huge,
        ),
        children: [
          RiveroCard(
            isElevated: true,
            onTap: () => SalaryPlanScreen.open(context),
            padding: const EdgeInsets.all(RiveroSpacing.xl),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'MONTHLY SALARY',
                        style: RiveroTypography.labelSmall.copyWith(
                          letterSpacing: 1.5,
                        ),
                      ),
                    ),
                    Text(
                      salary == 0 ? 'Set up' : 'Edit plan',
                      style: RiveroTypography.labelLarge,
                    ),
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 18,
                      color: RiveroColors.textSecondary,
                    ),
                  ],
                ),
                const SizedBox(height: RiveroSpacing.sm),
                Text(
                  salary == 0 ? 'Not set' : money(salary),
                  style: RiveroTypography.financialLarge,
                ),
                if (salary > 0) ...[
                  const SizedBox(height: RiveroSpacing.xs),
                  Text(
                    '${money(setAside)} set aside · '
                    '${money((salary - setAside).clamp(0, salary))} for spending',
                    style: RiveroTypography.bodySmall,
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: RiveroSpacing.xl),
          Text('Categories', style: RiveroTypography.titleMedium),
          const SizedBox(height: RiveroSpacing.sm),
          if (ordered.isEmpty)
            Text(
              'Set up your salary plan to create categories.',
              style: RiveroTypography.bodySmall,
            ),
          for (final b in ordered)
            _CategoryTile(
                  b,
                  money: money,
                  spendingLeft: sts?.usable,
                  spendingTotal: sts?.planTotal,
                  fromAccount: sts?.fromAccount ?? false,
                  salaryAccountId: salaryId,
                  onTap: () => _markPaid(context, ref, b),
                )
                .animate()
                .fadeIn(duration: 260.ms)
                .slideY(begin: 0.05, curve: Curves.easeOutCubic),
          const SizedBox(height: RiveroSpacing.xl),
          RiveroCard(
            key: const ValueKey('open-goals'),
            onTap: () => GoalsScreen.open(context),
            child: Row(
              children: [
                const Icon(Icons.flag_outlined),
                const SizedBox(width: RiveroSpacing.md),
                Expanded(
                  child: Text('Goals', style: RiveroTypography.titleMedium),
                ),
                Text(
                  'Save towards something',
                  style: RiveroTypography.bodySmall,
                ),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 18,
                  color: RiveroColors.textSecondary,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

enum _Paid { before, now }

/// How much of a plan category was paid, and whether it already left the
/// account (only recorded) or is being paid now (taken out of it).
class _MarkPaidDialog extends StatefulWidget {
  const _MarkPaidDialog({
    required this.bucket,
    required this.salary,
    required this.left,
  });

  final AllocationBucket bucket;
  final PhysicalAccount salary;

  /// What is still unpaid (paise).
  final int left;

  @override
  State<_MarkPaidDialog> createState() => _MarkPaidDialogState();
}

class _MarkPaidDialogState extends State<_MarkPaidDialog> {
  late final _amount = TextEditingController(text: _plain(widget.left));

  static String _plain(int paise) => paise % 100 == 0
      ? '${paise ~/ 100}'
      : '${paise ~/ 100}.${(paise % 100).toString().padLeft(2, '0')}';

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final b = widget.bucket;
    final value = parseAmountMinorUnits(_amount.text);
    final ok = value > 0 && value <= widget.left;
    // A bank account never goes below zero because of a plan: if the salary
    // account cannot cover it, the money must have left before Rivero knew.
    final canPayNow = ok && widget.salary.balanceMinorUnits >= value;
    final paidSoFar = b.spentMinorUnits;
    return AlertDialog(
      title: Text('Paid toward ${b.name}'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${paidSoFar > 0 ? '${CurrencyFormatter.format(paidSoFar)} paid so far; ' : ''}'
            '${CurrencyFormatter.format(widget.left)} left. Sent it in parts '
            '(to several people)? Enter one part at a time.',
            style: RiveroTypography.bodySmall,
          ),
          const SizedBox(height: RiveroSpacing.field),
          TextField(
            key: const ValueKey('paid-amount'),
            controller: _amount,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              labelText: 'Amount',
              prefixText: '₹ ',
              errorText: value > widget.left
                  ? 'More than the ${CurrencyFormatter.format(widget.left)} left'
                  : null,
            ),
          ),
          const SizedBox(height: RiveroSpacing.sm),
          Text(
            canPayNow
                ? 'Already paid: pick the day; your balance is not changed. '
                      'Paying now: it is taken out of ${widget.salary.name}.'
                : 'Pick the day you paid; your balance is not changed '
                      '(${widget.salary.name} holds '
                      '${CurrencyFormatter.format(widget.salary.balanceMinorUnits)}).',
            style: RiveroTypography.bodySmall,
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Not yet'),
        ),
        if (canPayNow)
          TextButton(
            key: const ValueKey('pay-now'),
            onPressed: () =>
                Navigator.pop(context, (when: _Paid.now, amount: value)),
            child: const Text('Paying now'),
          ),
        FilledButton(
          key: const ValueKey('already-paid'),
          onPressed: ok
              ? () =>
                    Navigator.pop(context, (when: _Paid.before, amount: value))
              : null,
          child: const Text('Already paid'),
        ),
      ],
    );
  }
}

class _CategoryTile extends StatelessWidget {
  const _CategoryTile(
    this.b, {
    required this.money,
    this.salaryAccountId,
    this.onTap,
    this.spendingLeft,
    this.spendingTotal,
    this.fromAccount = false,
  });

  final int? spendingLeft;
  final int? spendingTotal;
  final bool fromAccount;

  /// The salary account: categories paid out of it can be marked paid.
  final String? salaryAccountId;

  final VoidCallback? onTap;

  final AllocationBucket b;
  final String Function(int) money;

  @override
  Widget build(BuildContext context) {
    final spending = b.role == AccountRole.expense;
    final total = spending
        ? (spendingTotal ?? b.allocatedMinorUnits + b.carryOverMinorUnits)
        : b.allocatedMinorUnits + b.carryOverMinorUnits;
    final left =
        spendingLeft ??
        b.allocatedMinorUnits + b.carryOverMinorUnits - b.spentMinorUnits;
    // Spending shows what is left; set-aside categories show what is reserved
    // (and how much of it has been paid, for things like rent).
    final detail = spending
        ? (left > total
                  ? '${money(left)} left · ${money(total)} planned'
                  : '${money(left)} left of ${money(total)}') +
              (fromAccount ? ' · from your account balance' : '')
        : b.spentMinorUnits > 0
        ? '${money(b.spentMinorUnits)} paid of ${money(total)}'
        : '${money(total)} set aside';
    final used = total <= 0
        ? 0.0
        : spending
        ? (1 - left / total).clamp(0.0, 1.0)
        : (b.spentMinorUnits / total).clamp(0.0, 1.0);

    return Padding(
      padding: const EdgeInsets.only(bottom: RiveroSpacing.sm),
      child: RiveroCard(
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(b.name, style: RiveroTypography.bodyLarge),
            const SizedBox(height: RiveroSpacing.xs),
            Text(
              detail,
              style: RiveroTypography.bodySmall.copyWith(
                color: spending && left < 0 ? RiveroColors.danger : null,
              ),
            ),
            // The same categories "Tap when paid" takes: paid out of the
            // salary account (not moved by the plan into another account).
            if (!spending &&
                b.spentMinorUnits < b.allocatedMinorUnits &&
                (b.linkedPhysicalAccountId == null ||
                    b.linkedPhysicalAccountId == salaryAccountId)) ...[
              const SizedBox(height: RiveroSpacing.xs),
              Text(
                b.spentMinorUnits == 0
                    ? 'Tap when paid'
                    : 'Tap when you pay more',
                style: RiveroTypography.bodySmall,
              ),
            ],
            if (spending || b.spentMinorUnits > 0) ...[
              const SizedBox(height: RiveroSpacing.sm),
              ClipRRect(
                borderRadius: RiveroRadii.borderFull,
                child: LinearProgressIndicator(
                  value: used,
                  minHeight: 4,
                  backgroundColor: RiveroColors.surfaceInteractive,
                  valueColor: AlwaysStoppedAnimation<Color>(
                    RiveroColors.textSecondary,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
