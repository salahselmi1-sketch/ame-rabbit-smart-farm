// Unit tests for the pure-Dart engines. Expected values come from hand
// calculation or from SciPy/HiGHS (see tools/verification/test_dart_mirrors.py).
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:ame_rabbit_smart_farm/core/security.dart';
import 'package:ame_rabbit_smart_farm/data/seed_rules.dart';
import 'package:ame_rabbit_smart_farm/engines/audio_analysis.dart';
import 'package:ame_rabbit_smart_farm/engines/breeding_calendar.dart';
import 'package:ame_rabbit_smart_farm/engines/farm_design.dart';
import 'package:ame_rabbit_smart_farm/engines/feed_formulator.dart';
import 'package:ame_rabbit_smart_farm/engines/finance.dart';
import 'package:ame_rabbit_smart_farm/engines/image_analysis.dart';
import 'package:ame_rabbit_smart_farm/engines/inference.dart';
import 'package:ame_rabbit_smart_farm/engines/pedigree.dart';
import 'package:ame_rabbit_smart_farm/engines/simplex.dart';
import 'package:ame_rabbit_smart_farm/engines/stats.dart';
import 'package:ame_rabbit_smart_farm/engines/tasks.dart';
import 'package:ame_rabbit_smart_farm/engines/frames.dart';
import 'package:ame_rabbit_smart_farm/engines/business.dart';
import 'package:ame_rabbit_smart_farm/core/crypto_box.dart';
import 'package:ame_rabbit_smart_farm/services/vision_ai.dart';
import 'package:image/image.dart' as img;
import 'package:ame_rabbit_smart_farm/services/sensor_ingest.dart';
import 'package:ame_rabbit_smart_farm/services/update_check.dart';

