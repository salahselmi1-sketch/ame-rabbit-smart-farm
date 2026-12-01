import '../core/repo.dart';
import '../engines/breeding_calendar.dart';
import '../engines/business.dart';
import '../engines/stats.dart';
import 'notifications.dart';

/// Industrial-style monitoring workflow:
/// detect → log (time, place, evidence) → severity → alert → probable cause
/// → corrective actions → wait for user → [Corrected] / [Re-check] /
/// [Continue] → re-evaluate → resume. Every step is written to
/// incident_events (permanent log).
///
/// "Continue" never marks an incident as solved: it requires a reason and
/// stores status = overridden. "Resolved" is only set after a re-check
/// proves the condition is gone (automatic checks) or after an explicit,
/// logged user verification (manual observations).
class IncidentService {
  static Future<int?> raise({
    required int farmId,
    required String dedupeKey,
    required String source,
    required String category,
    required String title,
    String details = '',
    String severity = 'medium',
    String? location,
    int? cageId,
    int? rabbitId,
    String? probableCause,
    String? actions,
    String? evidencePath,
    String? evidenceJson,
  }) async {
    final existing = await Repo.i.query('incidents',
        where: "dedupe_key = ? AND status IN ('open','corrected','rechecking')", args: [dedupeKey], limit: 1);
    if (existing.isNotEmpty) return null;
    final id = await Repo.i.insert('incidents', {
      'farm_id': farmId,
      'ts': DateTime.now().toIso8601String(),
      'dedupe_key': dedupeKey,
      'source': source,
      'category': category,
      'title': title,
      'details': details,
      'location': location,
      'cage_id': cageId,
      'rabbit_id': rabbitId,
      'severity': severity,
      'evidence_path': evidencePath,
      'evidence_json': evidenceJson,
      'probable_cause': probableCause,
      'actions': actions,
      'status': 'open',
      'user': Repo.i.currentUser,
    });
    await event(id, 'detected', details);
    if (severity == 'high' || severity == 'critical' || severity == 'medium') {
      await Notifier.i.show(200000 + id, title, details);
    }
    return id;
  }

  static Future<void> event(int incidentId, String action, [String note = '']) async {
    await Repo.i.insert('incident_events', {
      'incident_id': incidentId,
      'ts': DateTime.now().toIso8601String(),
      'action': action,
      'note': note,
      'user': Repo.i.currentUser,
    }, audit: false);
  }

  static Future<void> markCorrected(int id, String note) async {
    await Repo.i.update('incidents', id, {'status': 'corrected'});
    await event(id, 'corrected', note);
  }

  /// Returns true if verified resolved.
  static Future<bool> recheck(int id, {bool userVerified = false, String note = ''}) async {
    final inc = await Repo.i.get('incidents', id);
    if (inc == null) return false;
    await Repo.i.update('incidents', id, {'status': 'rechecking'});
    await event(id, 'recheck_started', note);
    final key = (inc['dedupe_key'] as String?) ?? '';
    final auto = await AlertScanner.stillActive(key, (inc['farm_id'] as int?) ?? 1);
    bool resolved;
    if (auto == null) {
      // not machine-checkable: needs explicit human verification
      resolved = userVerified;
      await event(id, userVerified ? 'verified_by_user' : 'recheck_needs_user_verification', note);
    } else {
      resolved = !auto;
      await event(id, resolved ? 'verified_auto' : 'recheck_failed_condition_persists', note);
    }
    await Repo.i.update('incidents', id, {
      'status': resolved ? 'resolved' : 'open',
      'resolved_ts': resolved ? DateTime.now().toIso8601String() : null,
    });
    return resolved;
  }

  static Future<void> continueWithOverride(int id, String reason) async {
    await Repo.i.update('incidents', id, {'status': 'overridden', 'override_reason': reason});
    await event(id, 'continued_override', reason);
  }
}

/// Periodic scanner that turns data into incidents and reminders.
class AlertScanner {
  static Future<Map<String, String>> _settings() => Repo.i.settingsWithPrefix('alert.');

  static double _s(Map<String, String> s, String k, double d) => double.tryParse(s['alert.$k'] ?? '') ?? d;

