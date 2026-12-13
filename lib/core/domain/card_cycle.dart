import 'package:rivero/core/currency/currency.dart';
import 'package:rivero/core/database/database.dart';
import 'package:rivero/core/domain/custom_account_types.dart';
import 'package:rivero/core/domain/transaction_enums.dart';
import 'package:rivero/core/ledger/ledger_service.dart';

/// A credit card's billing cycle: the statement is generated on
/// `statementDay` each month and the bill is due on `paymentDueDay`.
/// Every card can have its own.
///
/// The statement day closes one bill and starts the next cycle that same
/// day. With a statement on the 21st and payment due on the 5th: the bill
/// generated on 21 Nov is due on 5 Dec, while what is spent from 21 Nov
/// goes on the bill of 21 Dec (due 5 Jan).
class CardCycle {
  const CardCycle._({
    required this.cycleStart,
    required this.nextStatement,
    required this.lastStatement,
    required this.lastDue,
    required this.dueDate,
    required this.daysToStatement,
    required this.daysToDue,
    required this.cycleDays,
  });

  /// First day of the current cycle: the day of the last statement.
  final DateTime cycleStart;

  /// The day the current cycle closes and its statement is generated.
  final DateTime nextStatement;
  final DateTime lastStatement;

  /// When the last statement's bill is due (may be behind us).
  final DateTime lastDue;

  /// The next payment due date: of the last statement while that is still
  /// ahead, otherwise of the next one.
  final DateTime dueDate;

  /// Days left in the billing cycle (0 = the statement is generated today).
  final int daysToStatement;

  /// Days left to pay (0 = due today).
  final int daysToDue;

  /// Length of the current cycle in days.
  final int cycleDays;

  /// How far through the cycle today is, 0..1.
  double get progress =>
      cycleDays <= 0 ? 0 : 1 - (daysToStatement / cycleDays).clamp(0.0, 1.0);

  static int _clampDay(int year, int month, int day) {
    final last = DateTime(year, month + 1, 0).day;
    return day > last ? last : day;
  }

  /// [day] of the month of [anchor] plus [monthOffset] (clamped to its length).
  static DateTime _inMonth(DateTime anchor, int monthOffset, int day) {
    final m = DateTime(anchor.year, anchor.month + monthOffset);
    return DateTime(m.year, m.month, _clampDay(m.year, m.month, day));
  }

  /// The first date strictly after [after] that falls on [day].
  static DateTime _firstOnDayAfter(DateTime after, int day) {
    for (var k = 0; k < 3; k++) {
      final d = _inMonth(after, k, day);
      if (d.isAfter(after)) return d;
    }
    return _inMonth(after, 3, day);
  }

  /// Null when either day is missing or invalid.
  static CardCycle? of({
    required int? statementDay,
    required int? paymentDueDay,
    required DateTime now,
  }) {
    if (statementDay == null ||
        paymentDueDay == null ||
        statementDay < 1 ||
        statementDay > 31 ||
        paymentDueDay < 1 ||
        paymentDueDay > 31) {
      return null;
    }
    final today = DateTime(now.year, now.month, now.day);
    // Statement dates: the latest on or before today, and the next one.
    var last = _inMonth(today, 0, statementDay);
    if (last.isAfter(today)) last = _inMonth(today, -1, statementDay);
    final next = _inMonth(last, 1, statementDay);
    // Due date of the last statement; if that has passed (the bill was due
    // and is behind us), the one that follows the next statement.
    final lastDue = _firstOnDayAfter(last, paymentDueDay);
    var due = lastDue;
    if (due.isBefore(today)) due = _firstOnDayAfter(next, paymentDueDay);
    return CardCycle._(
      cycleStart: last,
      nextStatement: next,
      lastStatement: last,
      lastDue: lastDue,
      dueDate: due,
      daysToStatement: next.difference(today).inDays,
      daysToDue: due.difference(today).inDays,
      cycleDays: next.difference(last).inDays,
    );
  }
}

/// A card's money, the same way everywhere. With a statement on the 21st
/// and payment due on the 5th: what is spent from 21 Nov to 20 Dec is billed
/// on 21 Dec and due on 5 Jan.
/// * [outstanding]: everything the card owes now (the balance, the truth).
/// * [spent]: spends in the current cycle, before any payment.
/// * [due]: the generated bill still to pay: what is owed beyond this
///   cycle's spends. Payments and refunds lower it first, as banks apply
///   them. A bill left unpaid when the next statement comes is part of that
///   statement, as on the bank's own.
/// * [unbilled]: what the coming statement will ask (the rest). A payment
///   while nothing is due settles it early.
class CardBill {
  const CardBill({
    required this.due,
    required this.unbilled,
    required this.spent,
    this.overdueSince,
  });

