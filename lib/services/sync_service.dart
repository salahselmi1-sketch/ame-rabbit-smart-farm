import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/db.dart';
import '../core/repo.dart';
import '../core/security.dart';

/// Field-data synchronisation between devices of the same farm.
///
/// Model: the OWNER device is the master of the herd. A worker device starts
/// from the owner's backup, records field events, and sends them as a "field
/// package" (file via WhatsApp/Bluetooth/e-mail, or via the optional server).
/// The owner imports each package once; rabbits and cages are matched by
/// TAG and CAGE CODE, never by local id, so packages are safe to apply even
/// when ids differ. Every import is audited and recorded in sync_imports.
class SyncService {
  static const format = 'ame-field-sync-1';

  /// Event tables copied as new rows.
  static const insertTables = ['weights', 'feed_logs', 'water_logs', 'env_readings', 'health_cases', 'kindlings', 'treatments'];

  /// Rabbit fields a field device may change.
  static const rabbitFields = ['status', 'health_status', 'production_status', 'cage_id', 'exit_date', 'exit_reason'];

  static Future<String> deviceId() async {
    var id = await Repo.i.setting('sync.device_id');
    if (id == null || id.isEmpty) {
      final r = Random.secure();
      id = List.generate(8, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
      await Repo.i.setSetting('sync.device_id', id);
    }
    return id;
  }

  static Future<Map<int, String>> _tags() async =>
      {for (final r in await Repo.i.query('rabbits')) r['id'] as int: '${r['tag']}'};
  static Future<Map<int, String>> _cageCodes() async =>
      {for (final c in await Repo.i.query('cages')) c['id'] as int: '${c['code']}'};

  /// Collects audited field events since the last package. Returns null when
  /// there is nothing new.
  static Future<Map<String, dynamic>?> buildPackage({required String userName}) async {
    final last = int.tryParse(await Repo.i.setting('sync.last_audit_id') ?? '') ?? 0;
    final rows = await Repo.i.query('audit_log', where: 'id > ? AND action IN (?, ?)', args: [last, 'insert', 'update'], orderBy: 'id');
    final tags = await _tags();
    final cages = await _cageCodes();
    final entries = <Map<String, dynamic>>[];
    var maxId = last;
    for (final a in rows) {
      maxId = a['id'] as int;
      final t = a['table_name'] as String?;
      final after = a['after_json'] == null ? null : jsonDecode(a['after_json'] as String);
      if (t == null || after is! Map) continue;
      final data = Map<String, dynamic>.from(after);
      if (a['action'] == 'insert' && insertTables.contains(t)) {
        // replace local ids by portable keys
        for (final k in ['rabbit_id', 'doe_id']) {
          if (data[k] != null) data['${k}_tag'] = tags[data[k]];
          data.remove(k);
        }
        if (data['cage_id'] != null) data['cage_code'] = cages[data['cage_id']];
        data.remove('cage_id');
        data.remove('farm_id');
        data.remove('mating_id');
        data.remove('product_id');
        data.remove('case_id');
        entries.add({'op': 'insert', 'table': t, 'data': data});
      } else if (a['action'] == 'update' && t == 'rabbits') {
        final tag = tags[a['record_id']];
        if (tag == null) continue;
        final ch = <String, dynamic>{for (final f in rabbitFields) if (data.containsKey(f)) f: data[f]};
        if (ch.containsKey('cage_id')) ch['cage_code'] = cages[ch.remove('cage_id')];
        if (ch.isNotEmpty) entries.add({'op': 'update_rabbit', 'tag': tag, 'data': ch});
      } else if (a['action'] == 'update' && t == 'reminders' && data['done'] == 1) {
        final r = await Repo.i.get('reminders', a['record_id'] as int);
        if (r != null) entries.add({'op': 'task_done', 'due': r['due'], 'title': r['title']});
      }
    }
    if (entries.isEmpty) {
      await Repo.i.setSetting('sync.last_audit_id', '$maxId');
      return null;
    }
    final dev = await deviceId();
    return {
      'format': format,
      'package_id': '$dev-${DateTime.now().millisecondsSinceEpoch}',
      'device': dev,
      'user': userName,
      'created': DateTime.now().toIso8601String(),
      'audit_to': maxId,
      'entries': entries,
    };
  }

  /// Call after the package was delivered (shared or uploaded).
  static Future<void> markSent(Map<String, dynamic> pkg) =>
      Repo.i.setSetting('sync.last_audit_id', '${pkg['audit_to']}');

  static Future<File> writePackage(Map<String, dynamic> pkg) async {
    final dir = await getTemporaryDirectory();
    final f = File(p.join(dir.path, 'ame_field_${pkg['package_id']}.json'));
    await f.writeAsString(jsonEncode(pkg));
    return f;
  }

  /// Applies a package on the owner device. Returns (applied, skipped, duplicate).
  static Future<({int applied, int skipped, bool duplicate})> importPackage(Object? pkg, int farmId) async {
    if (pkg is! Map || pkg['format'] != format || pkg['entries'] is! List || pkg['package_id'] is! String) {
      throw const FormatException('Not an AME field package');
    }
    final id = pkg['package_id'] as String;
    if (await Repo.i.count('sync_imports', where: 'package_id = ?', args: [id]) > 0) {
      return (applied: 0, skipped: 0, duplicate: true);
    }
    final byTag = <String, int>{
      for (final r in await Repo.i.query('rabbits', where: 'farm_id = ?', args: [farmId])) '${r['tag']}': r['id'] as int
    };
    final byCage = <String, int>{
      for (final c in await Repo.i.query('cages', where: 'farm_id = ?', args: [farmId])) '${c['code']}': c['id'] as int
    };
    var applied = 0, skipped = 0;
    final prevUser = Repo.i.currentUser;
    Repo.i.currentUser = 'sync:${pkg['user'] ?? pkg['device']}';
    try {
      await AppDb.instance.db.transaction((txn) async {
        for (final e in pkg['entries'] as List) {
          if (e is! Map) {
            skipped++;
            continue;
          }
          final op = e['op'];
          if (op == 'insert') {
            final t = '${e['table']}';
            if (!insertTables.contains(t) || e['data'] is! Map) {
              skipped++;
              continue;
            }
            final d = Map<String, Object?>.from(e['data'] as Map)..remove('id');
            var ok = true;
            for (final k in ['rabbit_id', 'doe_id']) {
              if (d.containsKey('${k}_tag')) {
                final tag = d.remove('${k}_tag');
                final rid = tag == null ? null : byTag['$tag'];
                if (tag != null && rid == null) ok = false;
                d[k] = rid;
              }
            }
            if (d.containsKey('cage_code')) d['cage_id'] = byCage['${d.remove('cage_code')}'];
            if (!ok) {
              skipped++;
              continue;
            }
            if (const ['feed_logs', 'water_logs', 'env_readings', 'health_cases'].contains(t)) d['farm_id'] = farmId;
            await txn.insert(t, d);
            applied++;
          } else if (op == 'update_rabbit') {
            final rid = byTag['${e['tag']}'];
            if (rid == null || e['data'] is! Map) {
              skipped++;
              continue;
            }
            final d = <String, Object?>{};
            (e['data'] as Map).forEach((k, v) {
              if (rabbitFields.contains(k)) d['$k'] = v;
            });
            if ((e['data'] as Map).containsKey('cage_code')) d['cage_id'] = byCage['${(e['data'] as Map)['cage_code']}'];
            if (d.isEmpty) {
              skipped++;
              continue;
            }
            await txn.update('rabbits', d, where: 'id = ?', whereArgs: [rid]);
            applied++;
          } else if (op == 'task_done') {
            final n = await txn.update('reminders', {'done': 1}, where: 'due = ? AND title = ? AND done = 0', whereArgs: [e['due'], e['title']]);
            n > 0 ? applied++ : skipped++;
          } else {
            skipped++;
          }
        }
        await txn.insert('sync_imports', {
          'package_id': id,
          'device': '${pkg['device'] ?? ''}',
          'ts': DateTime.now().toIso8601String(),
          'rows': applied,
          'skipped': skipped,
          'notes': 'user ${pkg['user'] ?? ''}, created ${pkg['created'] ?? ''}',
        });
        await txn.insert('audit_log', {
          'ts': DateTime.now().toIso8601String(),
          'user': Repo.i.currentUser,
          'action': 'sync_import',
          'table_name': '*',
          'after_json': jsonEncode({'package': id, 'applied': applied, 'skipped': skipped}),
        });
      });
    } finally {
      Repo.i.currentUser = prevUser;
    }
    return (applied: applied, skipped: skipped, duplicate: false);
  }

  /// A device restored from another device's backup must not re-send the
  /// history it received, and needs its own device id.
  static Future<void> resetAfterRestore() async {
    final m = await Repo.i.raw('SELECT MAX(id) m FROM audit_log');
    await Repo.i.setSetting('sync.device_id', null);
    await Repo.i.setSetting('sync.last_audit_id', '${(m.first['m'] as num?)?.toInt() ?? 0}');
    await deviceId();
  }

  // ------------------------------------------------ optional server relay
  static Future<String?> server() => Repo.i.setting('sync.server');

  static Future<void> upload(Map<String, dynamic> pkg) async {
    final s = await server();
    final tok = await Security.readSecret('sync.token');
    if (s == null || s.isEmpty || tok == null || tok.isEmpty) throw StateError('sync server not configured');
    final r = await http
        .post(Uri.parse('$s/sync/packages'),
            headers: {'content-type': 'application/json', 'authorization': 'Bearer $tok'}, body: jsonEncode(pkg))
        .timeout(const Duration(seconds: 30));
    if (r.statusCode != 200) throw Exception('HTTP ${r.statusCode}: ${r.body}');
  }

  /// Downloads packages not yet imported and applies them.
  static Future<({int packages, int applied, int skipped})> pull(int farmId) async {
    final s = await server();
    final tok = await Security.readSecret('sync.token');
    if (s == null || s.isEmpty || tok == null || tok.isEmpty) throw StateError('sync server not configured');
    final since = await Repo.i.setting('sync.pulled_until') ?? '';
    final r = await http
        .get(Uri.parse('$s/sync/packages?since=${Uri.encodeQueryComponent(since)}'), headers: {'authorization': 'Bearer $tok'})
        .timeout(const Duration(seconds: 30));
    if (r.statusCode != 200) throw Exception('HTTP ${r.statusCode}: ${r.body}');
    final j = jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>;
    var n = 0, a = 0, sk = 0;
    for (final pkg in (j['packages'] as List? ?? const [])) {
      final res = await importPackage(pkg, farmId);
      if (!res.duplicate) n++;
      a += res.applied;
      sk += res.skipped;
    }
    if (j['until'] is String) await Repo.i.setSetting('sync.pulled_until', j['until'] as String);
    return (packages: n, applied: a, skipped: sk);
  }
}