  static Future<int> scan(int farmId, {bool ar = true}) async {
    var raised = 0;
    String t(String a, String e) => ar ? a : e;
    final s = await _settings();
    final today = dateOnly(DateTime.now());

    // 1) inventory low stock & expiry
    final items = await Repo.i.query('inventory_items', where: 'farm_id = ?', args: [farmId]);
    for (final it in items) {
      final qty = Repo.d(it['qty']) ?? 0;
      final minQ = Repo.d(it['min_qty']);
      if (minQ != null && qty <= minQ) {
        if (await IncidentService.raise(
                farmId: farmId,
                dedupeKey: 'stock:${it['id']}',
                source: 'inventory',
                category: 'stock',
                title: t('انخفاض المخزون: ${it['name']}', 'Low stock: ${it['name']}'),
                details: t('الكمية $qty ${it['unit'] ?? ''} ≤ الحد $minQ', 'Qty $qty ≤ min $minQ'),
                severity: 'medium',
                actions: t('إعادة الطلب من المورد', 'Reorder from supplier')) !=
            null) {
          raised++;
        }
      }
      final exp = Repo.dt(it['expiry']);
      if (exp != null && daysBetween(today, exp) <= _s(s, 'expiryDays', 30)) {
        if (await IncidentService.raise(
                farmId: farmId,
                dedupeKey: 'expiry:item:${it['id']}',
                source: 'inventory',
                category: 'expiry',
                title: t('اقتراب انتهاء الصلاحية: ${it['name']}', 'Expiry approaching: ${it['name']}'),
                details: Repo.dayIso(exp) ?? '',
                severity: daysBetween(today, exp) < 0 ? 'high' : 'low') !=
            null) {
          raised++;
        }
      }
    }
    final prods = await Repo.i.query('products');
    for (final pr in prods) {
      final exp = Repo.dt(pr['expiry']);
      if (exp != null && daysBetween(today, exp) <= _s(s, 'expiryDays', 30)) {
        if (await IncidentService.raise(
                farmId: farmId,
                dedupeKey: 'expiry:product:${pr['id']}',
                source: 'vaccines',
                category: 'expiry',
                title: t('صلاحية ${pr['name']} تنتهي ${Repo.dayIso(exp)}', '${pr['name']} expires ${Repo.dayIso(exp)}'),
                severity: daysBetween(today, exp) < 0 ? 'high' : 'low') !=
            null) {
          raised++;
        }
      }
    }

    // 2) environment thresholds (latest reading per parameter, last 6 h)
    final th = await Repo.i.query('env_thresholds');
    for (final x in th) {
      final param = x['param'] as String;
      final lv = await _latest(farmId, param);
      if (lv == null) continue;
      final level = _level(lv, x);
      if (level == null) continue;
      if (await IncidentService.raise(
              farmId: farmId,
              dedupeKey: 'env:$param',
              source: 'environment',
              category: 'environment',
              title: t('قراءة بيئية خارج الحدود: $param = $lv ${x['unit'] ?? ''}',
                  'Environment out of range: $param = $lv'),
              details: t('المصدر: ${x['source'] ?? '-'}', 'Source: ${x['source'] ?? '-'}'),
              severity: level,
              actions: t('تحقق من التهوية/التبريد/التدفئة ثم أعد القياس', 'Check ventilation/cooling/heating then re-measure')) !=
          null) {
        raised++;
      }
    }

    // 3) overdue kindlings
    final mats = await Repo.i.query('matings', where: "farm_id = ? AND status = 'active'", args: [farmId]);
    for (final m in mats) {
      final md = Repo.dt(m['date']);
      if (md == null) continue;
      if (const BreedingCalendar().overdueDays(md, today) > 0 && m['palpation_result'] != 'negative') {
        if (await IncidentService.raise(
                farmId: farmId,
                dedupeKey: 'kindle_overdue:${m['id']}',
                source: 'breeding',
                category: 'reproduction',
                title: t('تجاوز موعد الولادة المتوقع — تلقيح #${m['id']}', 'Kindling overdue — mating #${m['id']}'),
                details: t('مرّ أكثر من 35 يوماً على التلقيح', 'More than 35 days since mating'),
                severity: 'medium',
                rabbitId: m['doe_id'] as int?,
                actions: t('فحص الأنثى وتحديث نتيجة الحمل', 'Examine doe and update pregnancy result')) !=
            null) {
          raised++;
        }
      }
    }

    // 4) mortality (7 days)
    final mort = await mortality7d(farmId);
    if (mort != null && mort * 100 >= _s(s, 'mortality7dPct', 5)) {
      if (await IncidentService.raise(
              farmId: farmId,
              dedupeKey: 'mortality7d',
              source: 'herd',
              category: 'health',
              title: t('ارتفاع النفوق: ${(mort * 100).toStringAsFixed(1)}% خلال 7 أيام',
                  'High mortality: ${(mort * 100).toStringAsFixed(1)}% in 7 days'),
              severity: 'high',
              actions: t('مراجعة السجل الصحي وتشغيل التشخيص والتواصل مع البيطري', 'Review health records, run diagnosis, call vet')) !=
          null) {
        raised++;
      }
    }

    // 5) feed depletion
    final days = await feedDaysLeft(farmId);
    if (days != null && days < _s(s, 'feedDaysMin', 7)) {
      if (await IncidentService.raise(
              farmId: farmId,
              dedupeKey: 'feed_depletion',
              source: 'inventory',
              category: 'stock',
              title: t('العلف يكفي ${days.toStringAsFixed(1)} يوماً فقط', 'Feed lasts only ${days.toStringAsFixed(1)} days'),
              severity: days < 3 ? 'high' : 'medium',
              actions: t('شراء أو تصنيع علف', 'Buy or mix feed')) !=
          null) {
        raised++;
      }
    }

    // 6) capacity / expansion
    final cap = await capacityUse(farmId);
    if (cap != null && cap >= _s(s, 'capacityPct', 90) / 100) {
      if (await IncidentService.raise(
              farmId: farmId,
              dedupeKey: 'capacity',
              source: 'design',
              category: 'capacity',
              title: t('إشغال الأقفاص ${(cap * 100).round()}% — خطط للتوسع', 'Cage occupancy ${(cap * 100).round()}% — plan expansion'),
              severity: cap >= 1 ? 'high' : 'medium') !=
          null) {
        raised++;
      }
    }

    // 7) vaccinations due within 3 days → reminder
    final vacc = await Repo.i.query('vaccinations', where: 'next_due IS NOT NULL AND next_due <= ?',
        args: [Repo.dayIso(today.add(const Duration(days: 3)))]);
    for (final v in vacc) {
      if (await IncidentService.raise(
              farmId: farmId,
              dedupeKey: 'vacc_due:${v['id']}',
              source: 'vaccines',
              category: 'vaccination',
              title: t('موعد جرعة تحصين ${v['next_due']}', 'Vaccination due ${v['next_due']}'),
              details: '${v['group_label'] ?? ''} #${v['rabbit_id'] ?? ''}',
              severity: 'low') !=
          null) {
        raised++;
      }
    }
    // Outbreak clustering: sickness/deaths concentrated in one section.
    for (final c in await clusters(farmId)) {
      if (await IncidentService.raise(
              farmId: farmId,
              dedupeKey: 'cluster:${c.section}',
              source: 'records',
              category: 'biosecurity',
              title: t('تجمع حالات مرضية في القسم ${c.section}', 'Cluster of cases in section ${c.section}'),
              details: t(
                  '${c.cases} حالة (${c.deaths} نفوق) في ${c.cages} أقفاص خلال 7 أيام. قد يدل على عدوى أو مشكلة مشتركة (علف، ماء، تهوية).',
                  '${c.cases} cases (${c.deaths} deaths) in ${c.cages} cages within 7 days. May indicate infection or a shared cause (feed, water, ventilation).'),
              severity: c.deaths >= 2 ? 'critical' : 'high',
              actions: t('اعزل القسم، أوقف نقل الحيوانات منه، لا تشرّح عند الاشتباه بالنزف الفيروسي، أرسل ملف حالة للبيطري، افحص العلف والماء',
                  'Isolate the section, stop moving animals out, do not open carcasses if RHD is suspected, send a case file to the vet, check feed and water')) !=
          null) {
        raised++;
      }
    }
    return raised;
  }

