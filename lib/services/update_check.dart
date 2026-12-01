import 'dart:convert';

import 'package:http/http.dart' as http;

import '../core/app_info.dart';
import '../core/repo.dart';

/// Compares dotted versions ("v1.2.0" == "1.2"). Returns <0, 0 or >0.
int compareVersions(String a, String b) {
  List<int> parse(String v) => v
      .trim()
      .replaceFirst(RegExp(r'^[vV]'), '')
      .split(RegExp(r'[.+\-]'))
      .take(3)
      .map((p) => int.tryParse(p) ?? 0)
      .toList();
  final x = parse(a), y = parse(b);
  for (var i = 0; i < 3; i++) {
    final xi = i < x.length ? x[i] : 0, yi = i < y.length ? y[i] : 0;
    if (xi != yi) return xi.compareTo(yi);
  }
  return 0;
}

class UpdateInfo {
  final String latest;
  final bool newer;
  final String? url;
  final String notes;
  const UpdateInfo(this.latest, this.newer, this.url, this.notes);
}

/// Manual update check against the owner's own GitHub releases
/// (setting `update.repo` = "owner/repository"). Runs only when the owner
/// presses the button; nothing is downloaded or installed automatically —
/// the owner opens the release page and installs the APK signed with the
/// same key, so the data is kept.
class UpdateCheck {
  static Future<UpdateInfo> check(String repo) async {
    if (!RegExp(r'^[\w.-]+/[\w.-]+$').hasMatch(repo)) {
      throw const FormatException('owner/repository');
    }
    final r = await http
        .get(Uri.https('api.github.com', '/repos/$repo/releases/latest'),
            headers: {'accept': 'application/vnd.github+json'})
        .timeout(const Duration(seconds: 20));
    if (r.statusCode == 404) throw StateError('no_release');
    if (r.statusCode != 200) throw StateError('http_${r.statusCode}');
    final j = jsonDecode(r.body) as Map<String, dynamic>;
    final tag = (j['tag_name'] as String?) ?? '';
    String? apk;
    for (final a in (j['assets'] as List? ?? const [])) {
      final n = '${(a as Map)['name']}';
      if (n.endsWith('.apk')) apk = a['browser_download_url'] as String?;
    }
    await Repo.i.setSetting('update.last_check', DateTime.now().toIso8601String());
    return UpdateInfo(tag, compareVersions(tag, AppInfo.version) > 0, apk ?? j['html_url'] as String?,
        (j['body'] as String?) ?? '');
  }
}
