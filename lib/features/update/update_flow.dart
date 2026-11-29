import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:rivero/core/database/daos/settings_dao.dart';
import 'package:rivero/core/database/database.dart';
import 'package:rivero/core/ingestion/platform/notification_bridge.dart';
import 'package:rivero/core/providers/app_providers.dart';
import 'package:rivero/core/update/update_checker.dart';
import 'package:rivero/design_system/rivero_tokens.dart';
import 'package:rivero/design_system/widgets/rivero_card.dart';

/// A newer release found by the last check (shown on Home), or null.
final availableUpdateProvider = StateProvider<AppUpdate?>((ref) => null);

/// Looks for an update if automatic checks are on and the last one was a
/// day or more ago. Returns the newer release, or null. Quiet on failure
/// (no network): the next start or resume tries again.
Future<AppUpdate?> dailyUpdateCheck(
  RiveroDatabase db, {
  UpdateChecker checker = const UpdateChecker(),
  DateTime? now,
}) async {
  if (!NotificationBridge.supported) return null;
  final dao = db.settingsDao;
  if (await dao.get(SettingKeys.updateAuto) == '0') return null;
  final at = now ?? DateTime.now();
  final last = DateTime.tryParse(
    await dao.get(SettingKeys.updateLastCheck) ?? '',
  );
  if (last != null && at.difference(last) < const Duration(days: 1)) {
    return null;
  }
  final build = await NotificationBridge.appBuild();
  if (build == null) return null;
  try {
    final update = await checker.check(build);
    await dao.set(SettingKeys.updateLastCheck, at.toIso8601String());
    return update;
  } on UpdateException {
    return null;
  }
}

String _size(int bytes) => '${(bytes / (1024 * 1024)).toStringAsFixed(0)} MB';

/// Asks before downloading [u], downloads it with progress, then opens
/// Android's installer (which shows its own confirmation).
Future<void> offerUpdate(BuildContext context, AppUpdate u) async {
  final go = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text('Rivero ${u.version} is available'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Download ${_size(u.apkSize)} from GitHub and install it? '
              'Your data stays as it is.',
              style: RiveroTypography.bodyMedium,
            ),
            if (u.notes.isNotEmpty) ...[
              const SizedBox(height: RiveroSpacing.md),
              Text("What's new", style: RiveroTypography.titleMedium),
              const SizedBox(height: RiveroSpacing.xs),
              Text(u.notes, style: RiveroTypography.bodySmall),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Later'),
        ),
        FilledButton(
          key: const ValueKey('update-go'),
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Update'),
        ),
      ],
    ),
  );
  if (go != true || !context.mounted) return;
  final messenger = ScaffoldMessenger.of(context);
  final dir = Directory(p.join((await getTemporaryDirectory()).path, 'updates'))
    ..createSync(recursive: true);
  final file = File(p.join(dir.path, 'rivero-${u.build}.apk'));
  // Already downloaded (the first try stopped at Android's permission).
  if (!(file.existsSync() && file.lengthSync() == u.apkSize)) {
    if (!context.mounted) return;
    final error = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _DownloadDialog(update: u, file: file),
    );
    if (error != null) {
      messenger.showSnackBar(SnackBar(content: Text(error)));
      return;
    }
  }
  final result = await NotificationBridge.installApk(file.path);
  if (result == 'permission') {
    messenger.showSnackBar(
      const SnackBar(
        content: Text(
          'Allow "Install unknown apps" for Rivero, then come back and tap '
          'Update again.',
        ),
        duration: Duration(seconds: 8),
      ),
    );
  } else if (result != 'started') {
    messenger.showSnackBar(
      const SnackBar(content: Text('The update could not be opened')),
    );
  }
}

/// Downloads the update, showing progress. Pops null when done, or the
/// reason it failed.
class _DownloadDialog extends StatefulWidget {
  const _DownloadDialog({required this.update, required this.file});

  final AppUpdate update;
  final File file;

  @override
  State<_DownloadDialog> createState() => _DownloadDialogState();
}

class _DownloadDialogState extends State<_DownloadDialog> {
  double _progress = 0;

  @override
  void initState() {
    super.initState();
    const UpdateChecker()
        .download(
          widget.update,
          widget.file,
          onProgress: (v) {
            if (mounted) setState(() => _progress = v);
          },
        )
        .then(
          (_) {
            if (mounted) Navigator.pop(context);
          },
          onError: (Object e) {
            if (mounted) {
              Navigator.pop(
                context,
                e is UpdateException ? e.message : 'The download failed',
              );
            }
          },
        );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('Downloading Rivero ${widget.update.version}'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        LinearProgressIndicator(value: _progress),
        const SizedBox(height: RiveroSpacing.sm),
        Text(
          '${(_progress * 100).round()}% of ${_size(widget.update.apkSize)}',
          style: RiveroTypography.bodySmall,
        ),
      ],
    ),
  );
}

/// On Home when a newer version is out (until "Later").
class UpdateCard extends ConsumerWidget {
  const UpdateCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final u = ref.watch(availableUpdateProvider);
    if (u == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: RiveroSpacing.md),
      child: RiveroCard(
        key: const ValueKey('update-card'),
        child: Row(
          children: [
            Icon(Icons.system_update_rounded, color: RiveroColors.accent),
            const SizedBox(width: RiveroSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Rivero ${u.version} is available',
                    style: RiveroTypography.bodyLarge,
                  ),
                  Text(
                    '${_size(u.apkSize)} · your data stays as it is',
                    style: RiveroTypography.bodySmall,
                  ),
                ],
              ),
            ),
            TextButton(
              onPressed: () async {
                await ref
                    .read(databaseProvider)
                    .settingsDao
                    .set(SettingKeys.updateDismissed, '${u.build}');
                ref.read(availableUpdateProvider.notifier).state = null;
              },
              child: const Text('Later'),
            ),
            FilledButton(
              key: const ValueKey('update-card-go'),
              onPressed: () => offerUpdate(context, u),
              style: FilledButton.styleFrom(shape: const StadiumBorder()),
              child: const Text('Update'),
            ),
          ],
        ),
      ),
    );
  }
}
