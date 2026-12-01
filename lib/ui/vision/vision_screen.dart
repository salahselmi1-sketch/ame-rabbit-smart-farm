import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';

import '../../core/app_state.dart';
import '../../core/i18n.dart';
import '../../core/repo.dart';
import '../../core/theme.dart';
import '../../engines/image_analysis.dart';
import '../../engines/frames.dart';
import '../../services/incidents.dart';
import '../../services/model_runner.dart';
import '../health/health_screen.dart';
import '../widgets/common.dart';
import 'ai_review_screen.dart';
import 'models_screen.dart';

class VisionScreen extends StatelessWidget {
  const VisionScreen({super.key});
  @override
  Widget build(BuildContext context) => DefaultTabController(
        length: 3,
        child: Scaffold(
          appBar: AppBar(
            title: Text(context.tr('الكاميرا والرؤية الحاسوبية', 'Camera & computer vision')),
            bottom: TabBar(tabs: [
              Tab(text: context.tr('مراقبة مباشرة', 'Live monitor')),
              Tab(text: context.tr('تحليل صورة', 'Photo check')),
              Tab(text: context.tr('النماذج', 'Models')),
            ]),
          ),
          body: const TabBarView(physics: NeverScrollableScrollPhysics(), children: [LiveMonitorTab(), PhotoTab(), ModelsTab()]),
        ),
      );
}

class LiveMonitorTab extends StatefulWidget {
  const LiveMonitorTab({super.key});
  @override
  State<LiveMonitorTab> createState() => _LiveMonitorTabState();
}

class _LiveMonitorTabState extends State<LiveMonitorTab> {
  CameraController? ctl;
  String? error;
  bool running = false;
  final motion = MotionDetector();
  QualityReport? quality;
  MotionSample? last;
  DateTime _lastProc = DateTime.fromMillisecondsSinceEpoch(0);
  final List<double> activitySeries = [];
  double? baseline;
  DateTime? startedAt;
  bool inactivityAlert = true;
  int inactivityMinutes = 10;
  bool breathingMode = false;
  final List<DateTime> roiTs = [];
  final List<double> roiV = [];
  FrequencyEstimate? breathing;
  bool _raised = false;
  bool capturing = false;
  final List<Uint8List> clip = [];
  DateTime _lastClip = DateTime.fromMillisecondsSinceEpoch(0);

  Future<void> _start() async {
    try {
      final cams = await availableCameras();
      if (cams.isEmpty) {
        setState(() => error = context.tr('لا توجد كاميرا', 'No camera'));
        return;
      }
      final back = cams.firstWhere((c) => c.lensDirection == CameraLensDirection.back, orElse: () => cams.first);
      final c = CameraController(back, ResolutionPreset.low, enableAudio: false, imageFormatGroup: ImageFormatGroup.yuv420);
      await c.initialize();
      motion.reset();
      activitySeries.clear();
      baseline = double.tryParse(await Repo.i.setting('vision.baseline_activity') ?? '');
      startedAt = DateTime.now();
      _raised = false;
      await c.startImageStream(_onFrame);
      setState(() {
        ctl = c;
        running = true;
        error = null;
      });
    } catch (e, st) {
      await Repo.i.logError('camera.start', e, st);
      setState(() => error = '$e');
    }
  }

  Future<void> _stop() async {
    final c = ctl;
    if (c == null) return;
    try {
      if (c.value.isStreamingImages) await c.stopImageStream();
    } catch (_) {}
    await c.dispose();
    // persist activity drop for the inference engine
    final act = motion.activity(const Duration(minutes: 5), DateTime.now());
    if (act != null && baseline != null && baseline! > 0) {
      final drop = (baseline! - act) / baseline! * 100;
      await Repo.i.setSetting('vision.activity_drop_pct', drop.toStringAsFixed(1));
      await Repo.i.setSetting('vision.activity_ts', DateTime.now().toIso8601String());
    }
    if (mounted) {
      setState(() {
        ctl = null;
        running = false;
      });
    }
  }

