import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:rivero/core/ingestion/platform/notification_bridge.dart';
import 'package:rivero/design_system/rivero_tokens.dart';
import 'package:rivero/design_system/widgets/rivero_card.dart';

/// The one command that lets Rivero read notifications Android hides.
const allowHiddenCommand =
    'adb shell appops set dev.scap3sh4rk.rivero '
    'RECEIVE_SENSITIVE_NOTIFICATIONS allow';

/// On Home while Android hides bank messages from Rivero (Android 15+ shows
/// apps "Sensitive notification content hidden" instead of the text): says
/// so once, instead of a message for each, and how to allow it.
class HiddenMessagesCard extends StatefulWidget {
  const HiddenMessagesCard({super.key});

  @override
  State<HiddenMessagesCard> createState() => _HiddenMessagesCardState();
}

class _HiddenMessagesCardState extends State<HiddenMessagesCard>
    with WidgetsBindingObserver {
  int _hidden = 0;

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
    final access = await NotificationBridge.sensitiveAccess();
    final d = await NotificationBridge.diagnostics();
    final hidden = (d['hidden'] as int?) ?? 0;
    final at = DateTime.fromMillisecondsSinceEpoch(
      (d['hiddenTime'] as int?) ?? 0,
    );
    final recent = DateTime.now().difference(at) < const Duration(days: 14);
    if (mounted) {
      setState(() => _hidden = access != 'allowed' && recent ? hidden : 0);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_hidden == 0) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: RiveroSpacing.xl),
      child: RiveroCard(
        key: const ValueKey('hidden-messages'),
        onTap: () => showHiddenMessagesHelp(context),
        child: Row(
          children: [
            const Icon(
              Icons.visibility_off_outlined,
              color: RiveroColors.warning,
            ),
            const SizedBox(width: RiveroSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Android is hiding bank messages from Rivero',
                    style: RiveroTypography.bodyLarge,
                  ),
                  Text(
                    'Rivero only sees "Sensitive notification content '
                    'hidden", so those payments are not captured. Tap to '
                    'see how to allow it; until then, log them on Log.',
                    style: RiveroTypography.bodySmall,
                  ),
                ],
              ),
            ),
            const Icon(Icons.chevron_right_rounded),
          ],
        ),
      ),
    );
  }
}

/// How to let Rivero read the notifications Android hides.
Future<void> showHiddenMessagesHelp(BuildContext context) => showDialog<void>(
  context: context,
  builder: (ctx) => AlertDialog(
    title: const Text('Let Rivero read bank messages'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Newer Android versions hide notifications they think are '
            'sensitive (one-time passwords, and on many phones bank '
            'messages) from apps that read notifications. There is no '
            'switch for it on the phone: it is allowed once, from a '
            'computer.',
            style: RiveroTypography.bodySmall,
          ),
          const SizedBox(height: RiveroSpacing.md),
          Text(
            '1. On the phone: Settings › About phone › tap Build number 7 '
            'times, then Developer options › USB debugging on.\n'
            '2. On a computer with Android platform tools (adb), connect '
            'the phone and allow it.\n'
            '3. Run this command:',
            style: RiveroTypography.bodyMedium,
          ),
          const SizedBox(height: RiveroSpacing.sm),
          SelectableText(
            allowHiddenCommand,
            style: RiveroTypography.bodySmall.copyWith(
              fontFamily: 'JetBrains Mono',
            ),
          ),
          const SizedBox(height: RiveroSpacing.sm),
          Text(
            "4. Turn Rivero's notification access off and on again (or "
            'restart the phone). You can turn USB debugging off after.\n'
            'It only lets Rivero read the messages; nothing leaves the phone.',
            style: RiveroTypography.bodySmall,
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () {
          Clipboard.setData(const ClipboardData(text: allowHiddenCommand));
          ScaffoldMessenger.of(ctx)
              .showSnackBar(const SnackBar(content: Text('Command copied')));
        },
        child: const Text('Copy command'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(ctx),
        child: const Text('OK'),
      ),
    ],
  ),
);
