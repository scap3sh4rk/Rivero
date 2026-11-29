import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:rivero/core/currency/currency.dart';
import 'package:rivero/core/database/database.dart';
import 'package:rivero/core/domain/account_role.dart';
import 'package:rivero/core/domain/card_cycle.dart';
import 'package:rivero/core/domain/custom_account_types.dart';
import 'package:rivero/core/domain/transaction_enums.dart';
import 'package:rivero/core/providers/app_providers.dart';
import 'package:rivero/core/utils/amount_parser.dart';
import 'package:rivero/core/utils/calc.dart';
import 'package:rivero/core/utils/currency_formatter.dart';
import 'package:rivero/design_system/rivero_tokens.dart';
import 'package:rivero/design_system/widgets/account_color.dart';
import 'package:rivero/design_system/widgets/picker.dart';
import 'package:rivero/design_system/widgets/rivero_app_bar.dart';
import 'package:rivero/features/log/scan_bill.dart';
import 'package:rivero/features/settings/screens/categories_screen.dart';

/// Quick log: what it was for (optional), an amount, Save. Category and
/// account are one tap each; nothing is pre-selected that you did not pick.
class QuickLogScreen extends ConsumerStatefulWidget {
  const QuickLogScreen({super.key});

  @override
  ConsumerState<QuickLogScreen> createState() => _QuickLogScreenState();
}