  /// Converts a camera frame to JPEG (colour when 3 YUV planes are available).
  Uint8List _frameJpeg(CameraImage f) {
    final pl = f.planes;
    final im = pl.length >= 3
        ? yuv420ToImage(
            width: f.width,
            height: f.height,
            y: pl[0].bytes,
            u: pl[1].bytes,
            v: pl[2].bytes,
            yRowStride: pl[0].bytesPerRow,
            uvRowStride: pl[1].bytesPerRow,
            uvPixelStride: pl[1].bytesPerPixel ?? 1)
        : () {
            final g = img.Image(width: f.width, height: f.height);
            for (var yy = 0; yy < f.height; yy++) {
              for (var xx = 0; xx < f.width; xx++) {
                final v = pl[0].bytes[yy * pl[0].bytesPerRow + xx];
                g.setPixelRgb(xx, yy, v, v, v);
              }
            }
            return g;
          }();
    return toJpeg(im, maxSide: 800);
  }

  void _startClip() {
    clip.clear();
    _lastClip = DateTime.fromMillisecondsSinceEpoch(0);
    setState(() => capturing = true);
  }

  Future<void> _finishClip() async {
    final act = motion.activity(const Duration(minutes: 1), DateTime.now());
    final ctxText = [
      'Short clip: ${clip.length} frames ~1.5 s apart from a fixed phone camera.',
      if (act != null) 'Measured moving-pixel ratio (last minute): ${(act * 100).toStringAsFixed(2)}%.',
      if (breathing != null && breathing!.reliable) 'Measured breathing estimate: ${breathing!.perMinute.toStringAsFixed(0)}/min.',
      if (quality != null) 'Image quality check: ${quality!.usable ? 'usable' : 'issues ${quality!.issues.join(',')}'}.',
    ].join(' ');
    final frames = List<Uint8List>.of(clip);
    await _stop();
    if (!mounted) return;
    await runVisionAi(context, jpegs: frames, contextText: ctxText);
  }

  void _onFrame(CameraImage f) {
    final now = DateTime.now();
    if (capturing && now.difference(_lastClip).inMilliseconds >= 1500) {
      _lastClip = now;
      try {
        clip.add(_frameJpeg(f));
      } catch (e, st) {
        Repo.i.logError('camera.clip', e, st);
      }
      if (clip.length >= 4) {
        capturing = false;
        _finishClip();
        return;
      }
    }
    final minGap = breathingMode ? 80 : 300;
    if (now.difference(_lastProc).inMilliseconds < minGap) return;
    _lastProc = now;
    final y = f.planes.first;
    final g = GreyImage.fromPlane(y.bytes, f.width, f.height, y.bytesPerRow, step: 4);
    final q = ImageAnalyzer.quality(g);
    final s = motion.push(g, now);
    if (breathingMode) {
      roiTs.add(now);
      roiV.add(PeriodicityAnalyzer.roiMean(g));
      if (roiTs.length > 600) {
        roiTs.removeAt(0);
        roiV.removeAt(0);
      }
      if (roiTs.length % 30 == 0) breathing = PeriodicityAnalyzer.dominant(roiTs, roiV);
    }
    if (s != null) {
      activitySeries.add(s.changedRatio * 100);
      if (activitySeries.length > 200) activitySeries.removeAt(0);
    }
    _checkInactivity(now);
    if (mounted) {
      setState(() {
        quality = q;
        last = s;
      });
    }
  }

  Future<void> _checkInactivity(DateTime now) async {
    if (!inactivityAlert || _raised) return;
    if (motion.inactive(Duration(minutes: inactivityMinutes), now)) {
      _raised = true;
      final st = context.read<AppState>();
      final ar = context.isAr;
      await IncidentService.raise(
        farmId: st.farmId,
        dedupeKey: 'vision_inactive',
        source: 'camera',
        category: 'behaviour',
        title: ar ? 'لا حركة في مشهد الكاميرا منذ $inactivityMinutes دقائق' : 'No motion in camera scene for $inactivityMinutes min',
        details: ar
            ? 'مقياس الحركة أقل من الحد طوال المدة. قد يكون راحة طبيعية أو خمولاً — يلزم فحص ميداني.'
            : 'Motion below threshold for the whole window. Could be normal rest or lethargy — field check needed.',
        severity: 'medium',
        evidenceJson: jsonEncode({'quality': quality?.toJson(), 'window_min': inactivityMinutes}),
        actions: ar ? 'افحص الأقفاص في مجال الكاميرا' : 'Inspect cages in view',
      );
    }
  }