void main() {
  group('Simplex (LP)', () {
    test('small LP matches HiGHS optimum (x=3, y=1, z=9)', () {
      final r = SimplexSolver.minimize(
        c: [2, 3],
        a: [
          [1, 1],
          [1, 3],
          [1, 0],
        ],
        senses: [Sense.ge, Sense.ge, Sense.le],
        b: [4, 6, 3],
      );
      expect(r.isOptimal, isTrue);
      expect(r.objective, closeTo(9, 1e-9));
      expect(r.x[0], closeTo(3, 1e-9));
      expect(r.x[1], closeTo(1, 1e-9));
    });

    test('detects infeasible problem', () {
      final r = SimplexSolver.minimize(c: [1], a: [
        [1],
        [1],
      ], senses: [Sense.ge, Sense.le], b: [5, 2]);
      expect(r.status, LpStatus.infeasible);
    });
  });

  group('Feed formulation', () {
    final fx = jsonDecode(File('test/fixtures/feed_case.json').readAsStringSync()) as Map<String, dynamic>;
    List<Ingredient> ings(bool Function(String) keep) => [
          for (final i in fx['ingredients'] as List)
            if (keep(i['id'] as String))
              Ingredient(
                name: i['id'] as String,
                pricePerKg: (i['price'] as num).toDouble(),
                composition: (i['n'] as Map).map((k, v) => MapEntry(k as String, (v as num).toDouble())),
                minIncl: (i['min'] as num).toDouble() / 100,
                maxIncl: (i['max'] as num).toDouble() / 100,
                verified: true,
              )
        ];
    final req = <String, NutrientBound>{
      for (final b in fx['bounds'] as List)
        b['key'] as String: NutrientBound(min: (b['min'] as num?)?.toDouble(), max: (b['max'] as num?)?.toDouble())
    };

    test('least-cost mix equals HiGHS cost and meets every bound', () {
      final r = FeedFormulator.formulate(ingredients: ings((_) => true), requirements: req);
      expect(r.feasible, isTrue);
      expect(r.costPerKg, closeTo(1.4191667324, 1e-6));
      final sum = r.inclusion.values.fold<double>(0, (a, b) => a + b);
      expect(sum, closeTo(1, 1e-9));
      req.forEach((k, b) {
        final v = r.nutrients[k]!;
        if (b.min != null) expect(v, greaterThanOrEqualTo(b.min! - 1e-6), reason: k);
        if (b.max != null) expect(v, lessThanOrEqualTo(b.max! + 1e-6), reason: k);
      });
      expect(r.batchQuantities(1000).values.fold<double>(0, (a, b) => a + b), closeTo(1000, 1e-6));
    });

    test('infeasible ingredient set is never returned as a valid mix', () {
      final bad = (fx['infeasible_ingredients'] as List).cast<String>().toSet();
      final r = FeedFormulator.formulate(ingredients: ings(bad.contains), requirements: req);
      expect(r.feasible, isFalse);
      expect(r.inclusion, isEmpty);
      expect(r.messages, contains('inclusion_limits_infeasible'));
    });

    test('nutrient shortfall is reported as a deficit, not a mix', () {
      final r = FeedFormulator.formulate(ingredients: const [
        Ingredient(name: 'grain', pricePerKg: 1.5, composition: {'cp': 11}),
        Ingredient(name: 'straw', pricePerKg: 0.5, composition: {'cp': 3.5}),
      ], requirements: const {
        'cp': NutrientBound(min: 15),
      });
      expect(r.feasible, isFalse);
      expect(r.inclusion, isEmpty);
      expect(r.deficits['cp'], closeTo(4, 1e-6));
    });

    test('missing composition blocks validity', () {
      final r = FeedFormulator.formulate(ingredients: [
        const Ingredient(name: 'a', pricePerKg: 1, composition: {'cp': 16}),
        const Ingredient(name: 'b', pricePerKg: 2, composition: {'cp': 20, 'cf': 15}),
      ], requirements: {
        'cp': const NutrientBound(min: 15),
        'cf': const NutrientBound(min: 14),
      });
      expect(r.feasible, isFalse);
      expect(r.messages.any((m) => m.startsWith('missing:cf')), isTrue);
    });
  });

  group('Pedigree / inbreeding', () {
    final ped = PedigreeEngine(const [
      PedigreeNode(1, null, null),
      PedigreeNode(2, null, null),
      PedigreeNode(3, 1, 2),
      PedigreeNode(4, 1, 2),
      PedigreeNode(5, 3, 4), // full-sib mating
      PedigreeNode(6, 3, 2), // parent-offspring
      PedigreeNode(10, null, null),
      PedigreeNode(11, null, null),
      PedigreeNode(7, 1, 10),
      PedigreeNode(8, 1, 11),
      PedigreeNode(9, 7, 8), // half sibs
      PedigreeNode(12, 3, 10),
      PedigreeNode(13, 4, 11),
      PedigreeNode(14, 12, 13), // first cousins
    ]);
    test('known Wright coefficients', () {
      expect(ped.inbreeding(1), 0);
      expect(ped.inbreeding(5), closeTo(0.25, 1e-12));
      expect(ped.inbreeding(6), closeTo(0.25, 1e-12));
      expect(ped.inbreeding(9), closeTo(0.125, 1e-12));
      expect(ped.inbreeding(14), closeTo(0.0625, 1e-12));
      expect(ped.offspringInbreeding(3, 4), closeTo(0.25, 1e-12));
    });
    test('completeness, tree and common ancestors', () {
      expect(ped.completeness(1), 0);
      expect(ped.completeness(5, 2), closeTo(1.0, 1e-12));
      final t = ped.tree(5, 3)!;
      expect(t['id'], 5);
      expect((t['sire'] as Map)['id'], 3);
      expect(ped.commonAncestors(3, 4).toSet(), {1, 2});
    });
    test('cycle in recorded pedigree is reported', () {
      expect(() => PedigreeEngine(const [PedigreeNode(1, 2, null), PedigreeNode(2, 1, null)]), throwsStateError);
    });
  });

  group('Breeding calendar', () {
    test('default schedule from a mating date', () {
      final s = const BreedingCalendar().fromMating(DateTime(2026, 3, 1));
      expect(s.palpation, DateTime(2026, 3, 13));
      expect(s.nestBox, DateTime(2026, 3, 29));
      expect(s.expectedKindling, DateTime(2026, 4, 1));
      expect(s.latestKindling, DateTime(2026, 4, 5));
      expect(const BreedingCalendar().weaningDate(DateTime(2026, 4, 1)), DateTime(2026, 5, 6));
    });
    test('mating checker blocks inbreeding and young animals', () {
      final issues = const MatingChecker().check(
        doe: AnimalSnapshot(id: 1, sex: 'F', status: 'present', birthDate: DateTime(2026, 1, 1), weightKg: 3),
        buck: AnimalSnapshot(id: 2, sex: 'M', status: 'present', birthDate: DateTime(2025, 1, 1), weightKg: 4.5),
        offspringF: 0.25,
        pedigreeCompleteness: 1,
        date: DateTime(2026, 3, 1),
      );
      final codes = issues.where((i) => i.level == CheckLevel.block).map((i) => i.code).toSet();
      expect(codes, containsAll(['inbreeding', 'age_الأنثى/doe']));
    });
  });

  group('Inference engine', () {
    List<Rule> rules() => [
          for (final r in seedRules)
            Rule.fromRow({
              'id': 1,
              'code': r['code'],
              'name_ar': r['name_ar'],
              'name_en': r['name_en'],
              'severity': r['severity'],
              'source': r['source'],
              'body_json': jsonEncode(r['body']),
              'enabled': 1,
            })
        ];
    test('every seeded rule parses and uses catalogued facts', () {
      final rs = rules();
      expect(rs.length, seedRules.length);
      for (final r in rs) {
        expect(r.conditions, isNotEmpty, reason: r.code);
        for (final c in r.conditions) {
          expect(Condition.ops, contains(c.op), reason: '${r.code}:${c.op}');
          expect(FactCatalog.facts.containsKey(c.fact), isTrue, reason: '${r.code}:${c.fact}');
        }
      }
    });
    test('heat stress: weighted evidence and missing data', () {
      final heat = rules().firstWhere((r) => r.code == 'heat_stress');
      final eng = InferenceEngine([heat]);
      final h = eng.evaluate({'temp_c': 31.0, 'rapid_breathing': true, 'lethargy': true, 'feed_intake_change_pct': -20.0});
      expect(h, hasLength(1));
      expect(h.first.score, closeTo(8 / 9.5, 1e-9));
      expect(h.first.missing.map((c) => c.fact), containsAll(['ears_hot_red', 'humidity_pct']));
      expect(eng.evaluate({'temp_c': 24.0}), isEmpty);
      expect(eng.evaluate({}), isEmpty);
    });
    test('malformed rule is rejected', () {
      expect(() => Rule.fromRow({'code': 'x', 'name_ar': 'x', 'body_json': '{"conditions": []}'}), throwsFormatException);
    });
  });

  group('Finance', () {
    test('P&L, ROI %, payback and NPV', () {
      final pl = FinanceEngine.profitLoss([
        Txn(DateTime(2026, 1, 1), true, 'sales_live', 1000),
        Txn(DateTime(2026, 1, 2), false, 'feed', 400),
      ]);
      expect(pl.net, 600);
      expect(pl.byCategory['feed'], -400);
      expect(FinanceEngine.roi(20, 100), closeTo(20, 1e-12));
      expect(FinanceEngine.paybackYears(100, 50), 2);
      expect(FinanceEngine.npv(100, 50, 3, 0.1), closeTo(24.34259955, 1e-6));
      expect(FinanceEngine.breakEvenUnits(1000, 10, 12), isNull);
      expect(FinanceEngine.breakEvenUnits(1000, 15, 5), 100);
    });
    test('feasibility (hand calculation)', () {
      final r = FeasibilityEngine.run(const FeasibilityInput(
        does: 10,
        bucks: 2,
        littersPerDoeYear: 6,
        bornAlivePerLitter: 8,
        preWeaningMortality: 0.1,
        fatteningMortality: 0.05,
        marketWeightKg: 2.5,
        weaningWeightKg: 0.8,
        fcrFattening: 3.5,
        doeFeedKgPerYear: 70,
        buckFeedKgPerYear: 50,
        feedPricePerKg: 2,
        salePricePerKgLive: 10,
        breedingStockCostPerHead: 50,
        cagesAndEquipmentCost: 1000,
        years: 5,
      ));
      expect(r.weanedPerYear, closeTo(432, 1e-9));
      expect(r.rabbitsSoldPerYear, closeTo(410.4, 1e-9));
      expect(r.kgSoldPerYear, closeTo(1026, 1e-9));
      expect(r.feedKgPerYear, closeTo(3241.88, 1e-6));
      expect(r.netPerYear, closeTo(3776.24, 1e-6));
      expect(r.capex, 1600);
      expect(r.roiPercent, closeTo(236.015, 1e-3));
      expect(r.costPerKgLive, closeTo((6483.76 + 320) / 1026, 1e-9));
      final s = FeasibilityEngine.scenarios(const FeasibilityInput(
        does: 10,
        bucks: 2,
        littersPerDoeYear: 6,
        bornAlivePerLitter: 8,
        preWeaningMortality: 0.1,
        fatteningMortality: 0.05,
        marketWeightKg: 2.5,
        weaningWeightKg: 0.8,
        fcrFattening: 3.5,
        doeFeedKgPerYear: 70,
        buckFeedKgPerYear: 50,
        feedPricePerKg: 2,
        salePricePerKgLive: 10,
      ));
      expect(s['pessimistic']!.netPerYear, lessThan(s['base']!.netPerYear));
      expect(s['optimistic']!.netPerYear, greaterThan(s['base']!.netPerYear));
    });
  });

  group('Farm design, energy, waste', () {
    test('cage and area sizing', () {
      final r = FarmDesignEngine.run(const FarmDesignInput(
        does: 20,
        bucks: 3,
        littersPerDoeYear: 7,
        weanedPerLitter: 7,
        fatteningDays: 42,
        fattenersPerCage: 6,
        cageLengthM: 0.8,
        cageWidthM: 0.5,
      ));
      expect(r.breedingCages, 23);
      expect(r.avgFatteners, closeTo(980 * 42 / 365, 1e-9));
      expect(r.fatteningCages, 19);
      expect(r.quarantineCages, 2);
      expect(r.spareCages, 5);
      expect(r.totalCages, 49);
      expect(r.cageFloorAreaM2, closeTo(19.6, 1e-9));
      expect(r.buildingAreaM2, closeTo(29.4, 1e-9));
      expect(r.ventilationAchM3h, closeTo(882, 1e-9));
    });
    test('energy and solar sizing', () {
      final e = EnergyEngine.run(const [
        Equipment('fan', 100, 12, 2),
        Equipment('light', 20, 10, 5, night: true),
      ], peakSunHours: 5, performanceRatio: 0.75, autonomyDays: 1, depthOfDischarge: 0.8);
      expect(e.kwhPerDay, closeTo(3.4, 1e-9));
      expect(e.nightKwh, closeTo(1.0, 1e-9));
      expect(e.pvKwp, closeTo(3.4 / 3.75, 1e-9));
      expect(e.batteryKwh, closeTo(1.25, 1e-9));
      expect(EnergyEngine.run(const []).pvKwp, isNull);
    });
    test('manure model', () {
      final w = WasteEngine.run(feedKgPerDay: 10, dmDigestibility: 0.6, manureMoisture: 0.5, compostYield: 0.5, compostPricePerKg: 1);
      expect(w.manureDmKgDay, closeTo(3.56, 1e-9));
      expect(w.manureWetKgDay, closeTo(7.12, 1e-9));
      expect(w.manureWetKgMonth, closeTo(213.6, 1e-9));
      expect(w.compostKgMonth, closeTo(106.8, 1e-9));
      expect(WasteEngine.run(feedKgPerDay: 10, dmDigestibility: 0.6, manureMoisture: 0.5).revenueMonth, isNull);
    });
  });

  group('Statistics & quantitative genetics', () {
    test('ADG, FCR, rates and projections return null on missing data', () {
      final d1 = DateTime(2026, 1, 1);
      expect(Stats.adg(1.0, d1, 1.42, d1.add(const Duration(days: 14))), closeTo(30, 1e-9));
      expect(Stats.fcr(3, 1), 3);
      expect(Stats.fcr(3, 0), isNull);
      expect(Stats.mean([]), isNull);
      expect(Stats.stdDev([2, 4, 4, 4, 5, 5, 7, 9]), closeTo(2.13809, 1e-5));
      expect(ExpansionForecaster.daysUntilFull(80, 100, 2), 10);
      expect(ExpansionForecaster.daysUntilFull(80, 100, 0), isNull);
    });
    test('selection intensity (truncation)', () {
      expect(QuantGen.intensity(0.1), closeTo(1.7550, 1e-3));
      expect(QuantGen.intensity(0.5), closeTo(0.7979, 1e-3));
      expect(QuantGen.response(retainedFraction: 0.2, heritability: 0.3, phenotypicSd: 10), closeTo(1.39981 * 3, 1e-2));
    });
  });

  group('Audio analysis', () {
    test('detects a loud burst in a quiet recording', () {
      const sr = 16000;
      final rnd = math.Random(7);
      final pcm = Int16List(sr * 2);
      for (var i = 0; i < pcm.length; i++) {
        final burst = i >= sr && i < sr + sr ~/ 5;
        pcm[i] = ((rnd.nextDouble() * 2 - 1) * (burst ? 9000 : 80)).round();
      }
      final ev = AudioAnalyzer.detectEvents(pcm, sr);
      expect(ev, isNotEmpty);
      expect(ev.first.startS, closeTo(1.0, 0.07));
      expect(ev.first.durationS, closeTo(0.2, 0.07));
      final wav = AudioAnalyzer.wav(pcm, sr);
      expect(wav.length, 44 + pcm.length * 2);
      expect(String.fromCharCodes(wav.sublist(0, 4)), 'RIFF');
    });
    test('silence has no events', () {
      expect(AudioAnalyzer.detectEvents(Int16List(16000), 16000), isEmpty);
    });
  });

  group('Image analysis', () {
    test('quality flags flat images and accepts sharp ones', () {
      final flat = GreyImage(40, 40, Uint8List(1600)..fillRange(0, 1600, 128));
      final q1 = ImageAnalyzer.quality(flat);
      expect(q1.issues, containsAll(['low_contrast', 'blurry']));
      final checker = Uint8List(1600);
      for (var y = 0; y < 40; y++) {
        for (var x = 0; x < 40; x++) {
          checker[y * 40 + x] = ((x ~/ 2 + y ~/ 2) % 2 == 0) ? 60 : 190;
        }
      }
      final q2 = ImageAnalyzer.quality(GreyImage(40, 40, checker));
      expect(q2.issues, isNot(contains('blurry')));
      expect(q2.issues, isNot(contains('low_contrast')));
    });
    test('motion detector and inactivity', () {
      final m = MotionDetector();
      final a = GreyImage(10, 10, Uint8List(100));
      final b = GreyImage(10, 10, Uint8List(100)..fillRange(0, 100, 200));
      final t0 = DateTime(2026, 1, 1);
      expect(m.push(a, t0), isNull);
      expect(m.push(b, t0.add(const Duration(seconds: 1)))!.changedRatio, 1.0);
      for (var i = 2; i < 40; i++) {
        m.push(b, t0.add(Duration(seconds: i)));
      }
      expect(m.inactive(const Duration(seconds: 30), t0.add(const Duration(seconds: 40))), isTrue);
    });
    test('periodicity of a 1 Hz brightness signal', () {
      final t0 = DateTime(2026, 1, 1);
      final ts = <DateTime>[], v = <double>[];
      for (var i = 0; i < 300; i++) {
        ts.add(t0.add(Duration(milliseconds: i * 100)));
        v.add(100 + 5 * math.sin(2 * math.pi * 1.0 * i / 10));
      }
      final f = PeriodicityAnalyzer.dominant(ts, v)!;
      expect(f.hz, closeTo(1.0, 0.03));
    });
  });

  group('Security', () {
    test('PIN hashing is salted and verifiable', () {
      final s = Security.newSalt();
      final h = Security.hashPin('123456', s, iterations: 100);
      expect(Security.hashPin('123456', s, iterations: 100), h);
      expect(Security.hashPin('123457', s, iterations: 100), isNot(h));
      expect(Security.hashPin('123456', Security.newSalt(), iterations: 100), isNot(h));
      expect(Security.verifyPin('123456', 'x', Security.hashPin('123456', 'x')), isTrue);
    });
  });

  group('v1.1: tasks, sensor payloads, versions', () {
    test('tasks are bucketed and recurrences do not pile up', () {
      final now = DateTime(2026, 12, 1, 15);
      final g = groupTasks([
        {'id': 1, 'due': '2026-11-29'},
        {'id': 2, 'due': '2026-12-01'},
        {'id': 3, 'due': '2026-12-05'},
        {'id': 4, 'due': '2026-12-20'},
        {'id': 5, 'due': 'bad'},
      ], now);
      expect(g[TaskBucket.overdue]!.map((r) => r['id']), [1]);
      expect(g[TaskBucket.today]!.map((r) => r['id']), [2]);
      expect(g[TaskBucket.upcoming]!.map((r) => r['id']), [3]);
      expect(g[TaskBucket.later]!.map((r) => r['id']), [4]);
      expect(nextOccurrence(DateTime(2026, 12, 1), DateTime(2026, 12, 1), 7), DateTime(2026, 12, 8));
      expect(nextOccurrence(DateTime(2026, 11, 1), DateTime(2026, 12, 1), 7), DateTime(2026, 12, 8));
      expect(repeatDays({'ref_table': 'repeat_days', 'ref_id': 7}), 7);
      expect(repeatDays({'ref_table': 'matings', 'ref_id': 7}), isNull);
    });
    test('sensor payload parsing rejects implausible values', () {
      final rejected = <String>[];
      final p = parseSensorPayload(
          '{"location":"hall-1","temp_c":24.5,"humidity_pct":140,"fan_ok":true,"nh3_ppm":"x","other":5}',
          rejected: rejected)!;
      expect(p.location, 'hall-1');
      expect(p.values, {'temp_c': 24.5, 'fan_ok': 1.0});
      expect(rejected, ['humidity_pct=140.0']);
      expect(parseSensorPayload('[1,2]'), isNull);
      expect(parseSensorPayload('not json'), isNull);
    });
    test('version comparison', () {
      expect(compareVersions('v1.2.0', '1.1.9'), greaterThan(0));
      expect(compareVersions('1.1', '1.1.0'), 0);
      expect(compareVersions('1.0.9', '1.1.0'), lessThan(0));
      expect(compareVersions('v1.10.0', 'v1.9.3'), greaterThan(0));
    });
  });

  group('v1.2: AI vision, on-device models, required rule conditions', () {
    test('vision reply parser keeps only known signs and never invents answers', () {
      const reply = 'Here you go:\n```json\n{"image_quality":"fair","description":"Rabbit, crusts on ear.",'
          '"observations":[{"fact":"ear_crusts","present":true,"evidence":"brown crusts"},'
          '{"fact":"ear_crusts","present":false},{"fact":"made_up","present":true},'
          '{"fact":"sore_hocks","present":"maybe"},{"fact":"alopecia","present":false,"evidence":"coat intact"}],'
          '"limitations":"feet not visible"}\n```';
      final r = parseVisionReply(reply, model: 'm');
      expect(r.imageQuality, 'fair');
      expect(r.observations.map((o) => o.fact), ['ear_crusts', 'sore_hocks', 'alopecia']);
      expect(r.observations[0].present, isTrue);
      expect(r.observations[1].present, isNull); // "maybe" is not a boolean
      expect(r.observations[2].present, isFalse);
      expect(r.limitations, 'feet not visible');
      final bad = parseVisionReply('I cannot help with that.');
      expect(bad.parsed, isFalse);
      expect(bad.observations, isEmpty);
    });
    test('vision prompt forbids diagnosis and lists every visual sign', () {
      final pr = buildVisionPrompt(ar: true, context: 'temp 30');
      for (final k in visualFactKeys) {
        expect(pr, contains(k));
        expect(FactCatalog.facts.containsKey(k), isTrue, reason: k);
      }
      expect(pr, contains('Do NOT diagnose'));
      expect(pr, contains('Arabic'));
    });
    test('labels: plain text and YAMNet-style CSV with quoted commas', () {
      expect(parseLabels('a\nb\n\nc\n'), ['a', 'b', 'c']);
      expect(parseLabels('index,mid,display_name\n0,/m/09x0r,Speech\n1,/m/0ytgt,"Child speech, kid speaking"\n'),
          ['Speech', 'Child speech, kid speaking']);
      expect(topK([0.1, 0.7, 0.2], 2), [1, 2]);
    });
    test('YUV → RGB and model input tensor', () {
      final y = Uint8List.fromList(List.filled(16, 100));
      final uv = Uint8List.fromList(List.filled(4, 128));
      final im = yuv420ToImage(width: 4, height: 4, y: y, u: uv, v: uv, yRowStride: 4, uvRowStride: 2, uvPixelStride: 1);
      final px = im.getPixel(2, 3);
      expect([px.r, px.g, px.b], [100, 100, 100]);
      final t = imageToTensor(im, 2, 3, '0_1');
      expect([t.length, t[0].length, t[0][0].length, t[0][0][0].length], [1, 2, 3, 3]);
      expect(t[0][0][0][0], closeTo(100 / 255, 1e-9));
      expect(imageToTensor(im, 2, 2, '-1_1')[0][1][1][2], closeTo(100 / 127.5 - 1, 1e-9));
      expect(imageToTensor(im, 2, 2, 'uint8')[0][0][0][0], 100);
      final jpg = toJpeg(img.Image(width: 2000, height: 1000), maxSide: 500);
      final back = img.decodeJpg(jpg)!;
      expect([back.width, back.height], [500, 250]);
    });
    test('WAV read/write round trip', () {
      final pcm = Int16List.fromList([0, 1000, -1000, 32767, -32768]);
      final (back, rate) = AudioAnalyzer.readWav(AudioAnalyzer.wav(pcm, 16000));
      expect(rate, 16000);
      expect(back, pcm);
      expect(() => AudioAnalyzer.readWav(Uint8List(10)), throwsFormatException);
    });
    test('a required condition that is not met blocks the rule', () {
      final cocc = [
        for (final r in seedRules)
          if (r['code'] == 'coccidiosis')
            Rule.fromRow({'code': r['code'], 'name_ar': r['name_ar'], 'severity': r['severity'], 'body_json': jsonEncode(r['body'])})
      ].single;
      final eng = InferenceEngine([cocc]);
      final facts = {'age_days': 50, 'weight_loss': true, 'adg_g': 10.0, 'pot_belly': true, 'perineal_soiling': true, 'nec_liver_white_nodules': true};
      expect(eng.evaluate({...facts, 'diarrhea': false}), isEmpty);
      expect(eng.undetermined({...facts, 'diarrhea': false}), isEmpty);
      expect(eng.evaluate({...facts, 'diarrhea': true}), hasLength(1));
      expect(eng.undetermined(facts), hasLength(1)); // diarrhoea unknown → ask for it
    });
  });

  group('v2.0: business, outbreak, QR, encryption', () {
    test('price trend over 30 days', () {
      final t = priceTrend([
        PricePoint(DateTime(2026, 10, 1), 10),
        PricePoint(DateTime(2026, 10, 25), 12),
        PricePoint(DateTime(2026, 11, 20), 11),
      ])!;
      expect(t.latest, 11);
      expect(t.changePct, closeTo(10, 1e-9)); // vs 10 on 1 Oct (last point ≥30 d before 20 Nov)
      expect([t.min, t.max], [10, 12]);
      expect(priceTrend([]), isNull);
      expect(marginPerKg(12, 9.5), closeTo(2.5, 1e-12));
    });
    test('production plan works backwards from delivery', () {
      final r = planProduction(PlanInput(
        targetKg: 240,
        deliveryDate: DateTime(2026, 6, 30),
        marketWeightKg: 2.4,
        bornAlivePerLitter: 8,
        preWeaningSurvival: 0.85,
        fatteningSurvival: 0.92,
        kindlingRate: 0.75,
      ))!;
      // 100 head; 8*0.85*0.92 = 6.256 per litter -> 16 litters -> 22 matings
      expect(r.rabbitsToSell, 100);
      expect(r.litters, 16);
      expect(r.matings, 22);
      expect(r.weaningDate, DateTime(2026, 5, 19));
      expect(r.kindlingDate, DateTime(2026, 4, 14));
      expect(r.matingDate, DateTime(2026, 3, 14));
      expect(planProduction(PlanInput(targetKg: 1, deliveryDate: DateTime(2026), marketWeightKg: 2, bornAlivePerLitter: 0,
          preWeaningSurvival: 1, fatteningSurvival: 1, kindlingRate: 1)), isNull);
    });
    test('sales balance and invoice numbers', () {
      final b = saleBalance([
        {'total': 100.0, 'paid': 60.0, 'status': 'delivered'},
        {'total': 50.0, 'paid': 50.0, 'status': 'delivered'},
        {'total': 999.0, 'paid': 0.0, 'status': 'cancelled'},
      ]);
      expect([b.total, b.paid, b.due], [150, 110, 40]);
      expect(b.settled, isFalse);
      expect(invoiceNumber(2026, 7), 'AME-2026-0007');
    });
    test('outbreak clusters need several cages and recent dates', () {
      final now = DateTime(2026, 12, 1);
      final ev = [
        CaseEvent(DateTime(2026, 11, 29), 'A', 'A1'),
        CaseEvent(DateTime(2026, 11, 30), 'A', 'A2', death: true),
        CaseEvent(DateTime(2026, 12, 1), 'A', 'A2'),
        CaseEvent(DateTime(2026, 11, 30), 'B', 'B1'),
        CaseEvent(DateTime(2026, 11, 30), 'B', 'B1'),
        CaseEvent(DateTime(2026, 11, 30), 'B', 'B1'), // one cage only
        CaseEvent(DateTime(2026, 10, 1), 'C', 'C1'),
        CaseEvent(DateTime(2026, 10, 1), 'C', 'C2'),
        CaseEvent(DateTime(2026, 10, 2), 'C', 'C3'), // too old
      ];
      final c = detectClusters(ev, now);
      expect(c.map((x) => x.section), ['A']);
      expect([c.first.cases, c.first.deaths, c.first.cages], [3, 1, 2]);
    });
    test('farm ranking respects lower-is-better KPIs', () {
      final r = rankFarms([
        const FarmKpi('x', {'mortality30': 2.0, 'bornAlive': 7.0}),
        const FarmKpi('y', {'mortality30': 5.0, 'bornAlive': 8.0}),
        const FarmKpi('z', {'mortality30': null, 'bornAlive': 6.0}),
      ], {'mortality30'});
      expect(r['mortality30'], {'x': 1, 'y': 2});
      expect(r['bornAlive'], {'y': 1, 'x': 2, 'z': 3});
    });
    test('QR payloads', () {
      final q = parseFarmQr('AME-RSF:rabbit:12:D-7')!;
      expect([q.kind, q.id, q.label], ['rabbit', 12, 'D-7']);
      expect(parseFarmQr('AME-RSF:cage:3:A:1')!.label, 'A:1');
      expect(parseFarmQr('https://example.com'), isNull);
      expect(parseFarmQr('AME-RSF:rabbit:x:1'), isNull);
      expect(parseFarmQr(null), isNull);
    });
    test('PBKDF2-HMAC-SHA256 matches RFC/Python vectors', () {
      String hex(List<int> b) => b.map((e) => e.toRadixString(16).padLeft(2, '0')).join();
      expect(hex(CryptoBox.pbkdf2(utf8.encode('password'), utf8.encode('salt'), 2, 32)),
          'ae4d0c95af6b46d32d0adff928f06dd02a303f8ef3c251dfd6e2d85a95474c43');
      expect(hex(CryptoBox.pbkdf2(utf8.encode('password'), utf8.encode('salt'), 4096, 40)),
          'c5e478d59288c841aa530db6845c4c8d962893a001ce4e11a4963873aa98134af7ad98c1b458ce3f');
    });
    test('AES-GCM backup encryption round trip and tamper detection', () {
      final plain = utf8.encode('{"format":"x","tables":{}}');
      final enc = CryptoBox.encrypt(plain, 'correct horse', iters: 1000);
      expect(CryptoBox.isEncrypted(enc), isTrue);
      expect(CryptoBox.isEncrypted(plain), isFalse);
      expect(utf8.decode(CryptoBox.decrypt(enc, 'correct horse', iters: 1000)), utf8.decode(plain));
      expect(() => CryptoBox.decrypt(enc, 'wrong', iters: 1000), throwsArgumentError);
      final bad = Uint8List.fromList(enc)..[enc.length - 1] ^= 1;
      expect(() => CryptoBox.decrypt(bad, 'correct horse', iters: 1000), throwsArgumentError);
    });
  });
}
