import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rivero/core/database/daos/settings_dao.dart';
import 'package:rivero/core/ingestion/platform/notification_bridge.dart';
import 'package:rivero/core/providers/app_providers.dart';
import 'package:rivero/design_system/rivero_tokens.dart';
import 'package:rivero/design_system/widgets/rivero_card.dart';
import 'package:rivero/features/main/main_screen.dart';

/// Newer Android versions keep some messages private from apps like Rivero
/// (one-time passwords, and on some phones bank messages): those payments
/// are not captured. When new ones arrived, Home says so once a day and
/// offers to log a payment. Nothing technical.
class HiddenMessagesNudge extends ConsumerStatefulWidget {
  const HiddenMessagesNudge({super.key});

  @override
  ConsumerState<HiddenMessagesNudge> createState() =>
      _HiddenMessagesNudgeState();
}

class _HiddenMessagesNudgeState extends ConsumerState<HiddenMessagesNudge>
    with WidgetsBindingObserver {
  /// New hidden messages to mention (0 = say nothing).
  int _new = 0;
  int _total = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _check();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _check();
  }

  Future<void> _check() async {
    if (!NotificationBridge.supported) return;
    final d = await NotificationBridge.diagnostics();
    final total = (d['hidden'] as int?) ?? 0;
    final at = DateTime.fromMillisecondsSinceEpoch(
      (d['hiddenTime'] as int?) ?? 0,
    );
    final seen =
        (await ref
                    .read(databaseProvider)
                    .settingsDao
                    .get(SettingKeys.hiddenSeen) ??
                '0|')
            .split('|');
    final seenCount = int.tryParse(seen.first) ?? 0;
    final seenAt = DateTime.tryParse(seen.length > 1 ? seen[1] : '');
    final now = DateTime.now();
    final today = DateUtils.isSameDay(seenAt, now);
    final fresh = now.difference(at) < const Duration(days: 1);
    if (mounted) {
      setState(() {
        _total = total;
        _new = total > seenCount && fresh && !today ? total - seenCount : 0;
      });
    }
  }

  Future<void> _seen() async {
    await ref
        .read(databaseProvider)
        .settingsDao
        .set(
          SettingKeys.hiddenSeen,
          '$_total|${DateTime.now().toIso8601String()}',
        );
    if (mounted) setState(() => _new = 0);
  }

  @override
  Widget build(BuildContext context) {
    if (_new == 0) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: RiveroSpacing.xl),
      child: RiveroCard(
        key: const ValueKey('hidden-nudge'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(
                  Icons.mark_email_unread_outlined,
                  color: RiveroColors.warning,
                ),
                const SizedBox(width: RiveroSpacing.md),
                Expanded(
                  child: Text(
                    "Some bank messages couldn't be read",
                    style: RiveroTypography.bodyLarge,
                  ),
                ),
              ],
            ),
            const SizedBox(height: RiveroSpacing.xs),
            Text(
              'Android kept $_new ${_new == 1 ? 'message' : 'messages'} from '
              'your bank or payment apps private today. If one was a '
              'payment, log it so your numbers stay right.',
              style: RiveroTypography.bodySmall,
            ),
            const SizedBox(height: RiveroSpacing.sm),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(onPressed: _seen, child: const Text('Not now')),
                const SizedBox(width: RiveroSpacing.sm),
                FilledButton(
                  key: const ValueKey('hidden-nudge-log'),
                  onPressed: () {
                    _seen();
                    ref.read(selectedNavIndexProvider.notifier).state =
                        MainScreen.logIndex;
                  },
                  style: FilledButton.styleFrom(shape: const StadiumBorder()),
                  child: const Text('Log a payment'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