  Future<void> _setBaseline() async {
    final act = motion.activity(const Duration(minutes: 2), DateTime.now());
    if (act == null) return;
    baseline = act;
    await Repo.i.setSetting('vision.baseline_activity', act.toString());
    if (mounted) toast(context, context.tr('حُفظ خط الأساس للنشاط', 'Activity baseline saved'));
  }

  @override
  void dispose() {
    final c = ctl;
    if (c != null) {
      if (c.value.isStreamingImages) c.stopImageStream();
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = ctl;
    final act = motion.activity(const Duration(minutes: 1), DateTime.now());
    return ListView(padding: const EdgeInsets.all(10), children: [
      InfoBanner(
          context.tr(
              'يقيس هذا الوضع جودة الصورة والحركة في المشهد (فرق الإطارات) — وهي قياسات حقيقية. لا يحدد الأمراض. لا يُحفظ فيديو؛ زر "تحليل مقطع" يلتقط 4 لقطات فقط ويعرضها عليك قبل أي إرسال. الكاميرا تعمل فقط أثناء فتح هذه الشاشة.',
              'This mode measures image quality and scene motion (frame differencing) — real measurements. It does not diagnose disease. No video is stored; "AI clip analysis" captures only 4 frames and shows them to you before anything is sent. The camera runs only while this screen is open.'),
          color: AppColors.grey),
      if (error != null) InfoBanner(error!, color: AppColors.danger),
      AspectRatio(
        aspectRatio: 4 / 3,
        child: Container(
          color: Colors.black,
          child: c != null && c.value.isInitialized
              ? Stack(children: [
                  Positioned.fill(child: CameraPreview(c)),
                  if (breathingMode)
                    Center(
                        child: FractionallySizedBox(
                            widthFactor: 0.4,
                            heightFactor: 0.4,
                            child: Container(decoration: BoxDecoration(border: Border.all(color: Colors.yellow, width: 2))))),
                  Positioned(
                      top: 6,
                      left: 6,
                      child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          color: AppColors.danger,
                          child: Text(context.tr('● الكاميرا نشطة', '● Camera active'), style: const TextStyle(color: Colors.white, fontSize: 12)))),
                ])
              : Center(child: Text(context.tr('الكاميرا متوقفة', 'Camera off'), style: const TextStyle(color: Colors.white))),
        ),
      ),
      const SizedBox(height: 8),
      Row(children: [
        Expanded(
            child: running
                ? OutlinedButton.icon(onPressed: _stop, icon: const Icon(Icons.stop), label: Text(context.tr('إيقاف', 'Stop')))
                : FilledButton.icon(onPressed: _start, icon: const Icon(Icons.play_arrow), label: Text(context.tr('بدء المراقبة', 'Start monitoring')))),
        const SizedBox(width: 8),
        Expanded(
            child: OutlinedButton(
                onPressed: running ? _setBaseline : null, child: Text(context.tr('حفظ خط أساس النشاط (2 د)', 'Save activity baseline (2 min)')))),
      ]),
      FilledButton.tonalIcon(
        onPressed: running && !capturing ? _startClip : null,
        icon: const Icon(Icons.auto_awesome),
        label: Text(capturing
            ? '${context.tr('جارٍ التقاط المقطع', 'Capturing clip')} ${clip.length}/4…'
            : context.tr('تحليل مقطع بالذكاء الاصطناعي (4 لقطات، عبر الإنترنت)', 'AI clip analysis (4 frames, online)')),
      ),
      SwitchListTile(
        title: Text(context.tr('تنبيه عند انعدام الحركة', 'Alert on no motion')),
        subtitle: Text('${context.tr('المدة', 'Window')}: $inactivityMinutes ${context.tr('دقيقة', 'min')}'),
        value: inactivityAlert,
        onChanged: (v) => setState(() => inactivityAlert = v),
      ),
      Slider(
          min: 2,
          max: 60,
          divisions: 29,
          value: inactivityMinutes.toDouble(),
          label: '$inactivityMinutes',
          onChanged: (v) => setState(() => inactivityMinutes = v.round())),
      SwitchListTile(
        title: Text(context.tr('تقدير معدل التنفس (تجريبي)', 'Breathing-rate estimate (experimental)')),
        subtitle: Text(context.tr('ثبّت الهاتف، وجّه المربع الأصفر إلى جانب صدر أرنب ساكن، إضاءة ثابتة، 20 ثانية على الأقل',
            'Fix the phone, aim the yellow box at the flank of a still rabbit, steady light, ≥20 s')),
        value: breathingMode,
        onChanged: (v) => setState(() {
          breathingMode = v;
          roiTs.clear();
          roiV.clear();
          breathing = null;
        }),
      ),
      if (breathingMode)
        Card(
          child: ListTile(
            leading: const Icon(Icons.air),
            title: Text(breathing == null
                ? context.tr('جارٍ جمع البيانات…', 'Collecting…')
                : '${breathing!.perMinute.toStringAsFixed(0)} ${context.tr('/دقيقة', '/min')}'),
            subtitle: Text(breathing == null
                ? '${roiTs.length} ${context.tr('عينة', 'samples')}'
                : '${context.tr('بروز القمة', 'Peak prominence')} ${breathing!.prominence.toStringAsFixed(1)} • ${breathing!.durationS.toStringAsFixed(0)} s • '
                    '${breathing!.reliable ? context.tr('إشارة واضحة', 'clear signal') : context.tr('إشارة غير موثوقة — لا تعتمد عليها', 'unreliable — do not rely on it')}'),
          ),
        ),
      if (quality != null)
        Card(
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(context.tr('جودة الصورة', 'Image quality'), style: const TextStyle(fontWeight: FontWeight.bold)),
              Text('${context.tr('السطوع', 'Brightness')} ${quality!.brightness.toStringAsFixed(0)} • ${context.tr('التباين', 'Contrast')} ${quality!.contrast.toStringAsFixed(0)} • ${context.tr('الحدة', 'Sharpness')} ${quality!.sharpness.toStringAsFixed(0)}'),
              Text(quality!.usable ? context.tr('صالحة للتحليل', 'Usable') : '${context.tr('مشكلات', 'Issues')}: ${quality!.issues.join(', ')}',
                  style: TextStyle(color: quality!.usable ? AppColors.ok : AppColors.warning)),
              const SizedBox(height: 6),
              Text('${context.tr('نسبة البكسلات المتحركة (آخر دقيقة)', 'Moving pixels (last min)')}: ${act == null ? '-' : '${(act * 100).toStringAsFixed(2)}%'}'
                  '${baseline != null && act != null && baseline! > 0 ? ' • ${context.tr('مقارنة بخط الأساس', 'vs baseline')} ${((act - baseline!) / baseline! * 100).toStringAsFixed(0)}%' : ''}'),
              SimpleChart(values: List.of(activitySeries), height: 100),
            ]),
          ),
        ),
      InfoBanner(
          context.tr('قيود أندرويد: المراقبة لا تستمر عند قفل الشاشة أو إغلاق التطبيق، لحماية الخصوصية والبطارية. استهلاك البطارية مرتفع أثناء التشغيل — يفضل توصيل الشاحن.',
              'Android limits: monitoring stops when the screen locks or the app closes (privacy & battery). Battery use is high while running — keep the charger connected.'),
          color: AppColors.warning),
    ]);
  }
}