  final int due;
  final int unbilled;
  final int spent;

  /// The due date that passed with [due] unpaid; null when not overdue.
  final DateTime? overdueSince;

  int get outstanding => due + unbilled;

  /// Paid towards this cycle's spends before they were billed.
  int get settledEarly => spent > unbilled ? spent - unbilled : 0;

  /// Every card's bill, by card id, in the home currency. A card without
  /// statement and due days: everything it owes is due.
  static Map<String, CardBill> of({
    required List<PhysicalAccount> accounts,
    required List<LedgerTransaction> transactions,
    required DateTime now,
    ExchangeRates rates = const ExchangeRates({}),
  }) {
    final out = <String, CardBill>{};
    for (final c in accounts.where((a) => a.isLiability && a.isActive)) {
      final owed = c.balanceMinorUnits < 0
          ? rates.toHome(-c.balanceMinorUnits, c.currencyCode)
          : 0;
      final cycle = CardCycle.of(
        statementDay: c.statementDay,
        paymentDueDay: c.paymentDueDay,
        now: now,
      );
      final spent = cycle == null
          ? 0
          : rates.toHome(
              spentThisCycle(c, transactions, cycle),
              c.currencyCode,
            );
      final due = owed > spent ? owed - spent : 0;
      final today = DateTime(now.year, now.month, now.day);
      out[c.id] = CardBill(
        due: due,
        unbilled: owed - due,
        spent: spent,
        overdueSince: cycle != null && due > 0 && today.isAfter(cycle.lastDue)
            ? cycle.lastDue
            : null,
      );
    }
    return out;
  }
}

/// Whether [t] is a spend that counts on a card's bill: accepted, not a
/// history import, not a balance update.
bool _countsAsSpend(LedgerTransaction t) =>
    t.amountMinorUnits < 0 &&
    t.transactionType != TransactionType.balanceAdjustment &&
    !LedgerService.historyOnly(t) &&
    (t.transactionState == TransactionState.confirmed ||
        t.transactionState == TransactionState.reconciled);

/// Spent on [card] in its current cycle (from [cycle]'s statement on), in
/// the card's currency. When the user said, during this cycle, how much of
/// what the card owed was spent in it: that, plus spends recorded after;
/// otherwise every spend since the statement.
int spentThisCycle(
  PhysicalAccount card,
  Iterable<LedgerTransaction> transactions,
  CardCycle cycle,
) {
  final asOf = card.unbilledAsOf;
  final told = asOf != null && !asOf.isBefore(cycle.lastStatement);
  var spent = told ? (card.unbilledMinorUnits ?? 0) : 0;
  for (final t in transactions) {
    if (t.physicalAccountId != card.id ||
        !_countsAsSpend(t) ||
        // Spends up to the moment the user said are inside what they said.
        (told
            ? !t.transactionTimestamp.isAfter(asOf)
            : t.transactionTimestamp.isBefore(cycle.lastStatement))) {
      continue;
    }
    spent -= t.amountMinorUnits;
  }
  return spent;
}

/// One billing cycle: spends from `start` up to (not including) `end` are
/// billed on `end`.
typedef CycleWindow = ({DateTime start, DateTime end});

/// The current cycle and the [count] − 1 before it, newest first.
List<CycleWindow> cycleWindows(CardCycle cycle, int count) {
  final out = <CycleWindow>[];
  var end = cycle.nextStatement;
  var start = cycle.lastStatement;
  final day = cycle.lastStatement.day > cycle.nextStatement.day
      ? cycle.lastStatement.day
      : cycle.nextStatement.day;
  for (var i = 0; i < count; i++) {
    out.add((start: start, end: end));
    end = start;
    start = CardCycle._inMonth(start, -1, day);
  }
  return out;
}

/// The window [when] falls in, from [windows]; null when older.
CycleWindow? windowOf(List<CycleWindow> windows, DateTime when) {
  for (final w in windows) {
    if (!when.isBefore(w.start) && when.isBefore(w.end)) return w;
  }
  return null;
}

/// What was spent on [card] in each window (gross, before payments).
Map<CycleWindow, int> spendsByCycle(
  PhysicalAccount card,
  Iterable<LedgerTransaction> transactions,
  List<CycleWindow> windows,
) {
  final out = {for (final w in windows) w: 0};
  for (final t in transactions) {
    if (t.physicalAccountId != card.id || !_countsAsSpend(t)) continue;
    final w = windowOf(windows, t.transactionTimestamp);
    if (w != null) out[w] = out[w]! - t.amountMinorUnits;
  }
  return out;
}