  static String? _level(double v, DbRow th) {
    final cmin = Repo.d(th['crit_min']), cmax = Repo.d(th['crit_max']);
    final wmin = Repo.d(th['warn_min']), wmax = Repo.d(th['warn_max']);
    if ((cmin != null && v < cmin) || (cmax != null && v > cmax)) return 'high';
    if ((wmin != null && v < wmin) || (wmax != null && v > wmax)) return 'low';
    return null;
  }

  static Future<double?> _latest(int farmId, String param, {int hours = 6}) async {
    final since = DateTime.now().subtract(Duration(hours: hours)).toIso8601String();
    final r = await Repo.i.query('env_readings',
        where: 'farm_id = ? AND param = ? AND ts >= ?', args: [farmId, param, since], orderBy: 'ts DESC', limit: 1);
    return r.isEmpty ? null : Repo.d(r.first['value']);
  }

  /// Every section with at least one case/death in [days] (for the map).
  static Future<List<Cluster>> sectionCounts(int farmId, {int days = 30}) =>
      clusters(farmId, days: days, minCases: 1, minCages: 1);

  /// Health cases and deaths of the last [days] grouped by cage section.
  static Future<List<Cluster>> clusters(int farmId, {int days = 7, int minCases = 3, int minCages = 2}) async {
    final since = Repo.dayIso(DateTime.now().subtract(Duration(days: days)));
    final rows = await Repo.i.raw(
        "SELECT h.date AS d, COALESCE(cg.section, '-') AS s, COALESCE(cg.code, CAST(h.rabbit_id AS TEXT)) AS c, "
        "CASE WHEN h.outcome = 'dead' THEN 1 ELSE 0 END AS dead "
        'FROM health_cases h LEFT JOIN rabbits r ON r.id = h.rabbit_id '
        'LEFT JOIN cages cg ON cg.id = COALESCE(h.cage_id, r.cage_id) WHERE h.farm_id = ? AND h.date >= ? '
        'UNION ALL '
        "SELECT r.exit_date AS d, COALESCE(cg.section, '-') AS s, COALESCE(cg.code, CAST(r.id AS TEXT)) AS c, 1 AS dead "
        'FROM rabbits r LEFT JOIN cages cg ON cg.id = r.cage_id '
        "WHERE r.farm_id = ? AND r.status = 'dead' AND r.exit_date >= ? "
        'AND NOT EXISTS (SELECT 1 FROM health_cases h2 WHERE h2.rabbit_id = r.id AND h2.outcome = \'dead\')',
        [farmId, since, farmId, since]);
    final ev = <CaseEvent>[];
    for (final r in rows) {
      final d = DateTime.tryParse('${r['d']}');
      if (d != null) ev.add(CaseEvent(d, '${r['s']}', '${r['c']}', death: r['dead'] == 1));
    }
    return detectClusters(ev, DateTime.now(), windowDays: days, minCases: minCases, minCages: minCages);
  }