class PhotoTab extends StatefulWidget {
  const PhotoTab({super.key});
  @override
  State<PhotoTab> createState() => _PhotoTabState();
}

class _PhotoTabState extends State<PhotoTab> {
  final List<String> paths = [];
  final Map<String, QualityReport> qualities = {};
  bool busy = false;
  List<ModelMeta> models = [];
  final Map<String, List<ModelPrediction>> modelResults = {};
  String? modelError;

  String? get path => paths.isEmpty ? null : paths.first;

  @override
  void initState() {
    super.initState();
    ModelRunner.validated('disease_vision').then((m) {
      if (mounted) setState(() => models = m);
    });
  }

  Future<void> _pick(ImageSource src) async {
    final x = await ImagePicker().pickImage(source: src, maxWidth: 1600, imageQuality: 90);
    if (x == null) return;
    setState(() => busy = true);
    final bytes = await File(x.path).readAsBytes();
    final decoded = img.decodeImage(bytes);
    if (decoded == null) {
      setState(() => busy = false);
      if (mounted) toast(context, context.tr('تعذر قراءة الصورة', 'Could not decode image'), error: true);
      return;
    }
    final small = img.copyResize(decoded, width: 320);
    final grey = Uint8List(small.width * small.height);
    for (var yy = 0; yy < small.height; yy++) {
      for (var xx = 0; xx < small.width; xx++) {
        final px = small.getPixel(xx, yy);
        final l = 0.299 * px.r + 0.587 * px.g + 0.114 * px.b;
        grey[yy * small.width + xx] = l.round().clamp(0, 255).toInt();
      }
    }
    final report = ImageAnalyzer.quality(GreyImage(small.width, small.height, grey));
    final dir = await getApplicationDocumentsDirectory();
    final dest = p.join(dir.path, 'photos', 'exam_${DateTime.now().millisecondsSinceEpoch}.jpg');
    await Directory(p.dirname(dest)).create(recursive: true);
    await File(x.path).copy(dest);
    await Repo.i.insert('media', {
      'ts': DateTime.now().toIso8601String(),
      'path': dest,
      'kind': 'photo',
      'quality_json': jsonEncode(report.toJson()),
    });
    setState(() {
      paths.add(dest);
      qualities[dest] = report;
      busy = false;
    });
  }

