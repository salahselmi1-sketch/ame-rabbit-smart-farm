import 'dart:convert';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../data/seed_breeds.dart';
import '../data/seed_diseases.dart';
import '../data/seed_reference.dart';
import '../data/seed_rules.dart';

/// Local SQLite database (works fully offline).
class AppDb {
  AppDb._();
  static final AppDb instance = AppDb._();
  static const int version = 2;
  static const String fileName = 'ame_rabbit_smart_farm.db';

  Database? _db;
  Database get db {
    final d = _db;
    if (d == null) throw StateError('Database not opened');
    return d;
  }

  Future<String> path() async => p.join(await getDatabasesPath(), fileName);

  Future<void> open() async {
    _db = await openDatabase(
      await path(),
      version: version,
      onConfigure: (d) async => d.execute('PRAGMA foreign_keys = ON'),
      onCreate: (d, v) async {
        final batch = d.batch();
        for (final s in schema) {
          batch.execute(s);
        }
        for (var v = 2; v <= version; v++) {
          for (final m in migrations[v] ?? const <String>[]) {
            batch.execute(m);
          }
        }
        await batch.commit(noResult: true);
        await _seed(d);
      },
      onUpgrade: (d, oldV, newV) async {
        for (var v = oldV + 1; v <= newV; v++) {
          for (final m in migrations[v] ?? const <String>[]) {
            await d.execute(m);
          }
        }
      },
    );
  }

  Future<void> close() async {
    await _db?.close();
    _db = null;
  }

  static const List<String> tables = [
    'farms', 'settings', 'users', 'audit_log', 'error_log', 'breeds', 'cages',
    'rabbits', 'weights', 'matings', 'kindlings', 'feed_logs', 'water_logs',
    'ingredients', 'requirement_profiles', 'formulas', 'env_readings',
    'env_thresholds', 'diseases', 'health_cases', 'treatments', 'products',
    'vaccine_schedules', 'vaccinations', 'incidents', 'incident_events',
    'transactions', 'inventory_items', 'inventory_moves', 'contacts',
    'audio_clips', 'media', 'rules', 'reminders', 'layout_items', 'ai_models',
    'equipment',
    // v2
    'prices', 'customers', 'sales', 'checklists', 'sync_imports',
  ];

  /// Schema changes after v1. New installs run them after [schema];
  /// existing installs run only the missing ones (onUpgrade).
  static const Map<int, List<String>> migrations = {
    2: [
      '''CREATE TABLE prices(id INTEGER PRIMARY KEY AUTOINCREMENT, farm_id INTEGER, date TEXT NOT NULL,
        kind TEXT NOT NULL, item TEXT NOT NULL, ref_id INTEGER, price REAL NOT NULL, unit TEXT, currency TEXT,
        source TEXT, notes TEXT)''',
      'CREATE INDEX idx_prices ON prices(farm_id, kind, item, date)',
      '''CREATE TABLE customers(id INTEGER PRIMARY KEY AUTOINCREMENT, farm_id INTEGER, name TEXT NOT NULL,
        phone TEXT, address TEXT, kind TEXT, notes TEXT)''',
      '''CREATE TABLE sales(id INTEGER PRIMARY KEY AUTOINCREMENT, farm_id INTEGER, date TEXT NOT NULL,
        customer_id INTEGER, status TEXT DEFAULT 'delivered', delivery_date TEXT, head INTEGER DEFAULT 0,
        kg REAL DEFAULT 0, price_per_kg REAL, total REAL NOT NULL, paid REAL DEFAULT 0, due_date TEXT,
        currency TEXT, rabbit_ids TEXT, transaction_id INTEGER, invoice_no TEXT, notes TEXT)''',
      '''CREATE TABLE checklists(id INTEGER PRIMARY KEY AUTOINCREMENT, farm_id INTEGER, template TEXT NOT NULL,
        date TEXT NOT NULL, subject TEXT, items_json TEXT, done_by TEXT, complete INTEGER DEFAULT 0, notes TEXT)''',
      '''CREATE TABLE sync_imports(id INTEGER PRIMARY KEY AUTOINCREMENT, package_id TEXT UNIQUE, device TEXT,
        ts TEXT, rows INTEGER, skipped INTEGER, notes TEXT)''',
    ],
  };

