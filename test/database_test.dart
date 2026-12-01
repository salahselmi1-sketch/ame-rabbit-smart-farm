// Integration tests on a real SQLite database (sqflite_common_ffi):
// schema creation, scientific seed data, audit trail, persistence after
// closing, backup/restore, the incident workflow and the SQL used by the
// dashboard, fact collection and alert scanner.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:ame_rabbit_smart_farm/app.dart' show DashboardData;
import 'package:ame_rabbit_smart_farm/core/db.dart';
import 'package:ame_rabbit_smart_farm/core/repo.dart';
import 'package:ame_rabbit_smart_farm/data/seed_rules.dart';
import 'package:ame_rabbit_smart_farm/services/backup.dart';
import 'package:ame_rabbit_smart_farm/services/facts.dart';
import 'package:ame_rabbit_smart_farm/services/incidents.dart';
import 'package:ame_rabbit_smart_farm/services/sensor_ingest.dart';
import 'package:ame_rabbit_smart_farm/services/sync_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late int farmId;

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    await databaseFactory.deleteDatabase(await AppDb.instance.path());
    await AppDb.instance.open();
    farmId = await Repo.i.insert('farms', {'name': 'Test farm', 'currency': 'ILS', 'created_at': DateTime.now().toIso8601String()});
  });

  tearDownAll(() async => AppDb.instance.close());

  test('schema and scientific seed data are created', () async {
    expect(await Repo.i.count('breeds'), greaterThanOrEqualTo(9));
    expect(await Repo.i.count('diseases'), greaterThanOrEqualTo(20));
    expect(await Repo.i.count('rules'), seedRules.length);
    expect(await Repo.i.count('ingredients'), greaterThan(0));
    expect(await Repo.i.count('env_thresholds'), greaterThan(0));
    // every seeded breed / disease carries a source reference
    expect(await Repo.i.count('breeds', where: "source IS NULL OR source = ''"), 0);
    expect(await Repo.i.count('diseases', where: "refs IS NULL OR refs = ''"), 0);
    // no AI model is claimed to exist
    expect(await Repo.i.count('ai_models', where: "status = 'validated'"), 0);
  });

  test('all stored rules load into the inference engine', () async {
    final rules = await FactsService.loadRules();
    expect(rules.length, seedRules.length);
  });

  test('writes are audited and survive closing the database', () async {
    final before = await Repo.i.count('audit_log');
    final id = await Repo.i.insert('rabbits', {
      'farm_id': farmId,
      'tag': 'D-001',
      'sex': 'F',
      'birth_date': '2025-06-01',
      'status': 'present',
      'production_status': 'breeding',
    });
    await Repo.i.update('rabbits', id, {'notes': 'calm'});
    expect(await Repo.i.count('audit_log'), before + 2);
    await AppDb.instance.close();
    await AppDb.instance.open();
    final r = await Repo.i.get('rabbits', id);
    expect(r?['tag'], 'D-001');
    expect(r?['notes'], 'calm');
  });

  test('backup snapshot restores every row', () async {
    final snap = await BackupService.snapshot();
    final rabbits = await Repo.i.count('rabbits');
    await Repo.i.raw('DELETE FROM rabbits');
    expect(await Repo.i.count('rabbits'), 0);
    final rows = await BackupService.restoreMap(snap);
    expect(rows, greaterThan(0));
    expect(await Repo.i.count('rabbits'), rabbits);
    expect(() => BackupService.restoreMap({'format': 'other'}), throwsFormatException);
  });

  test('incident workflow: "continue" never marks a problem solved', () async {
    final id = (await IncidentService.raise(
      farmId: farmId,
      dedupeKey: 'manual:test',
      source: 'manual',
      category: 'test',
      title: 'Broken drinker',
      severity: 'high',
    ))!;
    // duplicate while open is suppressed
    expect(
        await IncidentService.raise(farmId: farmId, dedupeKey: 'manual:test', source: 'manual', category: 'test', title: 'x'),
        isNull);
    await IncidentService.markCorrected(id, 'replaced nipple');
    // manual incidents need explicit user verification
    expect(await IncidentService.recheck(id), isFalse);
    expect((await Repo.i.get('incidents', id))!['status'], 'open');
    await IncidentService.continueWithOverride(id, 'vet visiting tomorrow');
    final inc = await Repo.i.get('incidents', id);
    expect(inc!['status'], 'overridden');
    expect(inc['override_reason'], 'vet visiting tomorrow');
    final ev = await Repo.i.query('incident_events', where: 'incident_id = ?', args: [id]);
    expect(ev.map((e) => e['action']), containsAll(['detected', 'corrected', 'recheck_needs_user_verification', 'continued_override']));
  });

  test('high temperature reading raises an environment incident that re-checks automatically', () async {
    await Repo.i.insert('env_readings', {
      'farm_id': farmId,
      'ts': DateTime.now().toIso8601String(),
      'param': 'temp_c',
      'value': 33.0,
      'unit': '°C',
      'source': 'manual',
    });
    await AlertScanner.scan(farmId);
    final inc = await Repo.i.query('incidents', where: "dedupe_key = 'env:temp_c'");
    expect(inc, isNotEmpty);
    // still hot -> re-check must fail
    expect(await IncidentService.recheck(inc.first['id'] as int), isFalse);
  });

  test('dashboard and fact collection SQL run on real data', () async {
    final d = await DashboardData.load(farmId);
    expect(d.total, greaterThanOrEqualTo(1));
    final facts = await FactsService.collect(farmId);
    expect(facts['temp_c'], 33.0);
  });

  test('external sensor payloads are stored with source and throttled', () async {
    final ing = SensorIngest('ble');
    final n1 = await ing.ingest('{"location":"hall-2","temp_c":21.5,"humidity_pct":64}', farmId);
    final n2 = await ing.ingest('{"location":"hall-2","temp_c":21.7}', farmId); // within throttle window
    expect(n1, 2);
    expect(n2, 0);
    final rows = await Repo.i.query('env_readings', where: "source = 'ble' AND location = 'hall-2'");
    expect(rows.length, 2);
    expect(await ing.ingest('garbage', farmId), 0);
  });

  test('v2 migration tables exist', () async {
    for (final t in ['prices', 'customers', 'sales', 'checklists', 'sync_imports']) {
      expect(await Repo.i.count(t), greaterThanOrEqualTo(0), reason: t);
    }
  });

  test('field package: export, re-import by tag, no double import', () async {
    await SyncService.resetAfterRestore();
    final rid = (await Repo.i.query('rabbits', where: "tag = 'D-001'")).first['id'] as int;
    final wid = await Repo.i.insert('weights', {'rabbit_id': rid, 'date': '2026-12-01', 'weight_kg': 4.2});
    await Repo.i.update('rabbits', rid, {'status': 'sick'});
    final pkg = (await SyncService.buildPackage(userName: 'worker'))!;
    final entries = pkg['entries'] as List;
    expect(entries.any((e) => e['op'] == 'insert' && e['table'] == 'weights' && e['data']['rabbit_id_tag'] == 'D-001'), isTrue);
    expect(entries.any((e) => e['op'] == 'update_rabbit' && e['tag'] == 'D-001'), isTrue);
    await SyncService.markSent(pkg);
    // simulate the owner device not having these changes yet
    await Repo.i.delete('weights', wid);
    await Repo.i.update('rabbits', rid, {'status': 'present'});
    final res = await SyncService.importPackage(jsonDecode(jsonEncode(pkg)), farmId);
    expect(res.duplicate, isFalse);
    expect(res.applied, greaterThanOrEqualTo(2));
    expect(await Repo.i.count('weights', where: 'rabbit_id = ? AND weight_kg = 4.2', args: [rid]), 1);
    expect((await Repo.i.get('rabbits', rid))!['status'], 'sick');
    final again = await SyncService.importPackage(jsonDecode(jsonEncode(pkg)), farmId);
    expect(again.duplicate, isTrue);
    expect(await Repo.i.count('weights', where: 'rabbit_id = ? AND weight_kg = 4.2', args: [rid]), 1);
    expect(() => SyncService.importPackage({'format': 'x'}, farmId), throwsFormatException);
  });

  test('outbreak cluster in a section raises a biosecurity incident', () async {
    final today = DateTime.now().toIso8601String().split('T').first;
    for (final code in ['Z1', 'Z2', 'Z3']) {
      final cid = await Repo.i.insert('cages', {'farm_id': farmId, 'code': code, 'section': 'Z'});
      await Repo.i.insert('health_cases', {'farm_id': farmId, 'cage_id': cid, 'date': today, 'facts_json': '{}'});
    }
    await AlertScanner.scan(farmId);
    expect(await Repo.i.count('incidents', where: "dedupe_key = 'cluster:Z'"), 1);
  });
}