  Future<void> _aiDescribe() async {
    final jpegs = <Uint8List>[];
    for (final f in paths.take(4)) {
      final d = img.decodeImage(await File(f).readAsBytes());
      if (d != null) jpegs.add(toJpeg(d, maxSide: 1024));
    }
    if (jpegs.isEmpty || !mounted) return;
    final q = paths.map((f) => qualities[f]?.usable == false ? 'poor' : 'ok').join(',');
    await runVisionAi(context, jpegs: jpegs, photoPath: path, contextText: 'app image-quality check per photo: $q');
  }

  Future<void> _runModel(ModelMeta m) async {
    setState(() => modelError = null);
    try {
      final d = img.decodeImage(await File(path!).readAsBytes());
      if (d == null) throw StateError('decode');
      final r = ModelRunner.classifyImage(m, d);
      setState(() => modelResults[m.name] = r);
      await Repo.i.insert('media', {
        'ts': DateTime.now().toIso8601String(),
        'path': path,
        'kind': 'model_vision',
        'exam_json': jsonEncode({
          'model': m.name,
          'predictions': [for (final x in r) {'label': x.label, 'score': x.score}],
        }),
      });
    } catch (e, st) {
      await Repo.i.logError('vision.model', e, st);
      setState(() => modelError = '$e');
    }
  }

  String _issue(String code) {
    const m = {
      'too_dark': ['الصورة مظلمة', 'Too dark'],
      'too_bright': ['الصورة شديدة السطوع', 'Too bright'],
      'low_contrast': ['تباين منخفض', 'Low contrast'],
      'blurry': ['الصورة غير واضحة (اهتزاز/تركيز)', 'Blurry (shake/focus)'],
      'underexposed_areas': ['مناطق معتمة كثيرة', 'Large dark areas'],
      'overexposed_areas': ['مناطق محروقة كثيرة', 'Large blown-out areas'],
    };
    final v = m[code];
    return v == null ? code : (context.isAr ? v[0] : v[1]);
  }

