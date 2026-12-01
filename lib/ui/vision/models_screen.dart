import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:tflite_flutter/tflite_flutter.dart';

import '../../core/app_state.dart';
import '../../core/i18n.dart';
import '../../core/repo.dart';
import '../../core/theme.dart';
import '../../engines/audio_analysis.dart';
import '../../engines/frames.dart';
import '../../services/model_runner.dart';
import '../widgets/common.dart';
import 'ai_review_screen.dart';

const _tasks = {
  'disease_vision': ['رؤية — علامات ظاهرة', 'Vision — visible signs'],
  'audio_classification': ['تصنيف صوتي', 'Audio classification'],
};

/// On-device model management: import (owner), validation record, trial run,
/// training-dataset export. Only models marked "validated" are used outside
/// this screen.
class ModelsPanel extends StatefulWidget {
  const ModelsPanel({super.key});
  @override
  State<ModelsPanel> createState() => _ModelsPanelState();
}

class _ModelsPanelState extends State<ModelsPanel> {
  List<DbRow> rows = [];
  String? trialName;
  List<ModelPrediction>? trial;
  ModelMeta? trialMeta;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    rows = await Repo.i.query('ai_models', orderBy: 'id DESC');
    if (mounted) setState(() {});
  }

  Future<String?> _pickFile() async {
    final r = await FilePicker.platform.pickFiles(type: FileType.any);
    return r?.files.single.path;
  }

  Future<void> _import() async {
    toast(context, context.tr('اختر ملف النموذج (.tflite)', 'Choose the model file (.tflite)'));
    final modelPath = await _pickFile();
    if (modelPath == null || !mounted) return;
    if (!modelPath.toLowerCase().endsWith('.tflite')) {
      toast(context, context.tr('الملف ليس .tflite', 'Not a .tflite file'), error: true);
      return;
    }
    toast(context, context.tr('اختر ملف التسميات (txt أو csv)', 'Choose the labels file (txt or csv)'));
    final labelsPath = await _pickFile();
    if (labelsPath == null || !mounted) return;
    final labels = parseLabels(await File(labelsPath).readAsString());
    final name = TextEditingController(text: p.basenameWithoutExtension(modelPath));
    final rate = TextEditingController(text: '16000');
    var task = 'disease_vision';
    var norm = '0_1';
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: Text(context.tr('استيراد نموذج', 'Import model')),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(controller: name, decoration: InputDecoration(labelText: context.tr('الاسم', 'Name'))),
              DropdownButtonFormField<String>(
                value: task,
                decoration: InputDecoration(labelText: context.tr('المهمة', 'Task')),
                items: [for (final e in _tasks.entries) DropdownMenuItem(value: e.key, child: Text(context.isAr ? e.value[0] : e.value[1]))],
                onChanged: (v) => set(() => task = v ?? task),
              ),
              if (task == 'disease_vision')
                DropdownButtonFormField<String>(
                  value: norm,
                  decoration: InputDecoration(labelText: context.tr('تطبيع الإدخال', 'Input normalisation')),
                  items: const [
                    DropdownMenuItem(value: '0_1', child: Text('0 … 1')),
                    DropdownMenuItem(value: '-1_1', child: Text('-1 … 1')),
                    DropdownMenuItem(value: 'uint8', child: Text('0 … 255 (uint8)')),
                  ],
                  onChanged: (v) => set(() => norm = v ?? norm),
                ),
              if (task == 'audio_classification')
                TextField(
                    controller: rate,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(labelText: context.tr('معدل العينة (Hz)', 'Sample rate (Hz)'))),
              const SizedBox(height: 8),
              Text('${labels.length} ${context.tr('تسمية', 'labels')}'),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: Text(context.tr('إلغاء', 'Cancel'))),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(context.tr('استيراد', 'Import'))),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    // Structural check: the model must load and its output size must match the labels.
    try {
      final it = Interpreter.fromFile(File(modelPath));
      final out = it.getOutputTensor(0).shape.fold<int>(1, (a, b) => a * b);
      final inShape = it.getInputTensor(0).shape;
      it.close();
      if (out != labels.length) {
        throw StateError('${context.tr('عدد مخرجات النموذج', 'Model outputs')} $out ≠ ${context.tr('عدد التسميات', 'labels')} ${labels.length}');
      }
      if (task == 'disease_vision' && (inShape.length != 4 || inShape[3] != 3)) {
        throw StateError('${context.tr('شكل الإدخال غير مدعوم', 'Unsupported input shape')} $inShape');
      }
    } catch (e) {
      if (mounted) toast(context, '${context.tr('رُفض النموذج', 'Model rejected')}: $e', error: true);
      return;
    }
    final dir = await getApplicationDocumentsDirectory();
    final dest = p.join(dir.path, 'models', '${DateTime.now().millisecondsSinceEpoch}_${p.basename(modelPath)}');
    await Directory(p.dirname(dest)).create(recursive: true);
    await File(modelPath).copy(dest);
    await Repo.i.insert('ai_models', {
      'name': name.text.trim().isEmpty ? p.basename(modelPath) : name.text.trim(),
      'task': task,
      'format': 'tflite',
      'path': dest,
      'version': '1',
      'status': 'not_validated',
      'validation': jsonEncode({'labels': labels, 'norm': norm, 'sample_rate': int.tryParse(rate.text) ?? 16000}),
      'notes': 'imported ${DateTime.now().toIso8601String()}',
    });
    _load();
  }

  Future<void> _validate(DbRow r) async {
    final m = ModelMeta.fromRow(r);
    final acc = TextEditingController(text: m.accuracy == null ? '' : (m.accuracy! * 100).toStringAsFixed(1));
    final n = TextEditingController(text: m.testSize?.toString() ?? '');
    final ds = TextEditingController(text: m.dataset);
    final by = TextEditingController(text: m.validatedBy);
    final fm = TextEditingController(text: m.factMap.entries.map((e) => '${e.key}=${e.value}').join('\n'));
    var rabbit = m.rabbitSpecific;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: Text(context.tr('تسجيل نتائج التحقق', 'Record validation results')),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text(
                  context.tr('أدخل نتائج اختبار النموذج على بيانات مستقلة لم يُدرَّب عليها. لا تعتمد نموذجاً دون اختبار.',
                      'Enter the results of testing the model on independent data it was not trained on. Do not approve an untested model.'),
                  style: const TextStyle(fontSize: 12)),
              TextField(controller: acc, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: context.tr('الدقة على بيانات الاختبار %', 'Test accuracy %'))),
              TextField(controller: n, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: context.tr('عدد عينات الاختبار', 'Number of test samples'))),
              TextField(controller: ds, decoration: InputDecoration(labelText: context.tr('وصف بيانات الاختبار ومصدرها', 'Test data description & source'))),
              TextField(controller: by, decoration: InputDecoration(labelText: context.tr('تحقق منه (الاسم/الجهة)', 'Validated by (name/organisation)'))),
              SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: rabbit,
                  title: Text(context.tr('مدرب ومختبر على الأرانب', 'Trained & tested on rabbits')),
                  onChanged: (v) => set(() => rabbit = v)),
              TextField(
                  controller: fm,
                  maxLines: 4,
                  decoration: InputDecoration(
                      labelText: context.tr('ربط التسميات بالعلامات (label=fact لكل سطر، اختياري)', 'Label → sign mapping (label=fact per line, optional)'))),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: Text(context.tr('إلغاء', 'Cancel'))),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(context.tr('اعتماد النموذج', 'Approve model'))),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    final a = double.tryParse(acc.text.replaceAll(',', '.'));
    final size = int.tryParse(n.text);
    if (a == null || a <= 0 || a > 100 || size == null || size < 30 || by.text.trim().isEmpty || ds.text.trim().isEmpty) {
      toast(
          context,
          context.tr('أكمل الدقة (0–100)، وعدد اختبار لا يقل عن 30 عينة، ووصف البيانات، واسم من تحقق',
              'Complete accuracy (0–100), at least 30 test samples, data description and validator'),
          error: true);
      return;
    }
    final map = <String, String>{};
    for (final line in fm.text.split('\n')) {
      final i = line.indexOf('=');
      if (i > 0) map[line.substring(0, i).trim()] = line.substring(i + 1).trim();
    }
    final v = jsonDecode((r['validation'] as String?) ?? '{}') as Map<String, dynamic>;
    v.addAll({
      'accuracy': a / 100,
      'test_size': size,
      'dataset': ds.text.trim(),
      'validated_by': by.text.trim(),
      'rabbit_specific': rabbit,
      'fact_map': map,
      'validated_at': DateTime.now().toIso8601String(),
    });
    await Repo.i.update('ai_models', r['id'] as int, {'validation': jsonEncode(v), 'status': 'validated'});
    _load();
  }

  Future<void> _trial(DbRow r) async {
    final m = ModelMeta.fromRow(r);
    try {
      final f = await _pickFile();
      if (f == null) return;
      List<ModelPrediction> res;
      if (m.task == 'audio_classification') {
        final (pcm, rate) = AudioAnalyzer.readWav(await File(f).readAsBytes());
        res = ModelRunner.classifyAudio(m, pcm, rate);
      } else {
        final d = img.decodeImage(await File(f).readAsBytes());
        if (d == null) throw StateError('decode');
        res = ModelRunner.classifyImage(m, d);
      }
      setState(() {
        trialMeta = m;
        trial = res;
      });
    } catch (e) {
      if (mounted) toast(context, '$e', error: true);
    }
  }

  /// Exports photos + exam facts and labelled audio for model training.
  Future<void> _exportDataset() async {
    final arch = Archive();
    final manifest = <Map<String, dynamic>>[];
    for (final c in await Repo.i.query('health_cases', where: 'photo_path IS NOT NULL', orderBy: 'id')) {
      final f = File(c['photo_path'] as String);
      if (!f.existsSync()) continue;
      final bytes = await f.readAsBytes();
      final name = 'images/case_${c['id']}${p.extension(f.path)}';
      arch.addFile(ArchiveFile(name, bytes.length, bytes));
      manifest.add({
        'file': name,
        'type': 'image',
        'facts': jsonDecode((c['facts_json'] as String?) ?? '{}'),
        'diagnosis': c['diagnosis'],
        'confirmed_by_vet': c['confirmed_by_vet'] == 1,
        'necropsy': c['necropsy'] == 1,
      });
    }
    for (final a in await Repo.i.query('audio_clips', where: 'label IS NOT NULL', orderBy: 'id')) {
      final f = File(a['path'] as String);
      if (!f.existsSync()) continue;
      final bytes = await f.readAsBytes();
      final name = 'audio/clip_${a['id']}.wav';
      arch.addFile(ArchiveFile(name, bytes.length, bytes));
      manifest.add({
        'file': name,
        'type': 'audio',
        'label': a['label'],
        'labeled_by': a['labeled_by'],
        'events': jsonDecode((a['events_json'] as String?) ?? '[]'),
      });
    }
    if (manifest.isEmpty) {
      if (mounted) toast(context, context.tr('لا توجد حالات مصورة أو أصوات مصنفة بعد', 'No photo cases or labelled audio yet'), error: true);
      return;
    }
    final m = utf8.encode(const JsonEncoder.withIndent(' ').convert({
      'app': 'AME Rabbit Smart Farm',
      'exported_at': DateTime.now().toIso8601String(),
      'note': 'Labels are farmer/vet annotations. Use only vet-confirmed items as ground truth.',
      'items': manifest,
    }));
    arch.addFile(ArchiveFile('manifest.json', m.length, m));
    final zip = ZipEncoder().encode(arch)!;
    final dir = await getTemporaryDirectory();
    final out = File(p.join(dir.path, 'ame_training_dataset_${DateTime.now().millisecondsSinceEpoch}.zip'));
    await out.writeAsBytes(zip);
    await Repo.i.insert('audit_log', {
      'ts': DateTime.now().toIso8601String(),
      'user': Repo.i.currentUser,
      'action': 'dataset_export',
      'table_name': '*',
      'after_json': '${manifest.length} items',
    }, audit: false);
    await Share.shareXFiles([XFile(out.path)], text: 'AME training dataset (${manifest.length} items)');
  }

  @override
  Widget build(BuildContext context) {
    final st = context.watch<AppState>();
    return ListView(padding: const EdgeInsets.all(12), children: [
      InfoBanner(
          context.tr(
              'لا يُضمَّن نموذج جاهز لأنه لا يوجد نموذج أمراض أرانب مدرب ومختبر علناً. يمكن للمالك استيراد نموذج TensorFlow Lite (صور أو صوت)، ولا يُستخدم إلا بعد تسجيل نتائج اختباره واعتماده. لتصنيف الأصوات العامة يمكن استيراد YAMNet (تسميات AudioSet) مع العلم أنه غير مدرب على الأرانب.',
              'No model is bundled because no trained & tested rabbit-disease model is publicly available. The owner can import a TensorFlow Lite model (image or audio); it is used only after its test results are recorded and it is approved. For general sounds YAMNet (AudioSet labels) can be imported, noting it is not trained on rabbits.'),
          color: AppColors.grey),
      if (st.isOwner)
        FilledButton.icon(onPressed: _import, icon: const Icon(Icons.upload_file), label: Text(context.tr('استيراد نموذج (.tflite)', 'Import model (.tflite)'))),
      const SizedBox(height: 8),
      if (rows.isEmpty) EmptyState(context.tr('لا توجد نماذج مستوردة', 'No imported models'), icon: Icons.memory),
      for (final r in rows)
        Builder(builder: (_) {
          final m = ModelMeta.fromRow(r);
          final file = m.path.isNotEmpty && File(m.path).existsSync();
          return Card(
            child: Column(children: [
              ListTile(
                leading: Icon(m.validated ? Icons.verified : Icons.pending, color: m.validated ? AppColors.ok : AppColors.warning),
                title: Text(m.name),
                subtitle: Text([
                  _tasks[m.task]?[context.isAr ? 0 : 1] ?? m.task,
                  m.validated ? context.tr('معتمد', 'validated') : context.tr('غير متحقق منه — لا يُستخدم', 'not validated — not used'),
                  '${m.labels.length} ${context.tr('تسمية', 'labels')}',
                  if (m.accuracy != null) '${context.tr('الدقة', 'accuracy')} ${(m.accuracy! * 100).toStringAsFixed(1)}% / ${m.testSize}',
                  if (!file) context.tr('ملف النموذج غير موجود', 'model file missing'),
                ].join(' • ')),
              ),
              if (st.isOwner && file)
                OverflowBar(children: [
                  TextButton(onPressed: () => _trial(r), child: Text(context.tr('تشغيل تجريبي', 'Trial run'))),
                  TextButton(onPressed: () => _validate(r), child: Text(context.tr('نتائج التحقق والاعتماد', 'Validation & approval'))),
                  if (m.validated)
                    TextButton(
                        onPressed: () async {
                          await Repo.i.update('ai_models', m.id, {'status': 'not_validated'});
                          _load();
                        },
                        child: Text(context.tr('إلغاء الاعتماد', 'Revoke'))),
                  TextButton(
                      onPressed: () async {
                        if (!await confirm(context, context.tr('حذف النموذج؟', 'Delete model?'))) return;
                        try {
                          await File(m.path).delete();
                        } catch (_) {}
                        await Repo.i.delete('ai_models', m.id);
                        _load();
                      },
                      child: Text(context.tr('حذف', 'Delete'))),
                ]),
            ]),
          );
        }),
      if (trial != null && trialMeta != null) ModelResultCard(meta: trialMeta!, predictions: trial!, trial: !trialMeta!.validated),
      const Divider(height: 28),
      ListTile(
        leading: const Icon(Icons.dataset),
        title: Text(context.tr('تصدير قاعدة بيانات تدريبية', 'Export training dataset')),
        subtitle: Text(context.tr(
            'ملف ZIP بصور الحالات مع العلامات المسجلة والتشخيص وتأكيد البيطري، والأصوات المصنفة، لتدريب نموذج خاص بالأرانب لاحقاً.',
            'ZIP of case photos with recorded signs, diagnosis and vet confirmation, plus labelled audio — to train a rabbit-specific model later.')),
        trailing: const Icon(Icons.share),
        onTap: _exportDataset,
      ),
    ]);
  }
}
