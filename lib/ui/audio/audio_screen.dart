import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:record/record.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/app_state.dart';
import '../../core/i18n.dart';
import '../../core/repo.dart';
import '../../core/theme.dart';
import '../../engines/audio_analysis.dart';
import '../../services/model_runner.dart';
import '../vision/ai_review_screen.dart';
import '../widgets/common.dart';

const audioLabels = <String, List<String>>{
  'sneeze': ['عطس', 'Sneeze'],
  'abnormal_breathing': ['تنفس غير طبيعي', 'Abnormal breathing'],
  'teeth_grinding': ['صرير الأسنان', 'Teeth grinding'],
  'pain': ['صوت ألم محتمل', 'Possible pain vocalisation'],
  'fear': ['خوف (ضرب الأرض)', 'Fear (thumping)'],
  'distress': ['ضيق', 'Distress'],
  'environment': ['ضوضاء بيئية', 'Environmental noise'],
  'unusual': ['صوت غير معتاد', 'Unusual sound'],
  'normal': ['طبيعي', 'Normal'],
};

class AudioScreen extends StatefulWidget {
  const AudioScreen({super.key});
  @override
  State<AudioScreen> createState() => _AudioScreenState();
}

class _AudioScreenState extends State<AudioScreen> {
  static const sampleRate = 16000;
  static const maxSeconds = 300;
  final _rec = AudioRecorder();
  StreamSubscription<Uint8List>? _sub;
  final _buf = BytesBuilder(copy: false);
  bool recording = false;
  double level = -120;
  final List<double> levels = [];
  DateTime? started;
  List<DbRow> clips = [];
  String? error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    clips = await Repo.i.query('audio_clips', orderBy: 'id DESC', limit: 100);
    if (mounted) setState(() {});
  }

  Future<void> _start() async {
    try {
      if (!await _rec.hasPermission()) {
        setState(() => error = context.tr('لم يُمنح إذن الميكروفون', 'Microphone permission denied'));
        return;
      }
      _buf.clear();
      levels.clear();
      final stream = await _rec.startStream(const RecordConfig(encoder: AudioEncoder.pcm16bits, sampleRate: sampleRate, numChannels: 1));
      started = DateTime.now();
      _sub = stream.listen((chunk) {
        _buf.add(chunk);
        final pcm = AudioAnalyzer.bytesToPcm(chunk);
        final s = AudioAnalyzer.frameStats(pcm);
        level = s.rmsDb;
        levels.add(s.rmsDb);
        if (levels.length > 150) levels.removeAt(0);
        if (_buf.length >= maxSeconds * sampleRate * 2) _stop();
        if (mounted) setState(() {});
      });
      setState(() {
        recording = true;
        error = null;
      });
    } catch (e, st) {
      await Repo.i.logError('audio.start', e, st);
      setState(() => error = '$e');
    }
  }

  Future<void> _stop() async {
    if (!recording) return;
    recording = false;
    await _rec.stop();
    await _sub?.cancel();
    _sub = null;
    final bytes = _buf.takeBytes();
    if (bytes.length < sampleRate) {
      if (mounted) setState(() {});
      return;
    }
    final pcm = AudioAnalyzer.bytesToPcm(bytes);
    final events = AudioAnalyzer.detectEvents(pcm, sampleRate);
    final overall = AudioAnalyzer.frameStats(pcm);
    final dir = await getApplicationDocumentsDirectory();
    final path = p.join(dir.path, 'audio', 'clip_${DateTime.now().millisecondsSinceEpoch}.wav');
    await Directory(p.dirname(path)).create(recursive: true);
    await File(path).writeAsBytes(AudioAnalyzer.wav(pcm, sampleRate));
    await Repo.i.insert('audio_clips', {
      'ts': (started ?? DateTime.now()).toIso8601String(),
      'path': path,
      'duration_s': pcm.length / sampleRate,
      'rms_db': overall.rmsDb,
      'peak_db': overall.peakDb,
      'events_json': jsonEncode([for (final e in events) e.toJson()]),
    }, audit: false);
    _load();
  }

  @override
  void dispose() {
    _sub?.cancel();
    _rec.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dur = started == null || !recording ? 0 : DateTime.now().difference(started!).inSeconds;
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('تحليل الأصوات', 'Audio analysis'))),
      body: ListView(padding: const EdgeInsets.all(12), children: [
        InfoBanner(
            context.tr(
                'يقيس التطبيق مستوى الصوت ويكتشف الأحداث الصوتية ويستخرج خصائصها (المدة، الشدة، التردد). لا يوجد نموذج تصنيف مدرب في هذا الإصدار، لذلك تُعرض الأحداث "غير مصنفة" إلى أن يصنفها المستخدم أو البيطري. لا يُستنتج الجوع أو العطش أو المرض من الصوت وحده. التسجيل لا يبدأ إلا بضغطك.',
                'The app measures sound level, detects acoustic events and extracts features (duration, level, frequency). No trained classifier in this version — events stay "unclassified" until a user/vet labels them. Hunger, thirst or disease are never inferred from sound alone. Recording starts only when you press it.'),
            color: AppColors.grey),
        if (error != null) InfoBanner(error!, color: AppColors.danger),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(children: [
              Text(recording ? '● ${context.tr('جارٍ التسجيل', 'Recording')} $dur s / $maxSeconds s' : context.tr('متوقف', 'Stopped'),
                  style: TextStyle(color: recording ? AppColors.danger : null, fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              LinearProgressIndicator(value: ((level + 90) / 90).clamp(0.0, 1.0).toDouble(), minHeight: 12),
              Text('${level.toStringAsFixed(1)} dBFS ${context.tr('(غير معاير كـ dB SPL)', '(not calibrated dB SPL)')}', style: const TextStyle(fontSize: 12)),
              SimpleChart(values: List.of(levels), height: 80),
              const SizedBox(height: 8),
              recording
                  ? FilledButton.icon(onPressed: _stop, icon: const Icon(Icons.stop), label: Text(context.tr('إيقاف وتحليل', 'Stop & analyse')))
                  : FilledButton.icon(onPressed: _start, icon: const Icon(Icons.mic), label: Text(context.tr('بدء التسجيل', 'Start recording'))),
            ]),
          ),
        ),
        SectionTitle(context.tr('التسجيلات (قاعدة بيانات تدريبية)', 'Recordings (training dataset)')),
        if (clips.isEmpty) EmptyState(context.tr('لا توجد تسجيلات', 'No recordings')),
        for (final c in clips)
          Builder(builder: (_) {
            final ev = (jsonDecode(c['events_json'] as String? ?? '[]') as List).cast<Map<String, dynamic>>();
            final labeled = ev.where((e) => e['label'] != null).length;
            return Card(
              child: ListTile(
                leading: const Icon(Icons.graphic_eq),
                title: Text('${(c['ts'] as String).replaceFirst('T', ' ').substring(0, 16)} • ${fmt(Repo.d(c['duration_s']), digits: 0)} s'),
                subtitle: Text('${ev.length} ${context.tr('حدث', 'events')} • ${context.tr('مصنف', 'labelled')} $labeled • RMS ${fmt(Repo.d(c['rms_db']))} dBFS'),
                onTap: () async {
                  await Navigator.push(context, MaterialPageRoute(builder: (_) => ClipDetail(id: c['id'] as int)));
                  _load();
                },
              ),
            );
          }),
      ]),
    );
  }
}

