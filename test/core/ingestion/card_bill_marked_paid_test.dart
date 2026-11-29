import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:rivero/core/database/database.dart';
import 'package:rivero/core/ingestion/ingestion_service.dart';
import 'package:rivero/core/ingestion/models/raw_notification.dart';
import 'package:rivero/core/ledger/ledger_service.dart';
import 'package:rivero/core/plan/defaults.dart';

import '../../test_helper.dart';

/// A card bill marked paid in Rivero, then the bank's message for that same
/// payment: it is the same payment, never a second one.
void main() {
  setUpAll(setupTestDatabase);
  late RiveroDatabase db;
  final t0 = DateTime(2026, 11, 20);

  setUp(() async {
    db = RiveroDatabase.memory();
    await ensureDefaults(db);
    Future<void> acc(String id, int bal, {bool card = false}) =>
        db.accountsDao.upsertPhysicalAccount(
          PhysicalAccountsCompanion(
            id: Value(id),
            name: Value(id),
            institution: const Value('Slice'),
            accountMask: Value(card ? '9167' : '1111'),
            balanceMinorUnits: Value(bal),
            isLiability: Value(card),
            creditLimitMinorUnits: Value(card ? 5800000 : 0),
            billsPaidFromAccountId: Value(card ? 'savings' : null),
            createdAt: Value(t0),
            updatedAt: Value(t0),
          ),
        );
    await acc('savings', 1000000);
    await acc('card', -510800, card: true);
  });
  tearDown(() => db.close());

  Future<int> bal(String id) async =>
      (await db.accountsDao.getPhysicalAccountById(id))!.balanceMinorUnits;

  Future<bool> bankMessage() async =>
      (await IngestionService(database: db).processNotification(
        RawNotification(
          id: 'sms',
          packageName: 'com.google.android.apps.messaging',
          sender: 'JM-SLICEB',
          title: 'JM-SLICEB',
          body:
              'Rs 5,108.00 debited from A/c XX1111 towards credit card '
              'XX9167 bill payment. UPI Ref 431700055555',
          receivedAt: DateTime.now().add(const Duration(hours: 3)),
        ),
      )).isDuplicate;

  test(
    'paid from savings in Rivero: the bank message is that payment',
    () async {
      await LedgerService(db).payCardBill(
        cardId: 'card',
        amountMinorUnits: 510800,
        fromAccountId: 'savings',
      );
      expect(await bankMessage(), isTrue);
      final all = await db.select(db.transactions).get();
      expect(all, hasLength(2)); // nothing new waiting for Accept
      expect(await bal('savings'), 1000000 - 510800);
      expect(await bal('card'), 0);
    },
  );

  test(
    '"it already left my account": the bank message is that payment',
    () async {
      await LedgerService(db)
          .payCardBill(cardId: 'card', amountMinorUnits: 510800);
      expect(await bankMessage(), isTrue);
      expect(await db.select(db.transactions).get(), hasLength(1));
      expect(await bal('savings'), 1000000);
      expect(await bal('card'), 0);
    },
  );

  test('a different amount is another payment', () async {
    await LedgerService(db).payCardBill(
      cardId: 'card',
      amountMinorUnits: 300000,
      fromAccountId: 'savings',
    );
    expect(await bankMessage(), isFalse);
  });
}
