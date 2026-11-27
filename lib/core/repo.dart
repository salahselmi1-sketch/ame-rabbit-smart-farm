import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import 'db.dart';

typedef DbRow = Map<String, Object?>;

/// Generic data access with a permanent audit trail for every insert,
/// update and delete.
class Repo {
  Repo._();
  static final Repo i = Repo._();

  String currentUser = 'system';
  Database get _db => AppDb.instance.db;

  String _now() => DateTime.now().toIso8601String();

  Future<void> _audit(String action, String table, int? id, DbRow? before, DbRow? after) async {
    await _db.insert('audit_log', {
      'ts': _now(),
      'user': currentUser,
      'action': action,
      'table_name': table,
      'record_id': id,
      'before_json': before == null ? null : jsonEncode(before),
      'after_json': after == null ? null : jsonEncode(after),
    });
  }

  Future<int> insert(String table, DbRow values, {bool audit = true}) async {
    final v = Map<String, Object?>.from(values)..remove('id');
    final id = await _db.insert(table, v);
    if (audit) await _audit('insert', table, id, null, v);
    return id;
  }

  Future<void> update(String table, int id, DbRow values, {bool audit = true}) async {
    final v = Map<String, Object?>.from(values)..remove('id');
    DbRow? before;
    if (audit) before = await get(table, id);
    await _db.update(table, v, where: 'id = ?', whereArgs: [id]);
    if (audit) await _audit('update', table, id, before, v);
  }

  Future<int> save(String table, DbRow values) async {
    final id = values['id'] as int?;
    if (id == null) return insert(table, values);
    await update(table, id, values);
    return id;
  }

  Future<void> delete(String table, int id) async {
    final before = await get(table, id);
    await _db.delete(table, where: 'id = ?', whereArgs: [id]);
    await _audit('delete', table, id, before, null);
  }

  Future<DbRow?> get(String table, int id) async {
    final r = await _db.query(table, where: 'id = ?', whereArgs: [id], limit: 1);
    return r.isEmpty ? null : r.first;
  }

  Future<List<DbRow>> query(String table,
      {String? where, List<Object?>? args, String? orderBy, int? limit}) {
    return _db.query(table, where: where, whereArgs: args, orderBy: orderBy, limit: limit);
  }

  Future<List<DbRow>> raw(String sql, [List<Object?>? args]) => _db.rawQuery(sql, args);

  Future<int> count(String table, {String? where, List<Object?>? args}) async {
    final r = await _db.rawQuery(
        'SELECT COUNT(*) AS c FROM $table${where == null ? '' : ' WHERE $where'}', args);
    return (r.first['c'] as int?) ?? 0;
  }

  Future<double> sum(String table, String col, {String? where, List<Object?>? args}) async {
    final r = await _db.rawQuery(
        'SELECT COALESCE(SUM($col),0) AS s FROM $table${where == null ? '' : ' WHERE $where'}', args);
    return ((r.first['s'] as num?) ?? 0).toDouble();
  }

  Future<String?> setting(String key) async {
    final r = await _db.query('settings', where: 'key = ?', whereArgs: [key]);
    return r.isEmpty ? null : r.first['value'] as String?;
  }

  Future<Map<String, String>> settingsWithPrefix(String prefix) async {
    final r = await _db.query('settings', where: 'key LIKE ?', whereArgs: ['$prefix%']);
    return {for (final x in r) x['key'] as String: (x['value'] as String?) ?? ''};
  }

  Future<void> setSetting(String key, String? value) async {
    final before = await setting(key);
    await _db.insert('settings', {'key': key, 'value': value},
        conflictAlgorithm: ConflictAlgorithm.replace);
    if (before != value) {
      await _audit('setting', 'settings', null, {'key': key, 'value': before}, {'key': key, 'value': value});
    }
  }

  Future<void> logError(String source, Object error, [StackTrace? st]) async {
    try {
      await _db.insert('error_log', {
        'ts': _now(),
        'source': source,
        'message': error.toString(),
        'stack': st?.toString(),
      });
    } catch (_) {
      // database not available — nothing else we can do
    }
  }

  // ---------- helpers
  static double? d(Object? v) => v == null ? null : (v as num).toDouble();
  static int? n(Object? v) => v == null ? null : (v as num).toInt();
  static DateTime? dt(Object? v) => v == null || (v as String).isEmpty ? null : DateTime.tryParse(v);
  static String? iso(DateTime? d) => d?.toIso8601String();
  static String? dayIso(DateTime? d) =>
      d == null ? null : '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
}