class ClipDetail extends StatefulWidget {
  final int id;
  const ClipDetail({super.key, required this.id});
  @override
  State<ClipDetail> createState() => _ClipDetailState();
}

class _ClipDetailState extends State<ClipDetail> {
  DbRow? c;
  List<Map<String, dynamic>> ev = [];
  List<ModelMeta> models = [];
  ModelMeta? usedModel;
  List<ModelPrediction>? preds;
  String? modelError;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    c = await Repo.i.get('audio_clips', widget.id);
    ev = (jsonDecode(c?['events_json'] as String? ?? '[]') as List).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    models = await ModelRunner.validated('audio_classification');
    if (mounted) setState(() {});
  }

  Future<void> _classify(ModelMeta m) async {
    setState(() {
      modelError = null;
      preds = null;
    });
    try {
      final (pcm, rate) = AudioAnalyzer.readWav(await File(c!['path'] as String).readAsBytes());
      final r = ModelRunner.classifyAudio(m, pcm, rate);
      setState(() {
        usedModel = m;
        preds = r;
      });
      await Repo.i.update('audio_clips', widget.id, {
        'notes': 'model ${m.name}: ${r.map((x) => '${x.label}=${x.score.toStringAsFixed(2)}').join(', ')}',
      });
    } catch (e, st) {
      await Repo.i.logError('audio.model', e, st);
      setState(() => modelError = '$e');
    }
  }

  Future<void> _label(int i) async {
    final st = context.read<AppState>();
    final l = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(title: Text(context.tr('تصنيف الحدث', 'Label event')), children: [
        for (final e in audioLabels.entries)
          SimpleDialogOption(onPressed: () => Navigator.pop(ctx, e.key), child: Text(context.isAr ? e.value[0] : e.value[1])),
      ]),
    );
    if (l == null) return;
    ev[i]['label'] = l;
    ev[i]['labeled_by'] = '${st.userName} (${st.role})';
    final counts = <String, int>{};
    for (final e in ev) {
      final x = e['label'] as String?;
      if (x != null) counts[x] = (counts[x] ?? 0) + 1;
    }
    final main = counts.entries.isEmpty ? null : (counts.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).first.key;
    await Repo.i.update('audio_clips', widget.id, {'events_json': jsonEncode(ev), 'label': main, 'labeled_by': '${st.userName} (${st.role})'});
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final x = c;
    if (x == null) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    final ar = context.isAr;
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('تسجيل صوتي', 'Recording')), actions: [
        IconButton(
            tooltip: context.tr('مشاركة/فتح الملف للاستماع', 'Share/open file to listen'),
            icon: const Icon(Icons.share),
            onPressed: () => Share.shareXFiles([XFile(x['path'] as String)])),
        IconButton(
            icon: const Icon(Icons.delete_outline),
            onPressed: () async {
              if (!await confirm(context, context.tr('حذف التسجيل؟', 'Delete recording?'))) return;
              try {
                await File(x['path'] as String).delete();
              } catch (_) {}
              await Repo.i.delete('audio_clips', widget.id);
              if (context.mounted) Navigator.pop(context);
            }),
      ]),
      body: ListView(padding: const EdgeInsets.all(12), children: [
        Text('${x['path']}', style: const TextStyle(fontSize: 11)),
        Text('${context.tr('المدة', 'Duration')} ${fmt(Repo.d(x['duration_s']))} s • RMS ${fmt(Repo.d(x['rms_db']))} dBFS • ${context.tr('القمة', 'Peak')} ${fmt(Repo.d(x['peak_db']))} dBFS'),
        InfoBanner(context.tr('للاستماع: زر المشاركة يفتح الملف في مشغل الصوت. صنّف كل حدث بعد الاستماع إليه.', 'To listen: the share button opens the file in a player. Label each event after listening.'),
            color: AppColors.grey),
        for (final m in models)
          OutlinedButton.icon(
              onPressed: () => _classify(m),
              icon: const Icon(Icons.memory),
              label: Text('${context.tr('تصنيف بالنموذج المحلي', 'Classify with on-device model')}: ${m.name}')),
        if (modelError != null) InfoBanner(modelError!, color: AppColors.danger),
        if (preds != null && usedModel != null) ModelResultCard(meta: usedModel!, predictions: preds!),
        if (models.isEmpty)
          Text(
              context.tr('لا يوجد نموذج تصنيف صوتي متحقق منه. يمكن للمالك استيراده من الكاميرا ← النماذج.',
                  'No validated audio model. The owner can import one in Camera → Models.'),
              style: const TextStyle(fontSize: 11)),
        if (ev.isEmpty) EmptyState(context.tr('لم تُكتشف أحداث فوق مستوى الضجيج', 'No events above noise floor')),
        for (var i = 0; i < ev.length; i++)
          ListTile(
            leading: CircleAvatar(child: Text('${i + 1}')),
            title: Text('${context.tr('عند', 'At')} ${(ev[i]['start_s'] as num).toStringAsFixed(2)} s • ${(ev[i]['duration_s'] as num).toStringAsFixed(2)} s • ${ev[i]['shape']}'),
            subtitle: Text('${context.tr('الذروة', 'Peak')} ${(ev[i]['peak_db'] as num).toStringAsFixed(1)} dBFS • ${context.tr('مركز الطيف', 'Centroid')} ${(ev[i]['centroid_hz'] as num).toStringAsFixed(0)} Hz • ZCR ${(ev[i]['zcr'] as num).toStringAsFixed(3)}\n'
                '${ev[i]['label'] == null ? context.tr('غير مصنف', 'Unclassified') : '${context.tr('التصنيف', 'Label')}: ${audioLabels[ev[i]['label']]?[ar ? 0 : 1] ?? ev[i]['label']} — ${ev[i]['labeled_by'] ?? ''}'}'),
            isThreeLine: true,
            trailing: IconButton(icon: const Icon(Icons.label), onPressed: () => _label(i)),
          ),
      ]),
    );
  }
}