  static const List<String> schema = [
    '''CREATE TABLE farms(id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL,
      location TEXT, currency TEXT DEFAULT 'ILS', notes TEXT, created_at TEXT)''',
    'CREATE TABLE settings(key TEXT PRIMARY KEY, value TEXT)',
    '''CREATE TABLE users(id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL,
      role TEXT NOT NULL, pin_hash TEXT, salt TEXT, active INTEGER DEFAULT 1, created_at TEXT)''',
    '''CREATE TABLE audit_log(id INTEGER PRIMARY KEY AUTOINCREMENT, ts TEXT, user TEXT,
      action TEXT, table_name TEXT, record_id INTEGER, before_json TEXT, after_json TEXT)''',
    '''CREATE TABLE error_log(id INTEGER PRIMARY KEY AUTOINCREMENT, ts TEXT, source TEXT,
      message TEXT, stack TEXT)''',
    '''CREATE TABLE breeds(id INTEGER PRIMARY KEY AUTOINCREMENT, name_ar TEXT NOT NULL, name_en TEXT,
      origin TEXT, genetics TEXT, photo_path TEXT,
      birth_weight_g REAL, weaning_weight_kg REAL, weight_8w_kg REAL, weight_12w_kg REAL,
      adult_male_min_kg REAL, adult_male_max_kg REAL, adult_female_min_kg REAL, adult_female_max_kg REAL,
      maturity_months TEXT, breeding_age_months REAL, litter_size_avg REAL, growth_rate_g_day REAL,
      fcr REAL, feed_intake_g_day REAL, heat_tolerance TEXT, cold_tolerance TEXT,
      production_traits TEXT, strengths TEXT, weaknesses TEXT, common_diseases TEXT,
      economics TEXT, source TEXT, verified INTEGER DEFAULT 0, custom INTEGER DEFAULT 0, updated_at TEXT)''',
    '''CREATE TABLE cages(id INTEGER PRIMARY KEY AUTOINCREMENT, farm_id INTEGER, code TEXT NOT NULL,
      section TEXT, capacity INTEGER DEFAULT 1, length_cm REAL, width_cm REAL, notes TEXT)''',
    '''CREATE TABLE rabbits(id INTEGER PRIMARY KEY AUTOINCREMENT, farm_id INTEGER, tag TEXT NOT NULL,
      sex TEXT NOT NULL, breed_id INTEGER, birth_date TEXT, cage_id INTEGER, sire_id INTEGER, dam_id INTEGER,
      status TEXT DEFAULT 'present', health_status TEXT, production_status TEXT DEFAULT 'none',
      group_label TEXT, purchase_cost REAL, photo_path TEXT, notes TEXT, created_at TEXT,
      exit_date TEXT, exit_reason TEXT, sale_price REAL)''',
    'CREATE INDEX idx_rabbits_farm ON rabbits(farm_id, status)',
    '''CREATE TABLE weights(id INTEGER PRIMARY KEY AUTOINCREMENT, rabbit_id INTEGER NOT NULL,
      date TEXT NOT NULL, weight_kg REAL NOT NULL, note TEXT)''',
    'CREATE INDEX idx_weights_rabbit ON weights(rabbit_id, date)',
    '''CREATE TABLE matings(id INTEGER PRIMARY KEY AUTOINCREMENT, farm_id INTEGER, doe_id INTEGER NOT NULL,
      buck_id INTEGER, date TEXT NOT NULL, method TEXT DEFAULT 'natural', inbreeding_f REAL,
      palpation_date TEXT, palpation_result TEXT DEFAULT 'pending', nestbox_date TEXT,
      expected_kindling TEXT, status TEXT DEFAULT 'active', override_reason TEXT, notes TEXT)''',
    '''CREATE TABLE kindlings(id INTEGER PRIMARY KEY AUTOINCREMENT, mating_id INTEGER, doe_id INTEGER NOT NULL,
      date TEXT NOT NULL, born_alive INTEGER DEFAULT 0, born_dead INTEGER DEFAULT 0,
      fostered_in INTEGER DEFAULT 0, fostered_out INTEGER DEFAULT 0, died_pre_weaning INTEGER DEFAULT 0,
      weaned_count INTEGER, weaning_date TEXT, weaning_weight_total_kg REAL, birth_weight_total_kg REAL, notes TEXT)''',
    '''CREATE TABLE feed_logs(id INTEGER PRIMARY KEY AUTOINCREMENT, farm_id INTEGER, date TEXT NOT NULL,
      target TEXT, quantity_kg REAL NOT NULL, inventory_item_id INTEGER, cost REAL, head_count INTEGER, note TEXT)''',
    '''CREATE TABLE water_logs(id INTEGER PRIMARY KEY AUTOINCREMENT, farm_id INTEGER, date TEXT NOT NULL,
      liters REAL NOT NULL, note TEXT)''',
    '''CREATE TABLE ingredients(id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, price_per_kg REAL DEFAULT 0,
      cp REAL, de REAL, cf REAL, ndf REAL, adf REAL, fat REAL, moisture REAL, ca REAL, p REAL, lys REAL, metcys REAL,
      min_incl REAL DEFAULT 0, max_incl REAL DEFAULT 1, stock_kg REAL, source TEXT, verified INTEGER DEFAULT 0, updated_at TEXT)''',
    '''CREATE TABLE requirement_profiles(id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, category TEXT,
      cp_min REAL, cp_max REAL, de_min REAL, de_max REAL, cf_min REAL, cf_max REAL, ndf_min REAL, ndf_max REAL,
      adf_min REAL, adf_max REAL, fat_min REAL, fat_max REAL, ca_min REAL, ca_max REAL, p_min REAL, p_max REAL,
      lys_min REAL, metcys_min REAL, daily_intake_g REAL, source TEXT, updated_at TEXT)''',
    '''CREATE TABLE formulas(id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, profile_id INTEGER,
      created_at TEXT, cost_per_kg REAL, composition_json TEXT, nutrients_json TEXT, feasible INTEGER, notes TEXT)''',
    '''CREATE TABLE env_readings(id INTEGER PRIMARY KEY AUTOINCREMENT, farm_id INTEGER, ts TEXT NOT NULL,
      location TEXT, param TEXT NOT NULL, value REAL NOT NULL, unit TEXT, source TEXT DEFAULT 'manual')''',
    'CREATE INDEX idx_env ON env_readings(param, ts)',
    '''CREATE TABLE env_thresholds(id INTEGER PRIMARY KEY AUTOINCREMENT, param TEXT NOT NULL UNIQUE, unit TEXT,
      warn_min REAL, warn_max REAL, crit_min REAL, crit_max REAL, source TEXT, updated_at TEXT)''',
    '''CREATE TABLE diseases(id INTEGER PRIMARY KEY AUTOINCREMENT, name_ar TEXT NOT NULL, name_en TEXT, category TEXT,
      definition TEXT, causes TEXT, agent TEXT, transmission TEXT, symptoms TEXT, risk_factors TEXT,
      differential TEXT, tests TEXT, prevention TEXT, first_aid TEXT, urgent_vet TEXT, isolation TEXT,
      treatment_options TEXT, refs TEXT, photo_path TEXT, custom INTEGER DEFAULT 0, updated_at TEXT)''',
    '''CREATE TABLE health_cases(id INTEGER PRIMARY KEY AUTOINCREMENT, farm_id INTEGER, rabbit_id INTEGER, cage_id INTEGER,
      date TEXT NOT NULL, facts_json TEXT, suspected TEXT, diagnosis TEXT, confirmed_by_vet INTEGER DEFAULT 0,
      outcome TEXT, necropsy INTEGER DEFAULT 0, photo_path TEXT, notes TEXT)''',
    '''CREATE TABLE treatments(id INTEGER PRIMARY KEY AUTOINCREMENT, rabbit_id INTEGER, group_label TEXT, case_id INTEGER,
      product_id INTEGER, date_start TEXT NOT NULL, date_end TEXT, dose_text TEXT, prescribed_by TEXT,
      withdrawal_days INTEGER, withdrawal_end TEXT, notes TEXT)''',
    '''CREATE TABLE products(id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, type TEXT DEFAULT 'vaccine',
      target_diseases TEXT, manufacturer TEXT, batch TEXT, expiry TEXT, storage TEXT, withdrawal_days INTEGER,
      stock_qty REAL, unit TEXT, notes TEXT)''',
    '''CREATE TABLE vaccine_schedules(id INTEGER PRIMARY KEY AUTOINCREMENT, product_id INTEGER, name TEXT NOT NULL,
      first_dose_age_days INTEGER, booster_interval_days INTEGER, country TEXT, prescribed_by TEXT, notes TEXT)''',
    '''CREATE TABLE vaccinations(id INTEGER PRIMARY KEY AUTOINCREMENT, rabbit_id INTEGER, group_label TEXT,
      product_id INTEGER, date TEXT NOT NULL, batch TEXT, next_due TEXT, by_whom TEXT, notes TEXT)''',
    '''CREATE TABLE incidents(id INTEGER PRIMARY KEY AUTOINCREMENT, farm_id INTEGER, ts TEXT NOT NULL, dedupe_key TEXT,
      source TEXT, category TEXT, title TEXT NOT NULL, details TEXT, location TEXT, cage_id INTEGER, rabbit_id INTEGER,
      severity TEXT DEFAULT 'medium', evidence_path TEXT, evidence_json TEXT, probable_cause TEXT, actions TEXT,
      status TEXT DEFAULT 'open', resolved_ts TEXT, override_reason TEXT, user TEXT)''',
    'CREATE INDEX idx_incidents ON incidents(status, dedupe_key)',
    '''CREATE TABLE incident_events(id INTEGER PRIMARY KEY AUTOINCREMENT, incident_id INTEGER NOT NULL, ts TEXT,
      action TEXT, note TEXT, user TEXT)''',
    '''CREATE TABLE transactions(id INTEGER PRIMARY KEY AUTOINCREMENT, farm_id INTEGER, date TEXT NOT NULL,
      type TEXT NOT NULL, category TEXT, amount REAL NOT NULL, currency TEXT, description TEXT, counterparty TEXT,
      is_debt INTEGER DEFAULT 0, paid INTEGER DEFAULT 1, qty REAL, kg REAL)''',
    '''CREATE TABLE inventory_items(id INTEGER PRIMARY KEY AUTOINCREMENT, farm_id INTEGER, name TEXT NOT NULL,
      category TEXT, unit TEXT, qty REAL DEFAULT 0, min_qty REAL, expiry TEXT, cost_per_unit REAL, location TEXT, notes TEXT)''',
    '''CREATE TABLE inventory_moves(id INTEGER PRIMARY KEY AUTOINCREMENT, item_id INTEGER NOT NULL, date TEXT,
      qty_change REAL NOT NULL, reason TEXT)''',
    '''CREATE TABLE contacts(id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, category TEXT, phone TEXT,
      email TEXT, address TEXT, notes TEXT)''',
    '''CREATE TABLE audio_clips(id INTEGER PRIMARY KEY AUTOINCREMENT, ts TEXT, path TEXT, duration_s REAL,
      rms_db REAL, peak_db REAL, events_json TEXT, label TEXT, labeled_by TEXT, cage_id INTEGER, notes TEXT)''',
    '''CREATE TABLE media(id INTEGER PRIMARY KEY AUTOINCREMENT, ts TEXT, path TEXT, kind TEXT, rabbit_id INTEGER,
      quality_json TEXT, exam_json TEXT, notes TEXT)''',
    '''CREATE TABLE rules(id INTEGER PRIMARY KEY AUTOINCREMENT, code TEXT UNIQUE, name_ar TEXT, name_en TEXT,
      severity TEXT, body_json TEXT, enabled INTEGER DEFAULT 1, source TEXT, version INTEGER DEFAULT 1, updated_at TEXT)''',
    '''CREATE TABLE reminders(id INTEGER PRIMARY KEY AUTOINCREMENT, due TEXT NOT NULL, type TEXT, title TEXT,
      body TEXT, ref_table TEXT, ref_id INTEGER, notified INTEGER DEFAULT 0, done INTEGER DEFAULT 0)''',
    'CREATE INDEX idx_reminders ON reminders(done, due)',
    '''CREATE TABLE layout_items(id INTEGER PRIMARY KEY AUTOINCREMENT, farm_id INTEGER, kind TEXT, x REAL, y REAL,
      w REAL, h REAL, label TEXT)''',
    '''CREATE TABLE ai_models(id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT, task TEXT, format TEXT, path TEXT,
      version TEXT, validation TEXT, status TEXT DEFAULT 'not_validated', notes TEXT)''',
    '''CREATE TABLE equipment(id INTEGER PRIMARY KEY AUTOINCREMENT, farm_id INTEGER, name TEXT NOT NULL, watts REAL,
      hours_per_day REAL, qty INTEGER DEFAULT 1, night INTEGER DEFAULT 0, notes TEXT)''',
  ];

