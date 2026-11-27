import 'dart:convert';

import '../core/repo.dart';
import '../engines/breeding_calendar.dart';
import '../engines/inference.dart';
import '../engines/stats.dart';
import 'incidents.dart';

/// Builds the fact set for the inference engine from real records only.
/// A fact without data is simply absent (reported as "missing").
class FactsService {
  static Future<Map<String, dynamic>> collect(int farmId, {int? rabbitId}) async {
    final f = <String, dynamic>{};
    // environment
    for (final p in ['temp_c', 'humidity_pct', 'nh3_ppm', 'co2_ppm']) {
      final v = await AlertScanner.latestEnv(farmId, p);
      if (v != null) f[p] = v;
    }
    // feed / water trends
    final feed = await _dailySeries('feed_logs', 'quantity_kg', farmId);
    final fc = Stats.percentChange(feed);
    if (fc != null) f['feed_intake_change_pct'] = fc;
    final water = await _dailySeries('water_logs', 'liters', farmId);
    final wc = Stats.percentChange(water);
    if (wc != null) f['water_intake_change_pct'] = wc;
    // mortality
    final m = await AlertScanner.mortality7d(farmId);
    if (m != null) f['mortality_7d_pct'] = m * 100;
    final since2 = Repo.dayIso(DateTime.now().subtract(const Duration(days: 2)));
    final sudden = await Repo.i.count('rabbits',
        where: "farm_id = ? AND status = 'dead' AND exit_reason = 'sudden_death' AND exit_date >= ?",
        args: [farmId, since2]);
    f['multiple_sudden_deaths'] = sudden >= 2;
    // kit mortality (kindlings last 60 days)
    final since60 = Repo.dayIso(DateTime.now().subtract(const Duration(days: 60)));
    final k = await Repo.i.raw(
        'SELECT SUM(born_alive) a, SUM(born_dead) d, SUM(died_pre_weaning) p FROM kindlings k '
        'JOIN rabbits r ON r.id = k.doe_id WHERE r.farm_id = ? AND k.date >= ?',
        [farmId, since60]);
    final ba = (k.first['a'] as num?)?.toDouble() ?? 0;
    final bd = (k.first['d'] as num?)?.toDouble() ?? 0;
    final pw = (k.first['p'] as num?)?.toDouble() ?? 0;
    if (ba + bd > 0) f['kit_mortality_pct'] = (bd + pw) / (ba + bd) * 100;
    // audio: human-confirmed sneeze labels in last 24 h
    final since24 = DateTime.now().subtract(const Duration(hours: 24)).toIso8601String();
    final clips = await Repo.i.query('audio_clips', where: 'ts >= ?', args: [since24]);
    if (clips.isNotEmpty) {
      final hours = clips.fold<double>(0, (s, c) => s + (Repo.d(c['duration_s']) ?? 0)) / 3600;
      var sneezes = 0;
      for (final c in clips) {
        final ev = jsonDecode(c['events_json'] as String? ?? '[]');
        if (ev is List) sneezes += ev.where((e) => e is Map && e['label'] == 'sneeze').length;
      }
      if (hours > 0) f['audio_sneeze_events_h'] = sneezes / hours;
    }
    final act = await Repo.i.setting('vision.activity_drop_pct');
    final actTs = DateTime.tryParse(await Repo.i.setting('vision.activity_ts') ?? '');
    if (act != null && actTs != null && DateTime.now().difference(actTs).inHours < 6) {
      f['activity_drop_pct'] = double.tryParse(act);
    }
    // vaccination coverage flags (farm level)
    f['vaccinated_rhd'] = await _hasVaccine('RHD', rabbitId);
    f['vaccinated_myxo'] = await _hasVaccine('myx', rabbitId);

    if (rabbitId != null) {
      final r = await Repo.i.get('rabbits', rabbitId);
      if (r != null) {
        final bd0 = Repo.dt(r['birth_date']);
        if (bd0 != null) f['age_days'] = daysBetween(bd0, DateTime.now());
        f['lactating'] = r['production_status'] == 'lactating';
        final w = await Repo.i.query('weights', where: 'rabbit_id = ?', args: [rabbitId], orderBy: 'date DESC', limit: 2);
        if (w.length == 2) {
          final a = Stats.adg(Repo.d(w[1]['weight_kg'])!, DateTime.parse(w[1]['date'] as String),
              Repo.d(w[0]['weight_kg'])!, DateTime.parse(w[0]['date'] as String));
          if (a != null) {
            f['adg_g'] = a;
            f['weight_loss'] = a < 0;
          }
        }
      }
    }
    return f;
  }

  static Future<bool?> _hasVaccine(String token, int? rabbitId) async {
    final rows = await Repo.i.raw(
        'SELECT COUNT(*) c FROM vaccinations v JOIN products p ON p.id = v.product_id '
        "WHERE p.target_diseases LIKE ? ${rabbitId == null ? '' : 'AND (v.rabbit_id = ? OR v.rabbit_id IS NULL)'}",
        ['%$token%', if (rabbitId != null) rabbitId]);
    final c = (rows.first['c'] as int?) ?? 0;
    return c > 0 ? true : null; // absence of a record ≠ proof of no vaccination
  }

  static Future<List<double>> _dailySeries(String table, String col, int farmId, {int days = 14}) async {
    final since = Repo.dayIso(DateTime.now().subtract(Duration(days: days)));
    final rows = await Repo.i.raw(
        'SELECT date, SUM($col) q FROM $table WHERE farm_id = ? AND date >= ? GROUP BY date ORDER BY date',
        [farmId, since]);
    return [for (final r in rows) (r['q'] as num).toDouble()];
  }

  static Future<List<Rule>> loadRules() async {
    final rows = await Repo.i.query('rules', orderBy: 'id');
    final out = <Rule>[];
    for (final r in rows) {
      try {
        out.add(Rule.fromRow(r));
      } catch (e, st) {
        await Repo.i.logError('rules.parse:${r['code']}', e, st);
      }
    }
    return out;
  }
}
