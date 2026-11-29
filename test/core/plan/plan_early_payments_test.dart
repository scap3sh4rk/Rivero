import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:rivero/core/database/database.dart';
import 'package:rivero/core/domain/account_role.dart';
import 'package:rivero/core/domain/transaction_enums.dart';
import 'package:rivero/core/ledger/ledger_service.dart';
import 'package:rivero/core/plan/salary_plan_service.dart';

import '../../test_helper.dart';

/// Salary landed early (28 Nov, pay day 1 Dec); ₹5,000 went to family the
/// same day, before the plan was applied. The new cycle's Family category
/// must count it, not start at zero (which would invite paying twice).
void main() {
  setUpAll(setupTestDatabase);

  test('plan payments made after an early salary count in its cycle', () async {
    final db = RiveroDatabase.memory();
    addTearDown(db.close);
    final at = DateTime(2026, 11);
    await db.accountsDao.upsertPhysicalAccount(
      PhysicalAccountsCompanion(
        id: const Value('salary'),
        name: const Value('Salary'),
        institution: const Value('Bank'),
        accountMask: const Value('1111'),
        balanceMinorUnits: const Value(0),
        createdAt: Value(at),
        updatedAt: Value(at),
      ),
    );
    for (final (id, role, name) in [
      ('exp', AccountRole.expense, 'Monthly expenses'),
      ('fam', AccountRole.custom, 'Family'),
    ]) {
      await db.accountsDao.upsertBucket(
        AllocationBucketsCompanion(
          id: Value(id),
          name: Value(name),
          role: Value(role),
          allocatedMinorUnits: const Value(1500000),
          spentMinorUnits: const Value(1500000), // last cycle: all used
          createdAt: Value(at),
          updatedAt: Value(at),
        ),
      );
    }
    final ledger = LedgerService(db);
    final salary = await ledger.recordManual(
      accountId: 'salary',
      amountMinorUnits: 5000000,
      type: TransactionType.income,
      merchant: 'ACME salary',
      category: 'Income',
      at: DateTime(2026, 11, 28, 9),
    );
    // An older Family payment (last cycle) must not count.
    await ledger.recordManual(
      accountId: 'salary',
      amountMinorUnits: -100000,
      type: TransactionType.planTransfer,
      merchant: 'Mom (October)',
      category: 'Family',
      bucketId: 'fam',
      at: DateTime(2026, 11, 2, 10),
    );
    await ledger.recordManual(
      accountId: 'salary',
      amountMinorUnits: -500000,
      type: TransactionType.planTransfer,
      merchant: 'Mom',
      category: 'Family',
      bucketId: 'fam',
      at: DateTime(2026, 11, 28, 18),
    );

    await SalaryPlanService(db).apply(
      salary: 5000000,
      allocations: {'exp': 2000000, 'fam': 1500000},
      salaryTransactionId: salary,
      cycleStart: DateTime(2026, 12),
      moveMoney: false,
    );

    final fam = (await db.accountsDao.getBucketById('fam'))!;
    expect(fam.spentMinorUnits, 500000); // ₹5,000 of ₹15,000 already sent
    final exp = (await db.accountsDao.getBucketById('exp'))!;
    expect(exp.spentMinorUnits, 0);
  });

  for (final (paidByHand, planMoves) in [(1000000, 0), (400000, 600000)]) {
    test('a category the plan moves: paid ${paidByHand ~/ 100} by hand early, '
        'the plan moves ${planMoves ~/ 100}', () async {
      final db = RiveroDatabase.memory();
      addTearDown(db.close);
      final at = DateTime(2026, 11);
      for (final (id, mask) in [('salary', '1111'), ('mf', '2222')]) {
        await db.accountsDao.upsertPhysicalAccount(
          PhysicalAccountsCompanion(
            id: Value(id),
            name: Value(id),
            institution: const Value('Bank'),
            accountMask: Value(mask),
            balanceMinorUnits: const Value(0),
            createdAt: Value(at),
            updatedAt: Value(at),
          ),
        );
      }
      await db.accountsDao.upsertBucket(
        AllocationBucketsCompanion(
          id: const Value('inv'),
          name: const Value('Mutual funds'),
          role: const Value(AccountRole.investment),
          allocatedMinorUnits: const Value(1000000),
          linkedPhysicalAccountId: const Value('mf'),
          createdAt: Value(at),
          updatedAt: Value(at),
        ),
      );
      final ledger = LedgerService(db);
      final salary = await ledger.recordManual(
        accountId: 'salary',
        amountMinorUnits: 5000000,
        type: TransactionType.income,
        merchant: 'ACME salary',
        category: 'Income',
        at: DateTime(2026, 11, 28, 9),
      );
      await ledger.recordManual(
        accountId: 'salary',
        amountMinorUnits: -paidByHand,
        type: TransactionType.planTransfer,
        merchant: 'SIP',
        category: 'Mutual funds',
        bucketId: 'inv',
        at: DateTime(2026, 11, 28, 18),
      );
      await SalaryPlanService(db).apply(
        salary: 5000000,
        allocations: {'inv': 1000000},
        salaryTransactionId: salary,
        cycleStart: DateTime(2026, 12),
        moveMoney: true,
      );
      final bal = (await db.accountsDao.getPhysicalAccountById('salary'))!
          .balanceMinorUnits;
      expect(bal, 5000000 - paidByHand - planMoves); // never moved twice
      final mf = (await db.accountsDao.getPhysicalAccountById('mf'))!
          .balanceMinorUnits;
      expect(mf, planMoves);
      final inv = (await db.accountsDao.getBucketById('inv'))!;
      expect(inv.spentMinorUnits, 1000000); // paid once, in full
    });
  }
}
