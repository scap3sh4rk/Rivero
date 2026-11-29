import 'package:drift/drift.dart';
import 'package:rivero/core/database/database.dart';
import 'package:rivero/core/database/tables/app_settings_table.dart';

part 'settings_dao.g.dart';

/// Well-known setting keys.
abstract final class SettingKeys {
  static const salaryDay = 'salary_day';
  static const monthlySalary = 'monthly_salary_minor';
  static const reserveCreditCards = 'reserve_credit_cards';
  static const onboarded = 'onboarded';
  static const lastPlannedSalaryTxn = 'last_planned_salary_txn';
  static const lastPlannedCycleStart = 'last_planned_cycle_start';
  static const openOnLog = 'open_on_log';
  static const accountTypes = 'account_types_json';
  static const countOwed = 'count_owed_in_sts';

  /// '1' = Safe to spend shows a shortfall as a negative amount, not 0.
  static const showNegativeSts = 'show_negative_sts';
  static const logCategories = 'log_categories_json';
  static const appLock = 'app_lock';
  static const lastLogAccount = 'last_log_account';
  static const font = 'font_family';
  static const salaryAccount = 'salary_account_id';
  static const tourDone = 'tour_done';

  /// Reminder switches ('0' = off; anything else, including unset, = on).
  static const remindCards = 'remind_cards';
  static const remindAutopay = 'remind_autopay';
  static const remindOwed = 'remind_owed';

  /// Automatic backup frequency (off, daily, weekly) and the last backup.
  static const autoBackup = 'auto_backup';
  static const lastBackupAt = 'last_backup_at';

  /// '1' = confident captures count straight away; '0' (the app default) =
  /// every capture waits on Home for Accept or Ignore.
  static const captureAutoAccept = 'capture_auto_accept';

  /// Capture rules as JSON (see CaptureRules).
  static const captureRules = 'capture_rules_json';

  /// Payees the user said are not subscriptions (JSON list).
  static const dismissedSubscriptions = 'dismissed_subscriptions_json';

  /// Savings goals (JSON list, see Goals).
  static const goals = 'goals_json';

  /// Rates to rupees (JSON: code -> paise per unit), see ExchangeRates.
  static const exchangeRates = 'exchange_rates_json';

  /// Accounts page: section order and folded sections (AccountGroupPrefs).
  static const accountGroups = 'account_groups_json';

  /// '0' = the net worth card is hidden on Accounts.
  static const showNetWorth = 'show_net_worth';

  /// Home cards the user picked, in order (JSON list of names).
  static const homeWidgets = 'home_widgets_json';

  /// Pictures per bank (JSON: BankIcons.key -> file path).
  static const bankIcons = 'bank_icons_json';
  static const primaryUpi = 'primary_upi_package';
  static const primaryUpiName = 'primary_upi_name';

  /// Category and note picked on the notification of a bank message Rivero
  /// could not read (JSON: log id -> {category, note}), offered again when
  /// it is added from Home.
  static const unreadableChoices = 'unreadable_choices_json';

  /// Pop-up choices whose notification was not processed yet (JSON: capture
  /// id -> choice), retried on each capture run for three days.
  static const waitingDecisions = 'waiting_decisions_json';

  /// Appearance choices (JSON, see Look).
  static const look = 'look_json';

  /// Accounts whose balance is masked on screen (JSON list of ids).
  static const hiddenBalances = 'hidden_balances_json';

  /// Money (paise) in the spending account that Safe to spend never counts.
  static const keepUntouched = 'keep_untouched_minor';

  /// Cycle (yyyy-mm-dd of its start) whose plan money already moved before
  /// Rivero was set up: Apply never moves it again.
  static const planMovedOutside = 'plan_moved_outside_cycle';

  /// How many messages Android had hidden from Rivero when the user last
  /// put the "couldn't be read" note on Home away, and when ("count|ISO").
  static const hiddenSeen = 'hidden_messages_seen';

  /// '0' = never look for app updates by itself (Settings > About).
  static const updateAuto = 'update_auto';

  /// When updates were last looked for (ISO time), at most once a day.
  static const updateLastCheck = 'update_last_check';

  /// Build number of an update the user put off ("Later"): not offered on
  /// Home again until a newer one comes out.
  static const updateDismissed = 'update_dismissed';
}

@DriftAccessor(tables: [AppSettings])
class SettingsDao extends DatabaseAccessor<RiveroDatabase>
    with _$SettingsDaoMixin {
  SettingsDao(super.attachedDatabase);

  Future<String?> get(String key) async {
    final row = await (select(
      appSettings,
    )..where((t) => t.key.equals(key))).getSingleOrNull();
    return row?.value;
  }

  /// The value of [key], updated whenever it changes.
  Stream<String?> watch(String key) => (select(
    appSettings,
  )..where((t) => t.key.equals(key))).watchSingleOrNull().map((r) => r?.value);

  Future<int?> getInt(String key) async => int.tryParse(await get(key) ?? '');

  Future<void> set(String key, String value) => into(
    appSettings,
  ).insertOnConflictUpdate(AppSettingsCompanion.insert(key: key, value: value));
}