  Future<void> _seed(Database d) async {
    final now = DateTime.now().toIso8601String();
    final b = d.batch();
    for (final r in seedBreeds) {
      b.insert('breeds', {...r, 'updated_at': now});
    }
    for (final r in seedDiseases) {
      b.insert('diseases', {...r, 'updated_at': now});
    }
    for (final r in seedRequirementProfiles) {
      b.insert('requirement_profiles', {...r, 'updated_at': now});
    }
    for (final r in seedIngredients) {
      b.insert('ingredients', {...r, 'source': ingredientSource, 'verified': 0, 'price_per_kg': 0, 'updated_at': now});
    }
    for (final r in seedThresholds) {
      b.insert('env_thresholds', {...r, 'updated_at': now});
    }
    for (final r in seedRules) {
      b.insert('rules', {
        'code': r['code'],
        'name_ar': r['name_ar'],
        'name_en': r['name_en'],
        'severity': r['severity'],
        'source': r['source'],
        'body_json': jsonEncode(r['body']),
        'enabled': 1,
        'version': 1,
        'updated_at': now,
      });
    }
    b.insert('ai_models', {
      'name': 'لا يوجد نموذج رؤية مدرب / No trained vision model',
      'task': 'disease_vision',
      'status': 'missing',
      'notes': 'Placeholder: no validated disease-detection model is bundled. Import and validate a TFLite model in Camera → Models.',
    });
    b.insert('ai_models', {
      'name': 'لا يوجد نموذج تصنيف صوتي / No audio classifier',
      'task': 'audio_classification',
      'status': 'missing',
      'notes': 'Record and label clips to build a dataset. Events are shown unclassified.',
    });
    await b.commit(noResult: true);
  }
}
