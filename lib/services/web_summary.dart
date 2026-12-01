import 'dart:convert';

import 'package:http/http.dart' as http;

import '../app.dart' show DashboardData;
import '../core/app_info.dart';
import '../core/repo.dart';
import '../core/security.dart';

/// Publishes a compact, aggregated farm summary (counts, environment, open
/// alerts, today's tasks — no customer or financial detail beyond totals) to
/// the owner's own farm server, which renders it as a web dashboard at
/// /dashboard. Opt-in: setting 'web.publish' = '1'.
class WebSummary {
  static Future<Map<String, dynamic>> build() async {
    final farms = <Map<String, dynamic>>[];
    final today = Repo.dayIso(DateTime.now());
    for (final f in await Repo.i.query('farms', orderBy: 'id')) {
      final id = f['id'] as int;
      final d = await DashboardData.load(id);
      final inc = await Repo.i.query('incidents',
          where: "farm_id = ? AND status IN ('open','corrected','rechecking')", args: [id], orderBy: 'id DESC', limit: 20);
      farms.add({
        'name': f['name'],
        'currency': f['currency'],
        'rabbits': d.total,
        'does': d.does,
        'bucks': d.bucks,
        'pregnant': d.pregnant,
        'lactating': d.lactating,
        'kits': d.kits,
        'fattening': d.fattening,
        'sick': d.sick,
        'isolated': d.isolated,
        'kindlings_7d': d.expectedKindlings7d,
        'urgent_alerts': d.urgent,
        'feed_7d_kg': d.feed7dKg,
        'temp_c': d.temp,
        'humidity_pct': d.humidity,
        'nh3_ppm': d.nh3,
        'income_month': d.income,
        'expense_month': d.expense,
        'alerts': [for (final i in inc) {'title': i['title'], 'severity': i['severity'], 'ts': i['ts']}],
      });
    }
    final tasks = await Repo.i.query('reminders', where: 'done = 0 AND due <= ?', args: [today], orderBy: 'due', limit: 30);
    return {
      'app': AppInfo.name,
      'version': AppInfo.version,
      'generated_at': DateTime.now().toIso8601String(),
      'farms': farms,
      'tasks_due': [for (final t in tasks) {'due': t['due'], 'title': t['title']}],
    };
  }

  static Future<bool> enabled() async => await Repo.i.setting('web.publish') == '1';

  static Future<void> publish() async {
    final s = await Repo.i.setting('sync.server');
    final tok = await Security.readSecret('sync.token');
    if (s == null || s.isEmpty || tok == null || tok.isEmpty) throw StateError('farm server not configured');
    final r = await http
        .post(Uri.parse('$s/dashboard/summary'),
            headers: {'content-type': 'application/json', 'authorization': 'Bearer $tok'}, body: jsonEncode(await build()))
        .timeout(const Duration(seconds: 30));
    if (r.statusCode != 200) throw Exception('HTTP ${r.statusCode}: ${r.body}');
    await Repo.i.setSetting('web.last_publish', DateTime.now().toIso8601String());
  }
}