/// Whether the money you hold covers what cards need next.
class CardAffordability {
  const CardAffordability({required this.owed, required this.available});

  /// What the card(s) owe (paise, >= 0).
  final int owed;

  /// Bank and cash balances you can pay from (paise, >= 0).
  final int available;

  bool get canPay => available >= owed;

  /// How much is missing (0 when you can pay).
  int get shortBy => canPay ? 0 : owed - available;

  /// What is left after paying.
  int get leftAfter => canPay ? available - owed : 0;

  /// Held minus owed: + spare, − short.
  int get margin => available - owed;
}

/// Whether each card's bill can be paid, the same way everywhere (Accounts,
/// the card's own page, Bills, reminders) and the same way Safe to spend
/// sets money aside:
/// * a card with a "bills paid from" account is paid from that account
///   alone; cards sharing one share its balance;
/// * other cards are paid from the bank and cash accounts that are not
///   holding money for a card;
/// * an account the user marked "cannot pay card bills" (a fixed deposit,
///   say) is never counted, even if a card names it;
/// * loans and overdrafts are long-term debt, not a bill: left out.
/// `accounts` are in the home currency (`ExchangeRates.inHome`).
class CardBills {
  CardBills._(this.byCard, this.payerOf, this.all, this.sharing);

  /// [due]: what each card has to pay now (see [CardBill]); without it,
  /// everything the card owes. [next]: a card with nothing due is judged
  /// on its coming bill (this cycle's spends) instead of 0.
  factory CardBills.of(
    List<PhysicalAccount> accounts, {
    Map<String, CardBill>? due,
    bool next = false,
  }) {
    int owedOn(PhysicalAccount a) {
      final b = due?[a.id];
      if (b == null) return a.balanceMinorUnits < 0 ? -a.balanceMinorUnits : 0;
      return next && b.due == 0 ? b.outstanding : b.due;
    }

    final banks = {
      for (final a in accounts)
        if (!a.isLiability && a.isActive && a.canPayCardBills) a.id: a,
    };
    final cards = [
      for (final a in accounts)
        if (a.isLiability &&
            a.isActive &&
            !StandardAccountTypes.isLongTermDebt(a.accountType))
          a,
    ];
    // Cards grouped by the account that pays them; '' = no account set
    // (paid from the money not set aside for any card).
    final payerOf = <String, PhysicalAccount>{};
    final groups = <String, List<PhysicalAccount>>{};
    for (final c in cards) {
      final p = banks[c.billsPaidFromAccountId];
      if (p != null) payerOf[c.id] = p;
      (groups[p?.id ?? ''] ??= []).add(c);
    }
    int held(PhysicalAccount a) =>
        a.balanceMinorUnits < 0 ? 0 : a.balanceMinorUnits;
    final pool = banks.values
        .where((b) => !groups.containsKey(b.id))
        .fold<int>(0, (s, b) => s + held(b));

    // Each group is judged as a whole: everything its cards owe against
    // what its account (or the pool) holds, so two cards never both count
    // the same money.
    final byCard = <String, CardAffordability>{};
    final sharing = <String, List<PhysicalAccount>>{};
    // Every card is judged against the account that pays it (or, without
    // one, the money not held for any card): the total is the sum of those
    // same answers, so it never says "you can pay" while a card is short.
    var covered = 0;
    var owedTotal = 0;
    for (final MapEntry(key: payer, value: group) in groups.entries) {
      final owed = group.fold<int>(0, (s, c) => s + owedOn(c));
      final available = payer.isEmpty ? pool : held(banks[payer]!);
      owedTotal += owed;
      final a = CardAffordability(owed: owed, available: available);
      for (final c in group) {
        byCard[c.id] = a;
        sharing[c.id] = group;
      }
      covered += owed < available ? owed : available;
    }
    return CardBills._(
      byCard,
      payerOf,
      CardAffordability(owed: owedTotal, available: covered),
      sharing,
    );
  }

  /// Per card id (cards only; loans and overdrafts have none).
  /// [CardAffordability.owed] is everything owed by the cards paid from the
  /// same place (see [sharing]), against what that place holds.
  final Map<String, CardAffordability> byCard;

  /// The account a card's bills are paid from, if one is set.
  final Map<String, PhysicalAccount> payerOf;

  /// Every card together: what they owe, and what their paying accounts
  /// cover (each group only from its own account, as [byCard]).
  final CardAffordability all;

  /// Per card id: all cards paid from the same account (itself included).
  final Map<String, List<PhysicalAccount>> sharing;
}
