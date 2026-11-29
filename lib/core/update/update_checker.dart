import 'dart:convert';
import 'dart:io';

/// A newer Rivero release on GitHub.
class AppUpdate {
  const AppUpdate({
    required this.version,
    required this.build,
    required this.apkUrl,
    required this.apkSize,
    required this.notes,
    required this.pageUrl,
  });

  /// "1.2.7"
  final String version;

  /// Android version code (the release's build number).
  final int build;

  /// The release's APK (https on github.com).
  final Uri apkUrl;

  /// In bytes, to check the download.
  final int apkSize;

  /// What changed (the release notes, shortened).
  final String notes;

  /// The release page.
  final Uri pageUrl;
}

/// Checks GitHub Releases for a newer Rivero and downloads its APK. Nothing
/// about the user is sent: an anonymous request for the latest release.
/// Installing is left to Android, which only accepts an APK signed with the
/// same key as the installed app.
class UpdateChecker {
  const UpdateChecker({HttpClient Function()? client})
    : _client = client ?? HttpClient.new;

  final HttpClient Function() _client;

  static final Uri _latest = Uri.parse(
    'https://api.github.com/repos/scap3sh4rk/Rivero/releases/latest',
  );

  /// The newer release, or null when [installedBuild] is the latest (or the
  /// release cannot be read). Throws [UpdateException] when GitHub cannot be
  /// reached.
  Future<AppUpdate?> check(int installedBuild) async {
    final client = _client()..connectionTimeout = const Duration(seconds: 10);
    try {
      final req = await client.getUrl(_latest);
      req.headers
        ..set(HttpHeaders.acceptHeader, 'application/vnd.github+json')
        ..set(HttpHeaders.userAgentHeader, 'Rivero-app');
      final res = await req.close().timeout(const Duration(seconds: 15));
      if (res.statusCode != 200) {
        await res.drain<void>();
        throw UpdateException('GitHub answered ${res.statusCode}');
      }
      final body = await res.transform(utf8.decoder).join();
      return parse(body, installedBuild);
    } on SocketException {
      throw const UpdateException('No internet connection');
    } on HandshakeException {
      throw const UpdateException('Could not reach GitHub securely');
    } finally {
      client.close();
    }
  }

  /// The release in GitHub's [json], if it is newer than [installedBuild]
  /// and has an APK on github.com. Tags look like "v1.2.7-21" (version,
  /// then build number).
  static AppUpdate? parse(String json, int installedBuild) {
    final Map<String, dynamic> r;
    try {
      r = jsonDecode(json) as Map<String, dynamic>;
    } on FormatException {
      return null;
    }
    final tag = r['tag_name'];
    if (tag is! String) return null;
    final m = RegExp(r'^v?(\d+\.\d+\.\d+)-(\d+)$').firstMatch(tag);
    if (m == null) return null;
    final build = int.parse(m[2]!);
    if (build <= installedBuild) return null;
    for (final a in (r['assets'] as List?) ?? const []) {
      if (a is! Map) continue;
      final name = a['name'];
      final url = Uri.tryParse('${a['browser_download_url']}');
      final size = a['size'];
      if (name is String &&
          name.endsWith('.apk') &&
          url != null &&
          url.scheme == 'https' &&
          url.host == 'github.com' &&
          size is int &&
          size > 0) {
        final notes = plainNotes('${r['body'] ?? ''}');
        return AppUpdate(
          version: m[1]!,
          build: build,
          apkUrl: url,
          apkSize: size,
          notes: notes.length > 600 ? '${notes.substring(0, 600)}…' : notes,
          pageUrl:
              Uri.tryParse('${r['html_url']}') ??
              Uri.https('github.com', '/scap3sh4rk/Rivero/releases'),
        );
      }
    }
    return null;
  }

  /// The release notes' "What's new" list as plain text (the whole notes
  /// when there is no such section), without markdown marks.
  static String plainNotes(String body) {
    final lines = body.split('\n');
    final start = lines.indexWhere(
      (l) => RegExp(r"^#+\s*what'?s new", caseSensitive: false).hasMatch(l),
    );
    final section = <String>[];
    for (var i = start + 1; i < lines.length; i++) {
      if (start >= 0 && lines[i].startsWith('#')) break;
      section.add(lines[i]);
    }
    final text = (start >= 0 ? section : lines)
        .map(
          (l) => l
              .replaceAll(RegExp('<!--.*?-->'), '')
              .replaceAllMapped(RegExp(r'\[([^\]]+)\]\([^)]*\)'), (m) => m[1]!)
              .replaceAll(RegExp(r'^#+\s*'), '')
              .replaceAll(RegExp(r'^\s*[-*]\s+'), '• ')
              .replaceAll(RegExp(r'\*\*|__|`|^>\s?'), '')
              .trimRight(),
        )
        .join('\n')
        .replaceAll(RegExp(r'\n{3,}'), '\n\n')
        .trim();
    return text.length > 600 ? '${text.substring(0, 600)}…' : text;
  }

  /// Downloads [update]'s APK to [file], reporting progress 0..1. The file
  /// must end up exactly the announced size, or it is deleted.
  Future<File> download(
    AppUpdate update,
    File file, {
    void Function(double progress)? onProgress,
  }) async {
    final client = _client()..connectionTimeout = const Duration(seconds: 15);
    final sink = file.openWrite();
    var received = 0;
    try {
      final req = await client.getUrl(update.apkUrl);
      req.headers.set(HttpHeaders.userAgentHeader, 'Rivero-app');
      final res = await req.close();
      if (res.statusCode != 200) {
        throw UpdateException('Download failed (${res.statusCode})');
      }
      await for (final chunk in res) {
        received += chunk.length;
        if (received > update.apkSize) {
          throw const UpdateException('The download is larger than expected');
        }
        sink.add(chunk);
        onProgress?.call(received / update.apkSize);
      }
      await sink.close();
      if (received != update.apkSize) {
        throw const UpdateException('The download was cut short');
      }
      return file;
    } on Object {
      await sink.close().catchError((_) {});
      if (file.existsSync()) file.deleteSync();
      rethrow;
    } finally {
      client.close();
    }
  }
}

/// Why checking or downloading failed, in plain words.
class UpdateException implements Exception {
  const UpdateException(this.message);
  final String message;

  @override
  String toString() => message;
}