class _QuickLogScreenState extends ConsumerState<QuickLogScreen>
    with WidgetsBindingObserver {
  static const _ops = '+-×÷';
  static const _maxExpression = 24;

  String _text = '';
  bool _income = false;
  bool _calcOpen = false;
  String? _category; // none until the user (or a remembered note) picks one

  /// The day it was spent (null = now). Logging a day late matters on a
  /// card's statement day: the spend belongs on the bill that just closed.
  DateTime? _day;

  /// A plan category (rent, family...) this payment is for, if picked: it
  /// then counts toward that category, not everyday spending.
  String? _planBucketId;
  late String? _accountId = ref.read(lastLogAccountProvider);
  String? _savedLabel;
  Timer? _savedTimer;
  final _note = TextEditingController();
  final _noteFocus = FocusNode();

  /// The note is being typed: the on-screen keypad folds away so the two
  /// keyboards never stack, and comes back when typing ends.
  bool _typingNote = false;
  bool _keyboardWasUp = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // "Scan a bill" from the launcher shortcut: start it once Log is up.
    ref.listenManual<bool>(pendingScanProvider, (_, scan) {
      if (!scan) return;
      ref.read(pendingScanProvider.notifier).state = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) scanBill(context, ref);
      });
    }, fireImmediately: true);
    // A message sent here from Home ("Add it") arrives pre-filled.
    ref.listenManual<LogPrefill?>(logPrefillProvider, (_, p) {
      if (p == null) return;
      setState(() {
        _text = p.amountText;
        _income = p.income;
        _note.text = p.note;
        if (p.category != null) _category = p.category;
        if (p.accountId != null) _accountId = p.accountId;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) ref.read(logPrefillProvider.notifier).state = null;
      });
    }, fireImmediately: true);
    _noteFocus.addListener(() {
      if (mounted && _typingNote != _noteFocus.hasFocus) {
        setState(() => _typingNote = _noteFocus.hasFocus);
      }
    });
  }

  // The system keyboard closed (its down arrow or the back gesture) while
  // the note still had focus: end typing so the keypad returns.
  @override
  void didChangeMetrics() {
    if (!mounted) return;
    final views = WidgetsBinding.instance.platformDispatcher.views;
    final up = views.isNotEmpty && views.first.viewInsets.bottom > 0;
    if (_keyboardWasUp && !up && _noteFocus.hasFocus) _noteFocus.unfocus();
    _keyboardWasUp = up;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _savedTimer?.cancel();
    _note.dispose();
    _noteFocus.dispose();
    super.dispose();
  }

  // ---- amount / calculator -------------------------------------------------

  /// Amount to save: the evaluated expression (a trailing operator ignored).
  int get _amount {
    var e = _text;
    while (e.isNotEmpty && _ops.contains(e[e.length - 1])) {
      e = e.substring(0, e.length - 1);
    }
    return e.isEmpty ? 0 : (evaluateExpression(e) ?? 0);
  }

  void _key(String k) {
    HapticFeedback.selectionClick();
    _noteFocus.unfocus(); // amounts come from the keypad, not the keyboard
    final lastOp = _text.lastIndexOf(RegExp('[+×÷-]'));
    final current = _text.substring(lastOp + 1);
    final endsWithOp =
        _text.isNotEmpty && _ops.contains(_text[_text.length - 1]);
    setState(() {
      if (k == 'calc') {
        _calcOpen = !_calcOpen;
      } else if (k == 'clear') {
        _text = '';
      } else if (k == '<') {
        if (_text.isNotEmpty) _text = _text.substring(0, _text.length - 1);
      } else if (k == '=') {
        final v = _amount;
        _text = v <= 0 ? '' : _formatPaise(v);
      } else if (_ops.contains(k)) {
        if (_text.isEmpty) return;
        _text = endsWithOp
            ? '${_text.substring(0, _text.length - 1)}$k'
            : '$_text$k';
      } else if (k == '%') {
        if (current.isNotEmpty && !current.contains('%') && !endsWithOp) {
          _text = '$_text%';
        }
      } else if (_text.length >= _maxExpression || current.contains('%')) {
        return;
      } else if (k == '.') {
        if (!current.contains('.')) {
          _text = current.isEmpty ? '${_text}0.' : '$_text.';
        }
      } else {
        final dot = current.indexOf('.');
        if (dot != -1 && current.length - dot > 2) return; // 2 decimals
        _text = _text == '0' ? k : '$_text$k';
      }
    });
  }

  // ---- categories ------------------------------------------------------------

  /// Typing a note you have used before brings back its category.
  void _learnCategory(String note, List<LedgerTransaction> txns) {
    final key = note.trim().toLowerCase();
    if (key.length < 2) return;
    final match = txns
        .where((t) => t.amountMinorUnits < 0 && t.merchant.toLowerCase() == key)
        .firstOrNull;
    if (match != null && match.category != _category) {
      setState(() => _category = match.category);
    }
  }

  /// Most-used categories first (last 90 days), then the user's order.
  static List<String> _orderedCategories(
    List<LedgerTransaction> txns,
    List<String> known,
  ) {
    final since = DateTime.now().subtract(const Duration(days: 90));
    final counts = <String, int>{};
    for (final t in txns) {
      if (t.amountMinorUnits < 0 &&
          !t.isInternalTransfer &&
          t.transactionTimestamp.isAfter(since)) {
        counts[t.category] = (counts[t.category] ?? 0) + 1;
      }
    }
    final base = {for (var i = 0; i < known.length; i++) known[i]: i};
    return known.toList()..sort((a, b) {
      final c = (counts[b] ?? 0).compareTo(counts[a] ?? 0);
      return c != 0 ? c : (base[a] ?? 99).compareTo(base[b] ?? 99);
    });
  }

  // ---- accounts --------------------------------------------------------------

  static const _newCash = '__new_cash__';

  /// A Cash account with nothing in it: spends in cash are logged against it
  /// (its balance stays at zero; the budget still counts them).
  Future<String> _createCash() async {
    final now = DateTime.now();
    final id = 'acc-cash-${now.microsecondsSinceEpoch}';
    await ref
        .read(databaseProvider)
        .accountsDao
        .upsertPhysicalAccount(
          PhysicalAccountsCompanion(
            id: Value(id),
            name: const Value('Cash'),
            institution: const Value('CASH'),
            accountMask: const Value('••••'),
            accountType: const Value(StandardAccountTypes.cash),
            createdAt: Value(now),
            updatedAt: Value(now),
          ),
        );
    return id;
  }

  /// Chosen account, else the one spending draws from, else the first bank.
  PhysicalAccount? _account(
    List<PhysicalAccount> accounts,
    List<AllocationBucket> buckets,
  ) {
    PhysicalAccount? byId(String? id) =>
        accounts.where((a) => a.id == id).firstOrNull;
    final spendingAccount = buckets
        .where((b) => b.role == AccountRole.expense)
        .firstOrNull
        ?.linkedPhysicalAccountId;
    final expenseNamed = accounts
        .where(
          (a) =>
              !a.isLiability &&
              (a.accountType == 'Daily Expense' ||
                  a.name.toLowerCase().contains('expen') ||
                  a.name.toLowerCase().contains('spend')),
        )
        .firstOrNull;
    return byId(_accountId) ??
        expenseNamed ??
        byId(spendingAccount) ??
        accounts.where((a) => !a.isLiability).firstOrNull ??
        accounts.firstOrNull;
  }

  /// Asks before logging a spend bigger than the account holds or than the
  /// spending budget left. Returns true to go ahead.
  Future<bool> _confirmLargeSpend(PhysicalAccount account, int minor) async {
    if (_income) return true;
    final b = ref.read(stsBreakdownProvider).value;
    final reasons = <String>[];
    if (!account.isLiability &&
        account.balanceMinorUnits > 0 &&
        minor > account.balanceMinorUnits) {
      final held = formatIn(account.balanceMinorUnits, account.currencyCode);
      reasons.add('more than the $held in ${account.name}');
    }
    // The budget is in rupees: compare a foreign spend at the user's rate.
    final inHome = ref.read(toHomeProvider)(account.id, minor);
    if (b != null && (b.fromAccount || b.planTotal > 0) && inHome > b.usable) {
      if (b.usable > 0) {
        final left = CurrencyFormatter.format(b.usable);
        reasons.add('more than the $left you have left to spend');
      } else {
        reasons.add('on top of a spending budget that is already used up');
      }
    }
    if (reasons.isEmpty) return true;
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Log this anyway?'),
        content: Text(
          '${CurrencyFormatter.format(minor)} is ${reasons.join(' and ')}.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const ValueKey('log-anyway'),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Log anyway'),
          ),
        ],
      ),
    );
    return go ?? false;
  }

  /// When it was spent: now, or the picked day at this time of day.
  DateTime? _whenSpent() {
    final d = _day;
    if (d == null) return null;
    final now = DateTime.now();
    return DateTime(d.year, d.month, d.day, now.hour, now.minute);
  }

  String get _dayLabel {
    final d = _day;
    if (d == null) return 'Today';
    final today = DateUtils.dateOnly(DateTime.now());
    if (DateUtils.isSameDay(d, today.subtract(const Duration(days: 1)))) {
      return 'Yesterday';
    }
    return DateFormat('d MMM').format(d);
  }

  Future<void> _pickDay() async {
    final today = DateUtils.dateOnly(DateTime.now());
    final picked = await showPicker<String>(
      context,
      title: 'When was it?',
      selected: _day == null ? 'today' : null,
      options: const [
        PickerOption('today', 'Today'),
        PickerOption('yesterday', 'Yesterday'),
        PickerOption('pick', 'Pick a date…'),
      ],
    );
    if (picked == null || !mounted) return;
    switch (picked.value) {
      case 'today':
        setState(() => _day = null);
      case 'yesterday':
        setState(() => _day = today.subtract(const Duration(days: 1)));
      default:
        final d = await showDatePicker(
          context: context,
          initialDate: _day ?? today,
          firstDate: DateTime(today.year - 1),
          lastDate: today,
        );
        if (d != null && mounted) {
          setState(() => _day = DateUtils.isSameDay(d, today) ? null : d);
        }
    }
  }

  Future<void> _save(PhysicalAccount account) async {
    final minor = _amount;
    if (minor == 0) return;
    if (!await _confirmLargeSpend(account, minor)) return;
    final category = _income ? 'Income' : _category!;
    final plan = _income ? null : _planBucketId;
    final note = _note.text.trim();
    await ref
        .read(ledgerServiceProvider)
        .recordManual(
          accountId: account.id,
          amountMinorUnits: _income ? minor : -minor,
          type: _income
              ? TransactionType.income
              : plan != null
              ? TransactionType.planTransfer
              : account.isLiability
              ? TransactionType.creditCardPurchase
              : TransactionType.expense,
          merchant: note.isEmpty ? category : note,
          category: category,
          bucketId: plan,
          at: _whenSpent(),
        );
    if (!mounted) return;
    ref.read(lastLogAccountProvider.notifier).state = account.id;
    unawaited(HapticFeedback.lightImpact());
    // Inline confirmation: a snackbar would sit on top of the Save button.
    setState(() {
      _text = '';
      _note.clear();
      _category = null;
      _planBucketId = null;
      _day = null;
      _calcOpen = false;
      _savedLabel = _income
          ? 'Income saved'
          : plan != null
          ? 'Saved to $category (plan)'
          : 'Saved to $category';
    });
    _savedTimer?.cancel();
    _savedTimer = Timer(const Duration(milliseconds: 1400), () {
      if (mounted) setState(() => _savedLabel = null);
    });
  }

  /// A small fixed-size note field under the amount. It never grows: the text
  /// scrolls inside it, since a note is typed and saved, not read.
  Widget _notePill(List<LedgerTransaction> txns) => Container(
    width: 190,
    height: 38,
    padding: const EdgeInsets.symmetric(horizontal: RiveroSpacing.md),
    decoration: BoxDecoration(
      color: RiveroColors.surfaceElevated,
      borderRadius: RiveroRadii.borderFull,
      border: Border.all(color: RiveroColors.borderSubtle),
    ),
    child: Row(
      children: [
        Icon(Icons.edit_note_rounded, size: 18, color: RiveroColors.textMuted),
        const SizedBox(width: RiveroSpacing.xs),
        Expanded(
          child: TextField(
            key: const ValueKey('log-note'),
            controller: _note,
            focusNode: _noteFocus,
            maxLength: 80,
            textCapitalization: TextCapitalization.sentences,
            textInputAction: TextInputAction.done,
            style: RiveroTypography.bodyMedium,
            onChanged: (v) => _learnCategory(v, txns),
            onTapOutside: (_) => _noteFocus.unfocus(),
            decoration: InputDecoration(
              isCollapsed: true,
              hintText: 'Description (optional)',
              hintStyle: RiveroTypography.bodyMedium.copyWith(
                color: RiveroColors.textMuted,
              ),
              counterText: '',
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
              filled: false,
            ),
          ),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    // Watched so the figures behind the large-spend warning are loaded.
    ref.watch(stsBreakdownProvider);
    final accounts = ref.watch(activePhysicalAccountsProvider).value ?? [];
    final buckets = ref.watch(allAllocationBucketsProvider).value ?? const [];
    final account = _account(accounts, buckets);
    final privacy = ref.watch(privacyModeProvider);
    final txns = ref.watch(allTransactionsStreamProvider).value ?? const [];
    final planCategories = [
      for (final b
          in ref.watch(allAllocationBucketsProvider).value ??
              const <AllocationBucket>[])
        if (b.role != AccountRole.expense && b.allocatedMinorUnits > 0) b,
    ];
    final categories = _orderedCategories(txns, [
      ...{
        ...ref.watch(logCategoriesProvider).map((c) => c.name),
        ?(_planBucketId == null ? _category : null),
      },
    ]);
    final accountTint = account == null ? null : accountColor(account);
    // On a card's statement day (and the day after) a spend logged late
    // decides the bill: say so, so it is given the day it happened.
    final cycle = account != null && account.isLiability
        ? CardCycle.of(
            statementDay: account.statementDay,
            paymentDueDay: account.paymentDueDay,
            now: DateTime.now(),
          )
        : null;
    final sinceStatement = cycle == null
        ? null
        : DateUtils.dateOnly(DateTime.now())
              .difference(cycle.lastStatement)
              .inDays;
    final dayHint =
        !_income &&
            _day == null &&
            sinceStatement != null &&
            sinceStatement <= 1
        ? 'A new bill started on '
              '${DateFormat('d MMM').format(cycle!.lastStatement)}. Spent '
              'before that? Tap Today and pick the day, so it goes on the '
              'bill due ${DateFormat('d MMM').format(cycle.lastDue)}.'
        : null;

    return Scaffold(
      backgroundColor: RiveroColors.background,
      appBar: RiveroAppBar(
        showEye: false, // the hide-amounts eye is for money pages
        title: 'Log',
        actions: [
          IconButton(
            key: const ValueKey('scan-bill'),
            tooltip: 'Scan a bill (experimental)',
            onPressed: () => scanBill(context, ref),
            icon: const Icon(Icons.document_scanner_outlined),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            if (!_income) ...[
              const SizedBox(height: RiveroSpacing.sm),
              SizedBox(
                height: 40,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(
                    horizontal: RiveroSpacing.lg,
                  ),
                  children: [
                    for (final c in categories)
                      Padding(
                        padding: const EdgeInsets.only(right: RiveroSpacing.sm),
                        child: ChoiceChip(
                          label: Text(c),
                          selected: _planBucketId == null && _category == c,
                          showCheckmark: false,
                          shape: const StadiumBorder(),
                          // Tap again to clear.
                          onSelected: (on) => setState(() {
                            _category = on ? c : null;
                            _planBucketId = null;
                          }),
                        ),
                      ),
                    ActionChip(
                      key: const ValueKey('new-category'),
                      avatar: const Icon(Icons.add_rounded, size: 16),
                      label: const Text('New'),
                      shape: const StadiumBorder(),
                      onPressed: () async {
                        final name = await promptNewCategory(context, ref);
                        if (name != null) setState(() => _category = name);
                      },
                    ),
                    // The plan's own categories (rent, family...): paying
                    // one counts toward it, never against spending.
                    for (final b in planCategories)
                      Padding(
                        padding: const EdgeInsets.only(left: RiveroSpacing.sm),
                        child: ChoiceChip(
                          key: ValueKey('plan-category-${b.id}'),
                          avatar: const Icon(
                            Icons.event_repeat_rounded,
                            size: 16,
                          ),
                          label: Text(b.name),
                          tooltip: 'Part of your plan',
                          selected: _planBucketId == b.id,
                          showCheckmark: false,
                          shape: const StadiumBorder(),
                          onSelected: (on) => setState(() {
                            _planBucketId = on ? b.id : null;
                            _category = on ? b.name : null;
                          }),
                        ),
                      ),
                  ],
                ),
              ),
            ],
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 220),
                    child: _savedLabel != null && _text.isEmpty
                        ? Row(
                            key: const ValueKey('saved'),
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.check_circle_rounded,
                                color: RiveroColors.success,
                              ),
                              const SizedBox(width: RiveroSpacing.sm),
                              Text(
                                _savedLabel!,
                                style: RiveroTypography.titleLarge,
                              ),
                            ],
                          )
                        : Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (isCalculation(_text))
                                Text(
                                  _text.replaceAll('-', '−'),
                                  key: const ValueKey('expression'),
                                  style: RiveroTypography.titleLarge.copyWith(
                                    color: RiveroColors.textSecondary,
                                  ),
                                ),
                              if (isAmountTooLarge(_text))
                                Text(
                                  'Amount too large',
                                  key: const ValueKey('too-large'),
                                  style: RiveroTypography.bodySmall.copyWith(
                                    color: RiveroColors.danger,
                                  ),
                                ),
                              FittedBox(
                                child: Text(
                                  privacy && _text.isNotEmpty
                                      ? '₹••••'
                                      : '${_income ? '+' : ''}₹'
                                            '${isCalculation(_text) ? _formatPaise(_amount) : (_text.isEmpty ? '0' : _text)}',
                                  key: const ValueKey('amount'),
                                  style: RiveroTypography.financialHero
                                      .copyWith(
                                        fontSize: 64,
                                        fontWeight: FontWeight.w800,
                                        color: _income
                                            ? RiveroColors.success
                                            : RiveroColors.textPrimary,
                                      ),
                                ),
                              ),
                            ],
                          ),
                  ),
                  // The note appears once there is an amount to note.
                  if (_text.isNotEmpty ||
                      _note.text.isNotEmpty ||
                      _typingNote) ...[
                    const SizedBox(height: RiveroSpacing.md),
                    _notePill(txns),
                  ],
                ],
              ),
            ),
            if (accounts.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  RiveroSpacing.lg,
                  0,
                  RiveroSpacing.lg,
                  RiveroSpacing.sm,
                ),
                // Equal, fixed-width pills: a long account name is cut
                // cleanly and never changes the row's layout.
                child: Row(
                  children: [
                    Expanded(
                      child: _Pill(
                        key: const ValueKey('income-pill'),
                        icon: Icons.south_west_rounded,
                        label: 'Income',
                        active: _income,
                        onTap: () => setState(() => _income = !_income),
                      ),
                    ),
                    const SizedBox(width: RiveroSpacing.sm),
                    Expanded(
                      child: _Pill(
                        key: const ValueKey('day-pill'),
                        icon: Icons.event_rounded,
                        label: _dayLabel,
                        active: _day != null,
                        onTap: _pickDay,
                      ),
                    ),
                    const SizedBox(width: RiveroSpacing.sm),
                    Expanded(
                      flex: 2,
                      child: _Pill(
                        key: const ValueKey('account-chip'),
                        dot: accountTint,
                        label: account?.name ?? 'Account',
                        active: true,
                        tint: accountTint,
                        onTap: () async {
                          final picked = await showPicker<String>(
                            context,
                            title: _income ? 'Received in' : 'Paid from',
                            selected: account?.id,
                            options: [
                              for (final a in accounts)
                                PickerOption(
                                  a.id,
                                  a.name,
                                  leading: ColorDot(accountColor(a)),
                                ),
                              // Spent in cash with no Cash account yet: one
                              // tap makes it, so cash is logged like the rest.
                              if (!accounts.any(
                                (a) =>
                                    !a.isLiability &&
                                    a.accountType == StandardAccountTypes.cash,
                              ))
                                const PickerOption(
                                  _newCash,
                                  'Cash',
                                  leading: Icon(
                                    Icons.payments_outlined,
                                    size: 18,
                                  ),
                                ),
                            ],
                          );
                          if (picked == null) return;
                          setState(
                            () => _accountId = picked.value == _newCash
                                ? null
                                : picked.value,
                          );
                          if (picked.value == _newCash) {
                            final id = await _createCash();
                            if (mounted) setState(() => _accountId = id);
                          }
                        },
                      ),
                    ),
                  ],
                ),
              ),
            if (dayHint != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  RiveroSpacing.lg,
                  0,
                  RiveroSpacing.lg,
                  RiveroSpacing.sm,
                ),
                child: Text(
                  dayHint,
                  key: const ValueKey('statement-day-hint'),
                  style: RiveroTypography.bodySmall,
                ),
              ),
            AnimatedSize(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              child: _typingNote
                  ? const SizedBox(width: double.infinity)
                  : Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: _Keypad(onKey: _key, calcOpen: _calcOpen),
                        ),
                        // Operator pane slides in from the right edge; the keypad
                        // narrows instead of being covered.
                        AnimatedContainer(
                          duration: const Duration(milliseconds: 260),
                          curve: Curves.easeOutCubic,
                          width: _calcOpen ? 72 : 0,
                          height: 256,
                          clipBehavior: Clip.hardEdge,
                          decoration: BoxDecoration(
                            color: RiveroColors.surfaceElevated,
                            borderRadius: const BorderRadius.horizontal(
                              left: Radius.circular(20),
                            ),
                          ),
                          child: OverflowBox(
                            alignment: Alignment.centerLeft,
                            minWidth: 72,
                            maxWidth: 72,
                            child: Column(
                              children: [
                                for (final op in [
                                  '÷',
                                  '×',
                                  '-',
                                  '+',
                                  '%',
                                  '.',
                                  '=',
                                ])
                                  Expanded(
                                    child: InkResponse(
                                      key: ValueKey('op-$op'),
                                      radius: 22,
                                      splashFactory: InkRipple.splashFactory,
                                      onTap: () => _key(op),
                                      child: Center(
                                        child: Text(
                                          op == '-' ? '−' : op,
                                          style: RiveroTypography.displayMedium,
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
            ),
            Padding(
              padding: const EdgeInsets.all(RiveroSpacing.lg),
              child: SizedBox(
                width: double.infinity,
                height: 56,
                child: FilledButton(
                  key: const ValueKey('log-save'),
                  style: FilledButton.styleFrom(shape: const StadiumBorder()),
                  // A spend needs its category (money in is Income); the
                  // note is only extra description.
                  onPressed:
                      account == null ||
                          _amount <= 0 ||
                          (!_income && _category == null)
                      ? null
                      : () => _save(account),
                  child: Text(
                    !_income && _amount > 0 && _category == null
                        ? 'Pick a category to save'
                        : 'Save',
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Keypad extends StatelessWidget {
  const _Keypad({required this.onKey, required this.calcOpen});

  final void Function(String) onKey;
  final bool calcOpen;

  @override
  Widget build(BuildContext context) {
    // The decimal point is rare when logging: it lives in the calculator
    // pane, or long-press 0.
    const rows = [
      ['1', '2', '3'],
      ['4', '5', '6'],
      ['7', '8', '9'],
      ['calc', '0', '<'],
    ];
    return Column(
      children: [
        for (final row in rows)
          Row(
            children: [
              for (final k in row)
                Expanded(
                  child: InkResponse(
                    key: ValueKey(k == 'calc' ? 'calc-toggle' : 'key-$k'),
                    // Soft ripple from behind the digit, sized to the digit.
                    radius: 32,
                    splashFactory: InkRipple.splashFactory,
                    onTap: () => onKey(k),
                    onLongPress: switch (k) {
                      '<' => () => onKey('clear'),
                      '0' => () => onKey('.'),
                      _ => null,
                    },
                    child: SizedBox(
                      height: 64,
                      child: Center(
                        child: switch (k) {
                          '<' => const Icon(Icons.backspace_outlined, size: 22),
                          'calc' => Icon(
                            calcOpen
                                ? Icons.calculate_rounded
                                : Icons.calculate_outlined,
                            size: 24,
                            color: calcOpen
                                ? RiveroColors.accent
                                : RiveroColors.textSecondary,
                          ),
                          _ => Text(
                            k,
                            style: RiveroTypography.displayLarge.copyWith(
                              fontSize: 26,
                            ),
                          ),
                        },
                      ),
                    ),
                  ),
                ),
            ],
          ),
      ],
    );
  }
}

String _formatPaise(int v) {
  final sign = v < 0 ? '-' : '';
  final a = v.abs();
  return a % 100 == 0
      ? '$sign${a ~/ 100}'
      : '$sign${a ~/ 100}.${(a % 100).toString().padLeft(2, '0')}';
}

/// Fixed-height pill used in the Log bottom row.
class _Pill extends StatelessWidget {
  const _Pill({
    required this.label,
    required this.active,
    required this.onTap,
    super.key,
    this.icon,
    this.dot,
    this.tint,
  });

  final String label;
  final bool active;
  final VoidCallback onTap;
  final IconData? icon;
  final Color? dot;
  final Color? tint;

  @override
  Widget build(BuildContext context) {
    final color = tint ?? RiveroColors.accent;
    return Material(
      color: active
          ? color.withValues(alpha: 0.14)
          : RiveroColors.surfaceElevated,
      shape: StadiumBorder(
        side: BorderSide(
          color: active ? color.withValues(alpha: 0.6) : Colors.transparent,
        ),
      ),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: SizedBox(
          height: 40,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: RiveroSpacing.md),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (dot != null) ColorDot(dot!),
                if (icon != null)
                  Icon(
                    icon,
                    size: 16,
                    color: active ? color : RiveroColors.textSecondary,
                  ),
                const SizedBox(width: RiveroSpacing.xs),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: RiveroTypography.labelLarge,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
