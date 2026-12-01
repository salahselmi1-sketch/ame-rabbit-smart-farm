import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/crypto_box.dart';
import '../core/db.dart';
import '../core/repo.dart';
import '../core/security.dart';
import 'sync_service.dart';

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
  static Future<int> restoreJson(File f, {String? password}) async {
    final bytes = await f.readAsBytes();
    final plain = CryptoBox.isEncrypted(bytes)
        ? (password == null ? throw StateError('password_required') : CryptoBox.decrypt(bytes, password))
        : bytes;
    return restoreMap(jsonDecode(utf8.decode(plain)), label: p.basename(f.path));
  }

  static Future<bool> isEncryptedFile(File f) async {
    final raf = await f.open();
    try {
      return CryptoBox.isEncrypted(await raf.read(16));
    } finally {
      await raf.close();
    }
  }

  /// Password-encrypted backup (.amebak, AES-256-GCM).
  static Future<File> exportEncrypted(String password, {Directory? dir}) async {
    final data = CryptoBox.encrypt(utf8.encode(jsonEncode(await snapshot())), password);
    final d = dir ?? await getApplicationDocumentsDirectory();
    await d.create(recursive: true);
    final stamp = DateTime.now().toIso8601String().replaceAll(':', '-').split('.').first;
    final f = File(p.join(d.path, 'ame_backup_$stamp.amebak'));
    await f.writeAsBytes(data);
    return f;
  }

  /// Weekly automatic encrypted backup (called by the background monitor).
  /// Keeps the newest [keep] files in the app's external files folder
  /// (Android/data/<app>/files/backups) and, if a farm server is configured,
  /// uploads a copy. Returns the file written, or null when not due/disabled.
  static Future<File?> autoBackupIfDue({int keep = 4, int everyDays = 7}) async {
    if (await Repo.i.setting('backup.auto') != '1') return null;
    final last = DateTime.tryParse(await Repo.i.setting('backup.auto_last') ?? '');
    if (last != null && DateTime.now().difference(last).inDays < everyDays) return null;
    final pw = await Security.readSecret('backup.password');
    if (pw == null || pw.isEmpty) return null;
    final base = await getExternalStorageDirectory() ?? await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(base.path, 'backups'));
    final f = await exportEncrypted(pw, dir: dir);
    final files = dir.listSync().whereType<File>().where((e) => e.path.endsWith('.amebak')).toList()
      ..sort((a, b) => b.path.compareTo(a.path));
    for (final old in files.skip(keep)) {
      await old.delete();
    }
    await Repo.i.setSetting('backup.auto_last', DateTime.now().toIso8601String());
    final server = await Repo.i.setting('sync.server');
    final tok = await Security.readSecret('sync.token');
    if (server != null && server.isNotEmpty && tok != null && tok.isNotEmpty) {
      try {
        final r = await http
            .post(Uri.parse('$server/backup/upload'),
                headers: {'authorization': 'Bearer $tok', 'content-type': 'application/octet-stream', 'x-file-name': p.basename(f.path)},
                body: await f.readAsBytes())
            .timeout(const Duration(seconds: 60));
        if (r.statusCode != 200) throw Exception('HTTP ${r.statusCode}');
      } catch (e, st) {
        await Repo.i.logError('backup.upload', e, st);
      }
    }
    return f;
  }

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
    await SyncService.resetAfterRestore();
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
