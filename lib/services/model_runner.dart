import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:tflite_flutter/tflite_flutter.dart';

import '../core/repo.dart';
import '../engines/frames.dart';

/// Metadata of an imported on-device model (TensorFlow Lite).
/// Stored in ai_models.validation as JSON:
/// {"labels":[...], "norm":"0_1|-1_1|uint8", "sample_rate":16000,
///  "accuracy":0.91, "test_size":400, "dataset":"...", "validated_by":"...",
///  "rabbit_specific":true, "fact_map":{"ear_mites":"ear_crusts"}}
class ModelMeta {
  final int id;
  final String name;
  final String task;
  final String path;
  final String status;
  final List<String> labels;
  final String norm;
  final int sampleRate;
  final double? accuracy;
  final int? testSize;
  final String dataset;
  final String validatedBy;
  final bool rabbitSpecific;
  final Map<String, String> factMap;
  const ModelMeta({
    required this.id,
    required this.name,
    required this.task,
    required this.path,
    required this.status,
    required this.labels,
    this.norm = '0_1',
    this.sampleRate = 16000,
    this.accuracy,
    this.testSize,
    this.dataset = '',
    this.validatedBy = '',
    this.rabbitSpecific = false,
    this.factMap = const {},
  });

  bool get validated => status == 'validated';

  factory ModelMeta.fromRow(DbRow r) {
    Map<String, dynamic> v = {};
    try {
      final d = jsonDecode((r['validation'] as String?) ?? '{}');
      if (d is Map) v = Map<String, dynamic>.from(d);
    } catch (_) {}
    return ModelMeta(
      id: r['id'] as int,
      name: (r['name'] as String?) ?? '',
      task: (r['task'] as String?) ?? '',
      path: (r['path'] as String?) ?? '',
      status: (r['status'] as String?) ?? 'not_validated',
      labels: (v['labels'] as List?)?.map((e) => '$e').toList() ?? const [],
      norm: (v['norm'] as String?) ?? '0_1',
      sampleRate: (v['sample_rate'] as num?)?.toInt() ?? 16000,
      accuracy: (v['accuracy'] as num?)?.toDouble(),
      testSize: (v['test_size'] as num?)?.toInt(),
      dataset: (v['dataset'] as String?) ?? '',
      validatedBy: (v['validated_by'] as String?) ?? '',
      rabbitSpecific: v['rabbit_specific'] == true,
      factMap: (v['fact_map'] as Map?)?.map((k, val) => MapEntry('$k', '$val')) ?? const {},
    );
  }
}

class ModelPrediction {
  final String label;
  final double score; // the model's own output for this label
  final String? fact;
  const ModelPrediction(this.label, this.score, this.fact);
}

class ModelRunner {
  /// Models allowed in normal use: status 'validated' only.
  static Future<List<ModelMeta>> validated(String task) async => [
        for (final r in await Repo.i.query('ai_models', where: "task = ? AND status = 'validated'", args: [task]))
          ModelMeta.fromRow(r)
      ];

  static Interpreter _open(ModelMeta m) {
    if (m.path.isEmpty || !File(m.path).existsSync()) throw StateError('model file missing: ${m.path}');
    if (m.labels.isEmpty) throw StateError('model has no labels');
    return Interpreter.fromFile(File(m.path));
  }

  static List<double> _scores(Interpreter it, Object input) {
    final outT = it.getOutputTensor(0);
    final n = outT.shape.fold<int>(1, (a, b) => a * b);
    final isInt = outT.type == TensorType.uint8 || outT.type == TensorType.int8;
    final Object out = outT.shape.length == 2
        ? [isInt ? List<int>.filled(n, 0) : List<double>.filled(n, 0)]
        : (isInt ? List<int>.filled(n, 0) : List<double>.filled(n, 0));
    it.run(input, out);
    final flat = (outT.shape.length == 2 ? (out as List).first : out) as List;
    return [
      for (final v in flat)
        outT.type == TensorType.uint8 ? (v as num) / 255.0 : (outT.type == TensorType.int8 ? ((v as num) + 128) / 255.0 : (v as num).toDouble())
    ];
  }

  static List<ModelPrediction> _top(ModelMeta m, List<double> s, int k) {
    if (s.length != m.labels.length) {
      throw StateError('labels (${m.labels.length}) do not match model outputs (${s.length})');
    }
    return [for (final i in topK(s, k)) ModelPrediction(m.labels[i], s[i], m.factMap[m.labels[i]])];
  }

  /// Image classification. Input tensor must be [1, h, w, 3].
  static List<ModelPrediction> classifyImage(ModelMeta m, img.Image im, {int k = 3}) {
    final it = _open(m);
    try {
      final shape = it.getInputTensor(0).shape;
      if (shape.length != 4 || shape[3] != 3) throw StateError('unsupported input shape $shape (need [1,h,w,3])');
      final input = imageToTensor(im, shape[1], shape[2], it.getInputTensor(0).type == TensorType.uint8 ? 'uint8' : m.norm);
      return _top(m, _scores(it, input), k);
    } finally {
      it.close();
    }
  }

  /// Audio classification on raw waveform windows (e.g. YAMNet: 15600 samples
  /// at 16 kHz). Scores are averaged over all full windows of the clip.
  static List<ModelPrediction> classifyAudio(ModelMeta m, Int16List pcm, int sampleRate, {int k = 3}) {
    if (sampleRate != m.sampleRate) {
      throw StateError('clip is $sampleRate Hz but the model expects ${m.sampleRate} Hz');
    }
    final it = _open(m);
    try {
      final shape = it.getInputTensor(0).shape;
      final win = shape.fold<int>(1, (a, b) => a * b);
      if (pcm.length < win) throw StateError('clip shorter than the model window ($win samples)');
      List<double>? sum;
      var n = 0;
      for (var start = 0; start + win <= pcm.length; start += win) {
        final w = List<double>.generate(win, (i) => pcm[start + i] / 32768.0);
        final input = shape.length == 2 ? [w] : w;
        final s = _scores(it, input);
        sum = sum == null ? s : [for (var i = 0; i < s.length; i++) sum[i] + s[i]];
        n++;
        if (n >= 20) break; // cap work on long clips
      }
      return _top(m, [for (final v in sum!) v / n], k);
    } finally {
      it.close();
    }
  }
}