  static Future<double?> latestEnv(int farmId, String param, {int hours = 6}) => _latest(farmId, param, hours: hours);

  static Future<double?> mortality7d(int farmId) async {
    final since = Repo.dayIso(DateTime.now().subtract(const Duration(days: 7)));
    final dead = await Repo.i.count('rabbits', where: "farm_id = ? AND status = 'dead' AND exit_date >= ?", args: [farmId, since]);
    final present = await Repo.i.count('rabbits', where: "farm_id = ? AND status IN ('present','sick','isolated')", args: [farmId]);
    final base = present + dead;
    if (base == 0) return null;
    return dead / base;
  }

  static Future<double?> feedDaysLeft(int farmId) async {
    final stock = await Repo.i.sum('inventory_items', 'qty', where: "farm_id = ? AND category = 'feed'", args: [farmId]);
    final since = Repo.dayIso(DateTime.now().subtract(const Duration(days: 14)));
    final rows = await Repo.i.raw(
        'SELECT date, SUM(quantity_kg) AS q FROM feed_logs WHERE farm_id = ? AND date >= ? GROUP BY date', [farmId, since]);
    final daily = [for (final r in rows) (r['q'] as num).toDouble()];
    if (daily.length < 3) return null;
    return Stats.daysOfStock(stock, daily);
  }

  static Future<double?> capacityUse(int farmId) async {
    final cap = await Repo.i.sum('cages', 'capacity', where: 'farm_id = ?', args: [farmId]);
    if (cap <= 0) return null;
    final head = await Repo.i.count('rabbits', where: "farm_id = ? AND status IN ('present','sick','isolated')", args: [farmId]);
    return head / cap;
  }

  /// For re-checks: true = condition still present, false = gone,
  /// null = not automatically verifiable.
  static Future<bool?> stillActive(String key, int farmId) async {
    final s = await _settings();
    if (key.startsWith('stock:')) {
      final it = await Repo.i.get('inventory_items', int.parse(key.substring(6)));
      if (it == null) return false;
      final minQ = Repo.d(it['min_qty']);
      return minQ != null && (Repo.d(it['qty']) ?? 0) <= minQ;
    }
    if (key.startsWith('cluster:')) {
      final sec = key.substring(8);
      return (await clusters(farmId)).any((c) => c.section == sec);
    }
    if (key.startsWith('env:')) {
      final param = key.substring(4);
      final th = await Repo.i.query('env_thresholds', where: 'param = ?', args: [param]);
      final v = await _latest(farmId, param, hours: 1);
      if (v == null || th.isEmpty) return null; // need a fresh reading
      return _level(v, th.first) != null;
    }
    if (key.startsWith('envbin:')) {
      final v = await _latest(farmId, key.substring(7), hours: 1);
      if (v == null) return null;
      return v == 0;
    }
    if (key.startsWith('kindle_overdue:')) {
      final m = await Repo.i.get('matings', int.parse(key.substring(15)));
      return m != null && m['status'] == 'active';
    }
    if (key == 'mortality7d') {
      final m = await mortality7d(farmId);
      return m != null && m * 100 >= _s(s, 'mortality7dPct', 5);
    }
    if (key == 'feed_depletion') {
      final d = await feedDaysLeft(farmId);
      return d != null && d < _s(s, 'feedDaysMin', 7);
    }
    if (key == 'capacity') {
      final c = await capacityUse(farmId);
      return c != null && c >= _s(s, 'capacityPct', 90) / 100;
    }
    if (key.startsWith('vacc_due:')) {
      final v = await Repo.i.get('vaccinations', int.parse(key.substring(9)));
      if (v == null) return false;
      final nd = Repo.dt(v['next_due']);
      return nd != null && !nd.isAfter(DateTime.now().add(const Duration(days: 3)));
    }
    return null;
  }
}
