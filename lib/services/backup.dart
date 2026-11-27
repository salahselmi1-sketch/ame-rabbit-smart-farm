import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/db.dart';
import '../core/repo.dart';

/// Full JSON backup/restore of every table + raw DB copy.
class BackupService {
  static const format = 'ame-rabbit-smart-farm-backup';

  /// In-memory snapshot of every table (also used by tests).
  static Future<Map<String, Object?>> snapshot() async {
    final tables = <String, Object?>{};
    for (final t in AppDb.tables) {
      tables[t] = await AppDb.instance.db.query(t);
    }
    return {
      'format': format,
      'schema_version': AppDb.version,
      'exported_at': DateTime.now().toIso8601String(),
      'tables': tables,
    };
  }

  static Future<File> exportJson() async {
    final out = await snapshot();
    final dir = await getApplicationDocumentsDirectory();
    final stamp = DateTime.now().toIso8601String().replaceAll(':', '-').split('.').first;
    final f = File(p.join(dir.path, 'ame_backup_$stamp.json'));
    await f.writeAsString(jsonEncode(out));
    await Repo.i.insert('audit_log', {
      'ts': DateTime.now().toIso8601String(),
      'user': Repo.i.currentUser,
      'action': 'backup_export',
      'table_name': '*',
      'after_json': f.path,
    }, audit: false);
    return f;
  }

  static Future<File> copyDatabaseFile() async {
    final src = File(await AppDb.instance.path());
    final dir = await getApplicationDocumentsDirectory();
    return src.copy(p.join(dir.path, 'ame_db_copy_${DateTime.now().millisecondsSinceEpoch}.db'));
  }

  /// Replaces ALL data with the backup content inside one transaction.
  /// Throws FormatException if the file is not a valid backup.
  static Future<int> restoreJson(File f) async =>
      restoreMap(jsonDecode(await f.readAsString()), label: p.basename(f.path));

  /// Replaces ALL data with [data] inside one transaction.
  /// Throws FormatException if it is not a valid backup.
  static Future<int> restoreMap(Object? data, {String label = 'backup'}) async {
    if (data is! Map || data['format'] != format || data['tables'] is! Map) {
      throw const FormatException('Not an AME Rabbit Smart Farm backup');
    }
    final tables = Map<String, dynamic>.from(data['tables'] as Map);
    var rows = 0;
    await AppDb.instance.db.transaction((txn) async {
      for (final t in AppDb.tables.reversed) {
        await txn.delete(t);
      }
      for (final t in AppDb.tables) {
        final list = tables[t];
        if (list is! List) continue;
        for (final r in list) {
          await txn.insert(t, Map<String, Object?>.from(r as Map));
          rows++;
        }
      }
      await txn.insert('audit_log', {
        'ts': DateTime.now().toIso8601String(),
        'user': Repo.i.currentUser,
        'action': 'backup_restore',
        'table_name': '*',
        'after_json': '$rows rows from $label',
      });
    });
    return rows;
  }

  /// Deletes operational data but keeps users, settings and reference tables.
  static Future<void> wipeFarmData() async {
    const keep = {'users', 'settings', 'breeds', 'diseases', 'requirement_profiles', 'ingredients',
      'env_thresholds', 'rules', 'ai_models', 'farms', 'audit_log'};
    await AppDb.instance.db.transaction((txn) async {
      for (final t in AppDb.tables) {
        if (!keep.contains(t)) await txn.delete(t);
      }
      await txn.insert('audit_log', {
        'ts': DateTime.now().toIso8601String(),
        'user': Repo.i.currentUser,
        'action': 'wipe_farm_data',
        'table_name': '*',
      });
    });
  }
}