  @override
  Widget build(BuildContext context) {
    return ListView(padding: const EdgeInsets.all(12), children: [
      InfoBanner(
          context.tr(
              'ثلاث طرق للتحليل: (1) قياس جودة الصورة دائماً؛ (2) وصف بالذكاء الاصطناعي عبر الإنترنت لما يظهر في الصور — بموافقتك، وصف مساعد وليس تشخيصاً؛ (3) نموذج محلي دون إنترنت إذا استورد المالك نموذجاً وتحقق منه. ثم تؤكد العلامات بنفسك في الفحص الموجه.',
              'Three ways: (1) image-quality check, always; (2) online AI description of what is visible — with your consent, assistive not a diagnosis; (3) an on-device model if the owner imported and validated one. You then confirm the signs yourself in the guided exam.'),
          color: AppColors.grey,
          icon: Icons.info),
      Row(children: [
        Expanded(
            child: FilledButton.icon(
                onPressed: () => _pick(ImageSource.camera),
                icon: const Icon(Icons.camera_alt),
                label: Text(paths.isEmpty ? context.tr('تصوير', 'Camera') : context.tr('صورة أخرى', 'Another photo')))),
        const SizedBox(width: 8),
        Expanded(
            child: OutlinedButton.icon(
                onPressed: () => _pick(ImageSource.gallery), icon: const Icon(Icons.photo), label: Text(context.tr('من المعرض', 'Gallery')))),
      ]),
      if (busy) const Padding(padding: EdgeInsets.all(20), child: Center(child: CircularProgressIndicator())),
      if (paths.isNotEmpty) ...[
        const SizedBox(height: 10),
        SizedBox(
          height: 200,
          child: ListView(scrollDirection: Axis.horizontal, children: [
            for (final f in paths)
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: Stack(children: [
                  ClipRRect(borderRadius: BorderRadius.circular(8), child: Image.file(File(f), height: 200, fit: BoxFit.contain)),
                  Positioned(
                    top: 2,
                    right: 2,
                    child: CircleAvatar(
                      radius: 14,
                      backgroundColor: Colors.black54,
                      child: IconButton(
                          padding: EdgeInsets.zero,
                          iconSize: 16,
                          icon: const Icon(Icons.close, color: Colors.white),
                          onPressed: () => setState(() => paths.remove(f))),
                    ),
                  ),
                ]),
              ),
          ]),
        ),
        for (final f in paths)
          if (qualities[f] != null)
            ListTile(
              dense: true,
              leading: Icon(qualities[f]!.usable ? Icons.check_circle : Icons.warning,
                  color: qualities[f]!.usable ? AppColors.ok : AppColors.warning),
              title: Text('${context.tr('صورة', 'Photo')} ${paths.indexOf(f) + 1}: '
                  '${qualities[f]!.usable ? context.tr('جودة مقبولة', 'quality acceptable') : context.tr('جودة غير كافية', 'insufficient quality')}'),
              subtitle: Text([
                '${context.tr('السطوع', 'Brightness')} ${qualities[f]!.brightness.toStringAsFixed(0)}',
                '${context.tr('التباين', 'Contrast')} ${qualities[f]!.contrast.toStringAsFixed(0)}',
                '${context.tr('الحدة', 'Sharpness')} ${qualities[f]!.sharpness.toStringAsFixed(0)}',
                ...qualities[f]!.issues.map(_issue),
              ].join(' • ')),
            ),
        Text(context.tr('للحصول على صور مفيدة: إضاءة طبيعية جانبية، الهاتف ثابت، المنطقة المصابة تملأ الإطار، صورة لكل جهة (حتى 4 صور).',
            'For useful photos: side natural light, steady phone, the area fills the frame, one photo per side (up to 4).')),
        const SizedBox(height: 10),
        FilledButton.icon(
          onPressed: _aiDescribe,
          icon: const Icon(Icons.auto_awesome),
          label: Text(context.tr('وصف بالذكاء الاصطناعي (عبر الإنترنت)', 'AI description (online)')),
        ),
        for (final m in models)
          OutlinedButton.icon(
            onPressed: () => _runModel(m),
            icon: const Icon(Icons.memory),
            label: Text('${context.tr('نموذج محلي', 'On-device model')}: ${m.name}'),
          ),
        if (modelError != null) InfoBanner(modelError!, color: AppColors.danger),
        for (final m in models)
          if (modelResults[m.name] != null)
            ModelResultCard(
              meta: m,
              predictions: modelResults[m.name]!,
              onUseFacts: (facts) => Navigator.push(
                  context, MaterialPageRoute(builder: (_) => GuidedExamScreen(photoPath: path, presetFacts: facts))),
            ),
        const SizedBox(height: 6),
        OutlinedButton.icon(
          onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => GuidedExamScreen(photoPath: path))),
          icon: const Icon(Icons.checklist),
          label: Text(context.tr('متابعة إلى الفحص الموجه دون ذكاء اصطناعي', 'Continue to guided exam without AI')),
        ),
      ],
    ]);
  }
}

class ModelsTab extends StatelessWidget {
  const ModelsTab({super.key});
  @override
  Widget build(BuildContext context) => const ModelsPanel();
}
