import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rivero/core/database/database.dart';
import 'package:rivero/core/database/database_seeder.dart';
import 'package:rivero/core/domain/card_cycle.dart';
import 'package:rivero/core/domain/transaction_enums.dart';
import 'package:rivero/core/providers/app_providers.dart';
import 'package:rivero/design_system/widgets/bank_badge.dart';
import 'package:rivero/features/accounts/screens/account_detail_screen.dart';
import 'package:rivero/features/accounts/screens/accounts_screen.dart';
import 'package:rivero/features/accounts/widgets/create_account_sheet.dart';

import '../../test_helper.dart';

void main() {
  setUpAll(setupTestDatabase);

  late RiveroDatabase db;

  setUp(() async {
    db = RiveroDatabase.memory();
    await DatabaseSeeder(db).seedIfEmpty();
  });

  tearDown(() async {
    await db.close();
  });

  testWidgets('one account balance can be hidden, and shown again', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [databaseProvider.overrideWithValue(db)],
        child: const MaterialApp(home: AccountsScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));

    Text balance(String id) =>
        tester.widget<Text>(find.byKey(ValueKey('balance-$id')));
    expect(balance('acc-salary').data, isNot('••••'));
    await tester.tap(find.byKey(const ValueKey('hide-acc-salary')));
    await tester.pump();
    expect(balance('acc-salary').data, '••••');
    expect(balance('acc-expense').data, isNot('••••')); // only that one
    await tester.tap(find.byKey(const ValueKey('hide-acc-salary')));
    await tester.pump();
    expect(balance('acc-salary').data, isNot('••••'));

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 50));
  });

  testWidgets("with everything hidden, one account's eye reveals only it", (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [databaseProvider.overrideWithValue(db)],
        child: const MaterialApp(home: AccountsScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    final container = ProviderScope.containerOf(
      tester.element(find.byType(AccountsScreen)),
    );
    Text balance(String id) =>
        tester.widget<Text>(find.byKey(ValueKey('balance-$id')));

    // The global eye hides everything.
    await tester.tap(find.byKey(const ValueKey('toggle-balances')));
    await tester.pump();
    expect(balance('acc-salary').data, '••••');
    expect(balance('acc-expense').data, '••••');

    // Showing one account wins over the global switch: only it is shown.
    await tester.tap(find.byKey(const ValueKey('hide-acc-salary')));
    await tester.pump();
    expect(container.read(privacyModeProvider), isFalse);
    expect(balance('acc-salary').data, isNot('••••'));
    expect(balance('acc-expense').data, '••••');

    // The global eye then hides all, and shows all again.
    await tester.tap(find.byKey(const ValueKey('toggle-balances')));
    await tester.pump();
    expect(balance('acc-salary').data, '••••');
    await tester.tap(find.byKey(const ValueKey('toggle-balances')));
    await tester.pump();
    expect(balance('acc-salary').data, isNot('••••'));
    expect(balance('acc-expense').data, isNot('••••'));

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 50));
  });

  testWidgets('sections fold; FDs show maturity; net worth can leave one out', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final now = DateTime.now();
    await db.accountsDao.upsertPhysicalAccount(
      PhysicalAccountsCompanion(
        id: const Value('fd'),
        name: const Value('SBI FD'),
        institution: const Value('SBI'),
        accountMask: const Value('9999'),
        accountType: const Value('Fixed Deposit'),
        balanceMinorUnits: const Value(10000000),
        fdRateBps: const Value(700),
        fdStartDate: Value(DateTime(now.year, now.month, now.day)),
        fdMaturityDate: Value(DateTime(now.year + 1, now.month, now.day)),
        includeInNetWorth: const Value(false),
        createdAt: Value(now),
        updatedAt: Value(now),
      ),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [databaseProvider.overrideWithValue(db)],
        child: const MaterialApp(home: AccountsScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));

    // Its own section, with what it will be worth.
    expect(find.text('Fixed deposits'), findsOneWidget);
    // Section headers say how many accounts, never an amount.
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('section-count-deposit')))
          .data,
      '1 account',
    );
    expect(find.byKey(const ValueKey('fd-maturity-fd')), findsOneWidget);
    expect(find.textContaining('7.00% a year'), findsOneWidget);
    // Left out of net worth, and the card says so.
    expect(find.textContaining('1 left out'), findsOneWidget);

    // Folding a section hides its accounts; tapping again shows them.
    expect(find.byKey(const ValueKey('balance-acc-salary')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('fold-bank')));
    await tester.pump();
    expect(find.byKey(const ValueKey('balance-acc-salary')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('fold-bank')));
    await tester.pump();
    expect(find.byKey(const ValueKey('balance-acc-salary')), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 50));
  });

  testWidgets(
    'AccountsScreen displays Net Worth, Credit Lines, and Bank Accounts',
    (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [databaseProvider.overrideWithValue(db)],
          child: const MaterialApp(home: AccountsScreen()),
        ),
      );

      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));

      expect(find.text('Accounts'), findsOneWidget);
      expect(find.text('Net worth'), findsOneWidget);
      expect(find.text('Bank & cash'), findsOneWidget);
      expect(find.text('Credit cards'), findsOneWidget);

      // Verify credit card utilization card
      expect(find.text('ICICI Sapphiro Card'), findsOneWidget);
      // Usage pill shows only the percentage: 14,250 of 1,50,000 = 10%.
      expect(find.text('10%'), findsOneWidget);
      expect(find.textContaining('Pay before'), findsNothing);
      // Billing cycle: days left, due date, and whether you can pay it.
      expect(find.byKey(const ValueKey('cycle-days-acc-cc')), findsOneWidget);
      expect(find.byKey(const ValueKey('due-acc-cc')), findsOneWidget);
      // The paying-account box: ticked or not, and + spare / − short.
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('afford-acc-cc')),
          matching: find.textContaining(RegExp('^[+\u2212]₹')),
        ),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('cards-summary')), findsOneWidget);
      expect(find.textContaining('Limit'), findsOneWidget);
      // Which bank each account is with is shown.
      expect(find.textContaining('HDFC Bank ••4012'), findsOneWidget);

      // Verify bank accounts
      expect(find.text('Primary HDFC Salary'), findsOneWidget);
      expect(find.text('ICICI Daily Expenses'), findsOneWidget);

      // The eye in the top bar hides and shows every balance.
      await tester.tap(find.byKey(const ValueKey('toggle-balances')));
      await tester.pump();
      expect(find.text('••••'), findsWidgets);
      await tester.tap(find.byKey(const ValueKey('toggle-balances')));
      await tester.pump();
      expect(find.text('Primary HDFC Salary'), findsOneWidget);

      // Adding an account is the plus at the bottom right.
      final addAccount = find.byTooltip('Add account or card');
      expect(addAccount, findsOneWidget);
      await tester.tap(addAccount);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byType(CreateAccountSheet), findsOneWidget);
      expect(
        find.widgetWithText(ElevatedButton, 'Add account'),
        findsOneWidget,
      );

      // Close the add sheet, then edit an existing account by tapping it.
      Navigator.of(tester.element(find.byType(CreateAccountSheet))).pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      // Net worth opens its breakdown.
      await tester.tap(find.byKey(const ValueKey('networth-card')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const ValueKey('networth-total')), findsOneWidget);
      Navigator.of(tester.element(find.byType(NetWorthSheet))).pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      // Tapping an account opens its page; edit from there.
      await tester.tap(find.text('Primary HDFC Salary'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.byType(AccountDetailScreen), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 400));

      // Set the balance by hand with the number keyboard.
      await tester.tap(find.byKey(const ValueKey('update-balance')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.enterText(
        find.byKey(const ValueKey('balance-field')),
        '2000',
      );
      await tester.tap(find.text('Update'));
      for (var i = 0; i < 5; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
      final updated = (await tester.runAsync(
        () => db.accountsDao.getPhysicalAccountById('acc-salary'),
      ))!;
      expect(updated.balanceMinorUnits, 200000);
      await tester.tap(find.byTooltip('Edit account'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Edit account'), findsWidgets);
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Primary HDFC Salary'),
        'HDFC Salary',
      );
      await tester.tap(find.widgetWithText(ElevatedButton, 'Save changes'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)),
      );
      await tester.pump(const Duration(milliseconds: 400));
      final renamed = (await tester.runAsync(
        () => db.accountsDao.getPhysicalAccountById('acc-salary'),
      ))!;
      expect(renamed.name, 'HDFC Salary');
      expect(renamed.balanceMinorUnits, 200000); // the edit keeps the balance

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 50));
    },
  );

  testWidgets('an FD asks for its rate and dates and is saved with them', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [databaseProvider.overrideWithValue(db)],
        child: const MaterialApp(home: Scaffold(body: CreateAccountSheet())),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('Account type'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    // A real dropdown under the field: scroll it to Fixed Deposit.
    await tester.ensureVisible(
      find.byKey(const ValueKey('pick-Fixed Deposit')),
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('pick-Fixed Deposit')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    // FD-only questions appear.
    expect(find.text('Amount deposited (INR)'), findsOneWidget);
    expect(find.byKey(const ValueKey('fd-rate')), findsOneWidget);

    await tester.enterText(find.byType(TextFormField).at(0), 'SBI FD');
    await tester.enterText(find.byType(TextFormField).at(1), 'SBI');
    await tester.enterText(
      find.widgetWithText(TextFormField, '50000.00'),
      '100000',
    );
    await tester.enterText(find.byKey(const ValueKey('fd-rate')), '7.25');
    await tester.pump();
    await tester.ensureVisible(find.text('Add account').last);
    await tester.tap(find.text('Add account').last);
    for (var i = 0; i < 4; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    final fd = (await tester.runAsync(
      () => db.select(db.physicalAccounts).get(),
    ))!.firstWhere((a) => a.name == 'SBI FD');
    expect(fd.fdRateBps, 725);
    expect(fd.balanceMinorUnits, 10000000);
    expect(fd.includeInNetWorth, isTrue);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 50));
  });

  testWidgets(
    'a card takes its next statement and payment dates from a calendar, '
    'and splits what it owes between the bill and the next one',
    (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [databaseProvider.overrideWithValue(db)],
          child: const MaterialApp(home: Scaffold(body: CreateAccountSheet())),
        ),
      );
      await tester.pump();
      await tester.enterText(find.byType(TextFormField).at(0), 'Slice');
      await tester.enterText(find.byType(TextFormField).at(1), 'Slice');
      await tester.ensureVisible(find.byType(Switch).first);
      await tester.tap(find.byType(Switch).first);
      await tester.pump();
      // name, bank, digits, credit limit, outstanding
      await tester.enterText(find.byType(TextFormField).at(3), '50000');
      await tester.enterText(find.byType(TextFormField).at(4), '10000');

      Future<void> acceptDate(String key) async {
        await tester.ensureVisible(find.byKey(ValueKey(key)));
        await tester.tap(find.byKey(ValueKey(key)));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.tap(find.text('OK'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
      }

      // Next statement tomorrow; next payment today: the payment is for the
      // bill already generated, so Rivero asks what is left on it.
      await acceptDate('next-statement');
      await acceptDate('next-due');
      final today = DateUtils.dateOnly(DateTime.now());
      final tomorrow = today.add(const Duration(days: 1));
      expect(find.byKey(const ValueKey('bill-left')), findsOneWidget);
      await tester.enterText(find.byKey(const ValueKey('bill-left')), '4000');
      await tester.pump();
      // Just the fields: no sentences about which statement gets what.
      expect(find.textContaining('goes on the'), findsNothing);

      await tester.ensureVisible(find.text('Add account').last);
      await tester.tap(find.text('Add account').last);
      for (var i = 0; i < 4; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }
      final card = (await tester.runAsync(
        () => db.select(db.physicalAccounts).get(),
      ))!.firstWhere((a) => a.name == 'Slice');
      expect(card.statementDay, tomorrow.day);
      expect(card.paymentDueDay, today.day);
      expect(card.balanceMinorUnits, -1000000);
      expect(card.unbilledMinorUnits, 600000);
      final bill = CardBill.of(
        accounts: [card],
        transactions: const [],
        now: DateTime.now(),
      )[card.id]!;
      expect(bill.due, 400000);
      expect(bill.unbilled, 600000);

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 50));
    },
  );

  testWidgets('an account can take one of the bank icons already added', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final dir = Directory.systemTemp.createTempSync('rivero_icons');
    final icon = File('${dir.path}/kotak.png')..writeAsBytesSync([1, 2, 3]);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          bankIconsProvider.overrideWith((ref) => {'kotak': icon.path}),
        ],
        child: const MaterialApp(home: Scaffold(body: CreateAccountSheet())),
      ),
    );
    await tester.pump();
    await tester.ensureVisible(find.byKey(const ValueKey('account-bank-icon')));
    await tester.tap(find.byKey(const ValueKey('account-bank-icon')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byKey(const ValueKey('pick-icon-kotak')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    // The account's picture is now that icon.
    expect(
      tester
          .widgetList<BankBadge>(find.byType(BankBadge))
          .any((b) => b.imagePath == icon.path && b.size == 48),
      isTrue,
    );

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 50));
  });

  testWidgets('cards: what they owe in all, the bill due, one short answer', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final mem = RiveroDatabase.memory();
    addTearDown(mem.close);
    final now = DateTime.now();
    // The statement was today: what is spent from today goes on the next one.
    final today = now.day > 28 ? 28 : now.day;
    final at = DateTime(now.year, now.month, today, 1);
    await tester.runAsync(() async {
      Future<void> acc(
        String id,
        int bal, {
        bool card = false,
        String? paidFrom,
      }) => mem.accountsDao.upsertPhysicalAccount(
        PhysicalAccountsCompanion(
          id: Value(id),
          name: Value(id),
          institution: const Value('Slice'),
          accountMask: Value(card ? '9167' : '1111'),
          balanceMinorUnits: Value(bal),
          isLiability: Value(card),
          creditLimitMinorUnits: Value(card ? 5800000 : 0),
          statementDay: Value(card ? today : null),
          paymentDueDay: Value(card ? 5 : null),
          billsPaidFromAccountId: Value(paidFrom),
          createdAt: Value(at),
          updatedAt: Value(at),
        ),
      );
      await acc('Salary', 10000000); // plenty, but not for this card
      await acc('Slice Savings', 495623);
      await acc('Slice CC', -544900, card: true, paidFrom: 'Slice Savings');
      await mem.transactionsDao.insertTransaction(
        TransactionsCompanion(
          id: const Value('new-spend'),
          physicalAccountId: const Value('Slice CC'),
          amountMinorUnits: const Value(-34100),
          transactionType: const Value(TransactionType.creditCardPurchase),
          transactionState: const Value(TransactionState.confirmed),
          merchant: const Value('Shop'),
          category: const Value('Food'),
          transactionTimestamp: Value(at.add(const Duration(hours: 1))),
          createdAt: Value(at),
        ),
      );
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [databaseProvider.overrideWithValue(mem)],
        child: const MaterialApp(home: AccountsScreen()),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 250)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));

    String text(String key) =>
        tester.widget<Text>(find.byKey(ValueKey(key))).data!;
    // Everything owed, including the new spend.
    expect(text('cards-owe'), 'Cards owe ₹5,449.00');
    // The bill due (₹5,449 − ₹341), judged on Slice Savings alone: short,
    // like the card itself says (the salary account does not count).
    expect(text('cards-due'), contains('₹5,108.00 due'));
    expect(text('cards-due'), contains('short by ₹151.77'));
    // This cycle's spends, beside the bill; no sentence about the next one.
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('this-cycle-Slice CC')),
        matching: find.text('₹341.00'),
      ),
      findsOneWidget,
    );
    expect(find.textContaining('goes on the'), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 50));
  });

  testWidgets('a card payment is recorded from the card page', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final mem = RiveroDatabase.memory();
    addTearDown(mem.close);
    final now = DateTime.now();
    final at = DateTime(now.year, now.month - 1);
    await tester.runAsync(() async {
      Future<void> acc(String id, int bal, {bool card = false}) =>
          mem.accountsDao.upsertPhysicalAccount(
            PhysicalAccountsCompanion(
              id: Value(id),
              name: Value(id),
              institution: const Value('Slice'),
              accountMask: Value(card ? '9167' : '1111'),
              balanceMinorUnits: Value(bal),
              isLiability: Value(card),
              creditLimitMinorUnits: Value(card ? 5800000 : 0),
              statementDay: Value(card ? 1 : null),
              paymentDueDay: Value(card ? 20 : null),
              billsPaidFromAccountId: Value(card ? 'Savings' : null),
              createdAt: Value(at),
              updatedAt: Value(at),
            ),
          );
      await acc('Savings', 1000000);
      await acc('Card', -300000, card: true);
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [databaseProvider.overrideWithValue(mem)],
        child: const MaterialApp(home: AccountDetailScreen(accountId: 'Card')),
      ),
    );
    Future<void> settle() async {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 250)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    await settle();
    await tester.tap(find.byKey(const ValueKey('record-payment')));
    await settle();
    // More than the card owes cannot be recorded.
    await tester.enterText(
      find.byKey(const ValueKey('bill-paid-amount')),
      '3001',
    );
    await tester.pump();
    expect(find.textContaining('More than the card owes'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.byKey(const ValueKey('bill-paid-save')))
          .onPressed,
      isNull,
    );
    // The bill due now, paid from the card's paying account (first choice).
    await tester.tap(find.byKey(const ValueKey('pay-due')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('bill-paid-save')));
    await settle();
    await settle();
    Future<int> bal(String id) async => (await tester.runAsync(
      () => mem.accountsDao.getPhysicalAccountById(id),
    ))!.balanceMinorUnits;
    expect(await bal('Card'), 0);
    expect(await bal('Savings'), 700000);
    expect(find.byKey(const ValueKey('record-payment')), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 50));
  });

  testWidgets('big amounts shrink to fit on a phone-width Accounts page', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final mem = RiveroDatabase.memory();
    addTearDown(mem.close);
    final at = DateTime(2026, 11);
    await tester.runAsync(() async {
      Future<void> acc(String id, int bal, {bool card = false}) =>
          mem.accountsDao.upsertPhysicalAccount(
            PhysicalAccountsCompanion(
              id: Value(id),
              name: Value('$id with a long name'),
              institution: const Value('HDFC Bank'),
              accountMask: const Value('1234'),
              balanceMinorUnits: Value(bal),
              isLiability: Value(card),
              creditLimitMinorUnits: Value(card ? 99999999900 : 0),
              statementDay: Value(card ? 21 : null),
              paymentDueDay: Value(card ? 5 : null),
              createdAt: Value(at),
              updatedAt: Value(at),
            ),
          );
      await acc('Savings', 12345678900);
      await acc('Card', -12345678900, card: true);
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [databaseProvider.overrideWithValue(mem)],
        child: const MaterialApp(home: AccountsScreen()),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 250)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    // No overflow stripes: every amount fits its space.
    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('due-Card')), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 50));
  });
}
