import 'dart:convert';
import 'dart:typed_data';

import '../core/repo.dart';
import '../engines/inference.dart';
import 'ai_provider.dart';

/// Signs that can be judged from photos / short clips. Only these keys are
/// accepted from a model reply; everything else is discarded.
const visualFactKeys = <String>[
  'nasal_discharge',
  'eye_discharge',
  'eyelid_swelling',
  'epistaxis',
  'drooling',
  'head_tilt',
  'ear_crusts',
  'skin_crusts',
  'alopecia',
  'skin_nodules',
  'visible_wound',
  'sore_hocks',
  'genital_swelling',
  'abdominal_distension',
  'pot_belly',
  'perineal_soiling',
  'hunched_posture',
  'rapid_breathing',
  'jaundice',
];

class VisionObservation {
  final String fact;
  final bool? present; // null = cannot be judged from the images
  final String evidence;
  const VisionObservation(this.fact, this.present, this.evidence);
  Map<String, dynamic> toJson() => {'fact': fact, 'present': present, 'evidence': evidence};
}

class VisionAiResult {
  final String imageQuality; // good | fair | poor | unknown
  final String description;
  final String limitations;
  final List<VisionObservation> observations;
  final String model;
  final String raw;
  const VisionAiResult(this.imageQuality, this.description, this.limitations, this.observations, this.model, this.raw);

  bool get parsed => observations.isNotEmpty || description.isNotEmpty;

  Map<String, dynamic> toJson() => {
        'image_quality': imageQuality,
        'description': description,
        'limitations': limitations,
        'observations': [for (final o in observations) o.toJson()],
        'model': model,
      };
}

/// Builds the instruction sent with the images. The model is asked to
/// describe only what is visible — never to diagnose or give probabilities.
String buildVisionPrompt({required bool ar, String context = ''}) {
  final facts = [for (final k in visualFactKeys) '- $k: ${FactCatalog.facts[k]?[2] ?? k}'].join('\n');
  return '''You are assisting a rabbit farmer. Look ONLY at what is visible in the attached image(s) of a rabbit.
Do NOT diagnose a disease, do NOT give probabilities, percentages or treatments.
For each sign below answer present=true, present=false, or present=null when it cannot be judged from these images
(wrong angle, blur, area not visible). Give the visual evidence in one short sentence.
Signs:
$facts
${context.isEmpty ? '' : 'Context recorded by the farmer (measurements, not opinions): $context\n'}
Reply with ONE JSON object and nothing else:
{"image_quality":"good|fair|poor","description":"what is visible, 2-4 sentences",
 "observations":[{"fact":"<one of the keys above>","present":true|false|null,"evidence":"..."}],
 "limitations":"what could not be assessed and why"}
Write "description", "evidence" and "limitations" in ${ar ? 'Arabic' : 'English'}.''';
}

/// Tolerant parser: accepts the JSON alone, inside ``` fences, or surrounded by
/// text. Unknown facts and non-boolean answers are dropped.
VisionAiResult parseVisionReply(String text, {String model = ''}) {
  Map<String, dynamic>? j;
  final start = text.indexOf('{');
  final end = text.lastIndexOf('}');
  if (start >= 0 && end > start) {
    try {
      final d = jsonDecode(text.substring(start, end + 1));
      if (d is Map) j = Map<String, dynamic>.from(d);
    } catch (_) {}
  }
  if (j == null) return VisionAiResult('unknown', '', '', const [], model, text);
  final obs = <VisionObservation>[];
  final seen = <String>{};
  final list = j['observations'];
  if (list is List) {
    for (final o in list) {
      if (o is! Map) continue;
      final f = o['fact'];
      if (f is! String || !visualFactKeys.contains(f) || !seen.add(f)) continue;
      final pr = o['present'];
      obs.add(VisionObservation(f, pr is bool ? pr : null, '${o['evidence'] ?? ''}'.trim()));
    }
  }
  final q = '${j['image_quality'] ?? 'unknown'}';
  return VisionAiResult(
    const ['good', 'fair', 'poor'].contains(q) ? q : 'unknown',
    '${j['description'] ?? ''}'.trim(),
    '${j['limitations'] ?? ''}'.trim(),
    obs,
    model,
    text,
  );
}

class VisionAi {
  static const system = 'You describe visible signs in photos of farmed rabbits for a decision-support app. '
      'You never diagnose, never estimate probabilities and never recommend medicines. Output strict JSON.';

  /// Sends [jpegs] (already shown to and approved by the user) and stores the
  /// result in `media` (kind = ai_vision) for later expert review.
  static Future<VisionAiResult> analyze(List<Uint8List> jpegs,
      {required bool ar, String context = '', String? photoPath, int? rabbitId}) async {
    final model = await AiProvider.model();
    final text = await AiProvider.vision(system, buildVisionPrompt(ar: ar, context: context), jpegs);
    final r = parseVisionReply(text, model: model);
    await Repo.i.insert('media', {
      'ts': DateTime.now().toIso8601String(),
      'path': photoPath,
      'kind': 'ai_vision',
      'rabbit_id': rabbitId,
      'exam_json': jsonEncode(r.toJson()),
      'notes': '${await AiProvider.provider()}:$model • ${jpegs.length} image(s)',
    });
    return r;
  }
}
