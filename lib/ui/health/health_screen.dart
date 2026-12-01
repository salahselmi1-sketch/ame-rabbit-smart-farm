import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/app_state.dart';
import '../../core/i18n.dart';
import '../../core/repo.dart';
import '../../core/theme.dart';
import '../../engines/inference.dart';
import '../../services/vet_report.dart';
import '../../services/facts.dart';
import '../../services/incidents.dart';
import '../herd/herd_screen.dart';
import 'biosecurity_screen.dart';
import 'outbreak_screen.dart';
import '../specs.dart';
import '../widgets/common.dart';
import '../widgets/entity.dart';

class HealthScreen extends StatefulWidget {
  const HealthScreen({super.key});
  @override
  State<HealthScreen> createState() => _HealthScreenState();
}

class _HealthScreenState extends State<HealthScreen> {
  List<DbRow> cases = [];
  Map<int, String> tags = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final st = context.read<AppState>();
    cases = await Repo.i.query('health_cases', where: 'farm_id = ?', args: [st.farmId], orderBy: 'date DESC, id DESC', limit: 200);
    final rs = await Repo.i.query('rabbits', where: 'farm_id = ?', args: [st.farmId]);
    tags = {for (final r in rs) r['id'] as int: r['tag'] as String};
    if (mounted) setState(() {});
  }

  Future<void> _go(Widget w) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => w));
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final st = context.watch<AppState>();
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('الصحة والتشخيص', 'Health & diagnosis'))),
      body: ListView(children: [
        Padding(
          padding: const EdgeInsets.all(8),
          child: Wrap(spacing: 8, runSpacing: 8, children: [
            FilledButton.icon(onPressed: () => _go(const GuidedExamScreen()), icon: const Icon(Icons.checklist), label: Text(context.tr('تشخيص موجه', 'Guided diagnosis'))),
            OutlinedButton.icon(
                onPressed: () => _go(EntityListScreen(spec: Specs.diseases, onOpen: (c, r) => Navigator.push(c, MaterialPageRoute(builder: (_) => DiseaseDetail(row: r))))),
                icon: const Icon(Icons.menu_book),
                label: Text(context.tr('الموسوعة البيطرية', 'Encyclopedia'))),
            OutlinedButton.icon(onPressed: () => _go(const NecropsyScreen()), icon: const Icon(Icons.biotech), label: Text(context.tr('التشخيص بالتشريح', 'Necropsy'))),
            OutlinedButton.icon(onPressed: () => _go(const OutbreakScreen()), icon: const Icon(Icons.map), label: Text(context.tr('خريطة الحالات', 'Cases map'))),
            OutlinedButton.icon(onPressed: () => _go(const BiosecurityScreen()), icon: const Icon(Icons.shield), label: Text(context.tr('السلامة الحيوية', 'Biosecurity'))),
          ]),
        ),
        SectionTitle(context.tr('الحالات المسجلة', 'Recorded cases')),
        if (cases.isEmpty) EmptyState(context.tr('لا توجد حالات', 'No cases')),
        for (final c in cases)
          Card(
            child: ListTile(
              leading: Icon(c['necropsy'] == 1 ? Icons.biotech : Icons.healing),
              title: Text('${c['date']} — ${c['rabbit_id'] == null ? context.tr('مستوى المزرعة', 'Farm level') : tags[c['rabbit_id']] ?? '#${c['rabbit_id']}'}'),
              subtitle: Text('${context.tr('اشتباه', 'Suspected')}: ${c['suspected'] ?? '-'}\n'
                  '${context.tr('التشخيص', 'Diagnosis')}: ${c['diagnosis'] ?? context.tr('غير مؤكد', 'not confirmed')}${c['confirmed_by_vet'] == 1 ? ' ✓ ${context.tr('بيطري', 'vet')}' : ''}'),
              isThreeLine: true,
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                IconButton(
                    tooltip: context.tr('إرسال للطبيب البيطري', 'Send to veterinarian'),
                    icon: const Icon(Icons.forward_to_inbox),
                    onPressed: () async {
                      final f = await VetReport.build(c['id'] as int, ar: context.isAr, farmName: st.farmName);
                      await Share.shareXFiles([XFile(f.path)],
                          text: context.tr('ملف حالة من مزرعة ${st.farmName} — أرجو التشخيص والعلاج', 'Case file from ${st.farmName} — please advise'));
                    }),
                if (st.canEdit)
                  IconButton(
                      tooltip: context.tr('تسجيل تشخيص البيطري', "Record vet's diagnosis"),
                      icon: const Icon(Icons.edit_note),
                      onPressed: () async {
                        await showDialog(context: context, builder: (_) => _ConfirmDiagnosisDialog(row: c));
                        _load();
                      }),
              ]),
            ),
          ),
      ]),
    );
  }
}

class _ConfirmDiagnosisDialog extends StatefulWidget {
  final DbRow row;
  const _ConfirmDiagnosisDialog({required this.row});
  @override
  State<_ConfirmDiagnosisDialog> createState() => _ConfirmDiagnosisDialogState();
}

class _ConfirmDiagnosisDialogState extends State<_ConfirmDiagnosisDialog> {
  late final dx = TextEditingController(text: widget.row['diagnosis'] as String? ?? '');
  late final outcome = TextEditingController(text: widget.row['outcome'] as String? ?? '');
  late bool vet = widget.row['confirmed_by_vet'] == 1;
  @override
  Widget build(BuildContext context) {
    final st = context.read<AppState>();
    return AlertDialog(
      title: Text(context.tr('تحديث التشخيص', 'Update diagnosis')),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(controller: dx, decoration: InputDecoration(labelText: context.tr('التشخيص', 'Diagnosis'))),
        TextField(controller: outcome, decoration: InputDecoration(labelText: context.tr('النتيجة (شفاء/نفوق/مزمن)', 'Outcome'))),
        CheckboxListTile(
          value: vet,
          title: Text(context.tr('مؤكد من طبيب بيطري', 'Confirmed by veterinarian')),
          subtitle: st.canVet ? null : Text(context.tr('يتطلب صلاحية بيطري أو مالك', 'Requires vet or owner role')),
          onChanged: st.canVet ? (v) => setState(() => vet = v ?? false) : null,
        ),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(context.tr('إلغاء', 'Cancel'))),
        FilledButton(
            onPressed: () async {
              await Repo.i.update('health_cases', widget.row['id'] as int, {
                'diagnosis': dx.text.trim().isEmpty ? null : dx.text.trim(),
                'outcome': outcome.text.trim().isEmpty ? null : outcome.text.trim(),
                'confirmed_by_vet': vet ? 1 : 0,
              });
              if (context.mounted) Navigator.pop(context);
            },
            child: Text(context.tr('حفظ', 'Save'))),
      ],
    );
  }
}

class DiseaseDetail extends StatelessWidget {
  final DbRow row;
  const DiseaseDetail({super.key, required this.row});
  @override
  Widget build(BuildContext context) {
    final sections = [
      ['definition', 'التعريف', 'Definition'],
      ['agent', 'المسبب المرضي', 'Agent'],
      ['causes', 'الأسباب', 'Causes'],
      ['transmission', 'طرق الانتقال', 'Transmission'],
      ['symptoms', 'الأعراض', 'Signs'],
      ['risk_factors', 'عوامل الخطورة', 'Risk factors'],
      ['differential', 'التشخيص التفريقي', 'Differential'],
      ['tests', 'الفحوصات اللازمة', 'Tests'],
      ['prevention', 'الوقاية', 'Prevention'],
      ['first_aid', 'الإجراءات الأولية الآمنة', 'Safe first steps'],
      ['urgent_vet', 'متى يجب التواصل العاجل مع البيطري', 'Call the vet urgently when'],
      ['isolation', 'العزل والسلامة الحيوية', 'Isolation & biosecurity'],
      ['treatment_options', 'الخيارات العلاجية (بإشراف بيطري)', 'Treatment (veterinary only)'],
      ['refs', 'المراجع', 'References'],
    ];
    return Scaffold(
      appBar: AppBar(title: Text('${row['name_ar']}')),
      body: ListView(padding: const EdgeInsets.all(14), children: [
        Text('${row['name_en'] ?? ''}', style: Theme.of(context).textTheme.titleMedium),
        InfoBanner(
            context.tr('لا يصف البرنامج أدوية أو جرعات. القرار العلاجي للطبيب البيطري.', 'The app does not prescribe drugs or doses. Treatment is the veterinarian\'s decision.'),
            color: AppColors.danger,
            icon: Icons.medical_information),
        for (final s in sections)
          if ((row[s[0]] as String?)?.isNotEmpty == true) ...[
            const SizedBox(height: 10),
            Text(context.isAr ? s[1] : s[2], style: const TextStyle(fontWeight: FontWeight.bold, color: AppColors.green)),
            Text('${row[s[0]]}'),
          ],
      ]),
    );
  }
}

/// Guided examination → facts → inference.
class GuidedExamScreen extends StatefulWidget {
  final String? photoPath;
  final int? rabbitId;
  final Map<String, dynamic> presetFacts;
  final bool necropsy;
  const GuidedExamScreen({super.key, this.photoPath, this.rabbitId, this.presetFacts = const {}, this.necropsy = false});
  @override
  State<GuidedExamScreen> createState() => _GuidedExamScreenState();
}

class _GuidedExamScreenState extends State<GuidedExamScreen> {
  int? rabbitId;
  List<DbRow> rabbits = [];
  Map<String, dynamic> auto = {};
  final Map<String, bool?> answers = {};
  final resp = TextEditingController();
  List<Hypothesis>? result;
  bool loading = true;

  static const groups = <String, List<String>>{
    'general': ['lethargy', 'hunched_posture', 'anorexia', 'weight_loss', 'fever_suspected', 'rapid_breathing', 'ears_hot_red', 'convulsions'],
    'head': ['nasal_discharge', 'sneezing', 'eye_discharge', 'eyelid_swelling', 'epistaxis', 'drooling', 'selective_eating', 'teeth_grinding', 'head_tilt'],
    'ears_skin': ['head_shaking', 'ear_crusts', 'skin_crusts', 'alopecia', 'itching', 'skin_nodules', 'visible_wound', 'sore_hocks', 'genital_swelling', 'jaundice'],
    'digestive': ['diarrhea', 'perineal_soiling', 'no_feces', 'small_feces', 'abdominal_distension', 'pot_belly', 'recent_feed_change'],
    'repro': ['lactating', 'hot_swollen_mammary'],
    'history': ['multiple_sudden_deaths', 'vaccinated_rhd', 'vaccinated_myxo', 'water_available'],
  };
  static const groupNames = {
    'general': ['الحالة العامة', 'General'],
    'head': ['الرأس والأنف والعينان والفم', 'Head, nose, eyes, mouth'],
    'ears_skin': ['الأذنان والجلد والأقدام', 'Ears, skin, feet'],
    'digestive': ['الجهاز الهضمي', 'Digestive'],
    'repro': ['التناسلي', 'Reproductive'],
    'history': ['التاريخ والسلامة الحيوية', 'History & biosecurity'],
  };

  @override
  void initState() {
    super.initState();
    rabbitId = widget.rabbitId;
    answers.addAll({for (final e in widget.presetFacts.entries) if (e.value is bool) e.key: e.value as bool});
    _load();
  }

  Future<void> _load() async {
    final st = context.read<AppState>();
    rabbits = await Repo.i.query('rabbits', where: 'farm_id = ? AND $aliveWhere', args: [st.farmId], orderBy: 'tag');
    auto = await FactsService.collect(st.farmId, rabbitId: rabbitId);
    if (mounted) setState(() => loading = false);
  }

  Map<String, dynamic> _facts() {
    final f = <String, dynamic>{...auto, ...widget.presetFacts};
    answers.forEach((k, v) {
      if (v != null) f[k] = v;
    });
    final r = double.tryParse(resp.text);
    if (r != null) f['resp_rate_bpm'] = r;
    return f;
  }

  Future<void> _run() async {
    final rules = await FactsService.loadRules();
    setState(() => result = InferenceEngine(rules).evaluate(_facts()));
  }

  Future<void> _save() async {
    final st = context.read<AppState>();
    final ar = context.isAr;
    final res = result ?? const <Hypothesis>[];
    final suspected = res.map((h) => '${ar ? h.rule.nameAr : h.rule.nameEn} (${h.strength(ar)})').join('; ');
    final id = await Repo.i.insert('health_cases', {
      'farm_id': st.farmId,
      'rabbit_id': rabbitId,
      'date': Repo.dayIso(DateTime.now()),
      'facts_json': jsonEncode(_facts()),
      'suspected': suspected.isEmpty ? null : suspected,
      'necropsy': widget.necropsy ? 1 : 0,
      'photo_path': widget.photoPath,
    });
    if (rabbitId != null && res.isNotEmpty && !widget.necropsy && mounted) {
      final iso = res.any((h) => h.rule.severity == 'critical' || h.rule.urgentVet);
      if (await confirm(context,
          iso ? context.tr('هل تريد عزل الأرنب الآن؟', 'Isolate the rabbit now?') : context.tr('تسجيل الأرنب كمريض؟', 'Mark the rabbit as sick?'))) {
        await Repo.i.update('rabbits', rabbitId!, {'status': iso ? 'isolated' : 'sick'});
      }
    }
    for (final h in res.where((h) => h.rule.severity == 'high' || h.rule.severity == 'critical')) {
      await IncidentService.raise(
        farmId: st.farmId,
        dedupeKey: 'dx:${h.rule.code}:${rabbitId ?? 'farm'}',
        source: 'diagnosis',
        category: 'health',
        title: ar ? h.rule.conclusionAr : h.rule.conclusionEn,
        details: h.matched.map((e) => _factLabel(e.condition.fact, ar)).join('، '),
        severity: h.rule.severity,
        rabbitId: rabbitId,
        probableCause: ar ? h.rule.nameAr : h.rule.nameEn,
        actions: (ar ? h.rule.actionsAr : h.rule.actionsEn).join('\n'),
        evidencePath: widget.photoPath,
        evidenceJson: jsonEncode({'case_id': id}),
      );
    }
    if (mounted) {
      toast(context, context.tr('حُفظت الحالة', 'Case saved'));
      Navigator.pop(context);
    }
  }

  static String _factLabel(String k, bool ar) {
    final v = FactCatalog.facts[k];
    if (v == null) return k;
    return ar ? v[1] : v[2];
  }

  Widget _tri(String k) {
    final v = answers[k];
    final autoV = auto[k];
    return ListTile(
      dense: true,
      title: Text(_factLabel(k, context.isAr)),
      subtitle: autoV != null && v == null ? Text('${context.tr('من السجلات', 'From records')}: $autoV', style: const TextStyle(fontSize: 11)) : null,
      trailing: SegmentedButton<int>(
        showSelectedIcon: false,
        segments: [
          ButtonSegment(value: 1, label: Text(context.tr('نعم', 'Yes'))),
          ButtonSegment(value: 0, label: Text(context.tr('لا', 'No'))),
          const ButtonSegment(value: -1, label: Text('?')),
        ],
        selected: {v == null ? -1 : (v ? 1 : 0)},
        onSelectionChanged: (s) => setState(() {
          final x = s.first;
          if (x == -1) {
            answers.remove(k);
          } else {
            answers[k] = x == 1;
          }
          result = null;
        }),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ar = context.isAr;
    if (loading) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    final r = result;
    return Scaffold(
      appBar: AppBar(title: Text(widget.necropsy ? context.tr('استنتاج التشريح', 'Necropsy inference') : context.tr('الفحص الموجه', 'Guided exam'))),
      body: ListView(children: [
        if (widget.photoPath != null && File(widget.photoPath!).existsSync())
          Padding(padding: const EdgeInsets.all(8), child: Image.file(File(widget.photoPath!), height: 160)),
        Padding(
          padding: const EdgeInsets.all(8),
          child: DropdownButtonFormField<int>(
            value: rabbitId,
            isExpanded: true,
            decoration: InputDecoration(labelText: context.tr('الأرنب (اختياري — فارغ = مستوى المزرعة)', 'Rabbit (optional — empty = farm level)')),
            items: [
              DropdownMenuItem<int>(value: null, child: Text(context.tr('مستوى المزرعة', 'Farm level'))),
              for (final x in rabbits) DropdownMenuItem(value: x['id'] as int, child: Text(rabbitLabel(x, ar))),
            ],
            onChanged: (v) async {
              rabbitId = v;
              final st = context.read<AppState>();
              auto = await FactsService.collect(st.farmId, rabbitId: v);
              setState(() => result = null);
            },
          ),
        ),
        ExpansionTile(
          title: Text(context.tr('البيانات المجمعة تلقائياً من السجلات والحساسات', 'Facts auto-collected from records & sensors')),
          children: [
            if (auto.isEmpty) Padding(padding: const EdgeInsets.all(8), child: Text(context.tr('لا توجد بيانات', 'No data'))),
            for (final e in auto.entries)
              ListTile(dense: true, title: Text(_factLabel(e.key, ar)), trailing: Text(e.value is double ? (e.value as double).toStringAsFixed(1) : '${e.value}')),
          ],
        ),
        if (!widget.necropsy)
          for (final g in groups.entries)
            ExpansionTile(
              initiallyExpanded: g.key == 'general',
              title: Text(ar ? groupNames[g.key]![0] : groupNames[g.key]![1]),
              children: [for (final k in g.value) _tri(k)],
            ),
        if (!widget.necropsy)
          Padding(
            padding: const EdgeInsets.all(8),
            child: TextField(
                controller: resp,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(labelText: context.tr('معدل التنفس المعدود يدوياً/دقيقة (اختياري)', 'Manually counted breaths/min (optional)'))),
          ),
        Padding(
          padding: const EdgeInsets.all(8),
          child: FilledButton.icon(onPressed: _run, icon: const Icon(Icons.psychology), label: Text(context.tr('تشغيل محرك الاستنتاج', 'Run inference engine'))),
        ),
        if (r != null) ...[
          if (r.isEmpty)
            InfoBanner(context.tr('لم تتطابق أي قاعدة بدرجة كافية. هذا لا يعني أن الحيوان سليم — راقب واستشر البيطري عند الشك.',
                'No rule matched sufficiently. This does not mean the animal is healthy — monitor and consult a vet if in doubt.')),
          for (final h in r) _HypothesisCard(h: h, label: (k) => _factLabel(k, ar)),
          InfoBanner(
              context.tr('النتائج اشتباهات للتقييم وليست تشخيصاً مؤكداً. لا يُصدر تشخيص مؤكد من صورة واحدة أو فحص واحد.',
                  'Results are suspicions for evaluation, not confirmed diagnoses.'),
              color: AppColors.grey),
          Padding(
            padding: const EdgeInsets.all(8),
            child: OutlinedButton.icon(onPressed: _save, icon: const Icon(Icons.save), label: Text(context.tr('حفظ كحالة صحية', 'Save as health case'))),
          ),
        ],
        const SizedBox(height: 30),
      ]),
    );
  }
}

class _HypothesisCard extends StatelessWidget {
  final Hypothesis h;
  final String Function(String) label;
  const _HypothesisCard({required this.h, required this.label});
  @override
  Widget build(BuildContext context) {
    final ar = context.isAr;
    String cond(Condition c) => '${label(c.fact)} ${c.op == 'true' || c.op == 'false' ? '' : '${c.op} ${c.value}'}'.trim();
    return Card(
      shape: RoundedRectangleBorder(side: BorderSide(color: AppColors.severity(h.rule.severity), width: 1.5), borderRadius: BorderRadius.circular(10)),
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text(ar ? h.rule.nameAr : h.rule.nameEn, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16))),
            SeverityChip(h.rule.severity),
          ]),
          Text('${h.strength(ar)} • ${context.tr('تطابق', 'match')} ${(h.score * 100).round()}% ${context.tr('من وزن الأدلة', 'of evidence weight')} • ${context.tr('تغطية البيانات', 'data coverage')} ${(h.coverage * 100).round()}%'),
          const SizedBox(height: 4),
          Text(ar ? h.rule.conclusionAr : h.rule.conclusionEn),
          if (h.rule.urgentVet)
            Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(context.tr('⚠ تواصل مع الطبيب البيطري فوراً', '⚠ Contact a veterinarian now'),
                    style: const TextStyle(color: AppColors.danger, fontWeight: FontWeight.bold))),
          const Divider(),
          Text(context.tr('الأدلة المطابقة', 'Supporting evidence'), style: const TextStyle(fontWeight: FontWeight.bold)),
          for (final e in h.matched) Text('✓ ${cond(e.condition)}  (${e.observed is double ? (e.observed as double).toStringAsFixed(1) : e.observed})'),
          if (h.unmet.isNotEmpty) ...[
            Text(context.tr('أدلة غير متطابقة', 'Not matching'), style: const TextStyle(fontWeight: FontWeight.bold)),
            for (final e in h.unmet) Text('✗ ${cond(e.condition)}'),
          ],
          if (h.missing.isNotEmpty) ...[
            Text(context.tr('معلومات ناقصة (تحسن الدقة)', 'Missing information (would improve accuracy)'), style: const TextStyle(fontWeight: FontWeight.bold)),
            for (final c in h.missing) Text('? ${cond(c)}'),
          ],
          if ((ar ? h.rule.alternativesAr : h.rule.alternativesEn).isNotEmpty) ...[
            Text(context.tr('احتمالات بديلة', 'Alternatives'), style: const TextStyle(fontWeight: FontWeight.bold)),
            Text((ar ? h.rule.alternativesAr : h.rule.alternativesEn).join(' • ')),
          ],
          Text(context.tr('الإجراءات المقترحة', 'Suggested actions'), style: const TextStyle(fontWeight: FontWeight.bold)),
          for (final a in (ar ? h.rule.actionsAr : h.rule.actionsEn)) Text('• $a'),
          if (h.rule.source.isNotEmpty) Text('${context.tr('المصدر', 'Source')}: ${h.rule.source}', style: const TextStyle(fontSize: 11, color: Colors.grey)),
        ]),
      ),
    );
  }
}

class NecropsyScreen extends StatefulWidget {
  const NecropsyScreen({super.key});
  @override
  State<NecropsyScreen> createState() => _NecropsyScreenState();
}

class _NecropsyScreenState extends State<NecropsyScreen> {
  bool acknowledged = false;
  final Map<String, bool> findings = {};
  final Map<String, String> photos = {};

  static const organs = <String, List<Object>>{
    'heart': ['القلب', 'Heart', 'عضلة حمراء متماسكة، التامور شفاف ورقيق.', 'Firm red muscle; thin transparent pericardium.', <String>[]],
    'lungs': ['الرئتان', 'Lungs', 'وردية فاتحة، إسفنجية، تطفو في الماء.', 'Pale pink, spongy, float in water.', ['nec_lung_hemorrhage', 'nec_lung_consolidation', 'nec_trachea_froth']],
    'liver': ['الكبد', 'Liver', 'أحمر بني داكن، سطح أملس وحواف حادة.', 'Dark red-brown, smooth surface, sharp edges.', ['nec_liver_white_nodules', 'nec_liver_pale_necrotic']],
    'kidneys': ['الكلى', 'Kidneys', 'بنية حمراء، المحفظة تنزع بسهولة.', 'Red-brown; capsule peels easily.', <String>[]],
    'stomach': ['المعدة', 'Stomach', 'تحتوي عادة على علف وبعض الشعر.', 'Normally contains feed and some hair.', ['nec_stomach_trichobezoar']],
    'intestine': ['الأمعاء', 'Intestines', 'جدار رقيق ومحتوى متجانس.', 'Thin wall, homogeneous content.', ['nec_intestine_thickened']],
    'cecum': ['الأعور', 'Caecum', 'كبير حلزوني، محتوى شبه سائل متجانس.', 'Large, spiral, semi-fluid homogeneous content.', ['nec_cecum_impaction', 'nec_cecum_gas_fluid']],
    'spleen': ['الطحال', 'Spleen', 'صغير مستطيل داكن.', 'Small, elongated, dark.', ['nec_spleen_enlarged']],
    'repro': ['الجهاز التناسلي', 'Reproductive tract', 'الرحم ثنائي القرن، جدار رقيق وردي.', 'Bicornuate uterus, thin pink wall.', ['nec_uterus_abnormal']],
  };

  Future<void> _photo(String organ) async {
    final x = await ImagePicker().pickImage(source: ImageSource.camera, maxWidth: 1600, imageQuality: 85);
    if (x == null) return;
    final dir = await getApplicationDocumentsDirectory();
    final dest = p.join(dir.path, 'necropsy', '${organ}_${DateTime.now().millisecondsSinceEpoch}.jpg');
    await Directory(p.dirname(dest)).create(recursive: true);
    await File(x.path).copy(dest);
    await Repo.i.insert('media', {'ts': DateTime.now().toIso8601String(), 'path': dest, 'kind': 'necropsy:$organ'});
    setState(() => photos[organ] = dest);
  }

  Future<List<DbRow>> _refs(String organ) => Repo.i.query('media', where: 'kind = ?', args: ['atlas_ref:$organ'], orderBy: 'id DESC');

  Future<void> _addRef(String organ) async {
    final x = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 1600);
    if (x == null) return;
    if (!mounted) return;
    final note = await promptText(context, context.tr('وصف الصورة المرجعية (سليم/مصاب ونوع الآفة والمصدر)', 'Describe the reference image (normal/lesion, source)'));
    final dir = await getApplicationDocumentsDirectory();
    final dest = p.join(dir.path, 'atlas', '${organ}_${DateTime.now().millisecondsSinceEpoch}.jpg');
    await Directory(p.dirname(dest)).create(recursive: true);
    await File(x.path).copy(dest);
    await Repo.i.insert('media', {'ts': DateTime.now().toIso8601String(), 'path': dest, 'kind': 'atlas_ref:$organ', 'notes': note});
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final ar = context.isAr;
    if (!acknowledged) {
      return Scaffold(
        appBar: AppBar(title: Text(context.tr('التشخيص بالتشريح', 'Necropsy'))),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          const Icon(Icons.dangerous, size: 64, color: AppColors.danger),
          Text(
              context.tr(
                  'تحذير السلامة الحيوية:\n\n• لا تشرّح أي أرنب يُشتبه بإصابته بالنزف الفيروسي (RHD) أو الميكسوماتوز أو بعد نفوق مفاجئ لعدة أرانب — ضع الجثة في كيس محكم وأرسلها لمختبر بيطري معتمد.\n• التشريح عمل تخصصي؛ غير المختصين لا يُشجَّعون عليه.\n• استخدم قفازات وكمامة ونظارات ومكاناً بعيداً عن القطيع، وطهر الأدوات وتخلص من البقايا بأمان.\n• بعض الأمراض تنتقل للإنسان.',
                  'Biosecurity warning:\n\n• Do not open any rabbit suspected of RHD, myxomatosis, or after multiple sudden deaths — bag the carcass and send it to an accredited vet lab.\n• Necropsy is specialist work; non-specialists are not encouraged to perform it.\n• Use gloves, mask and eye protection, a place away from the herd, disinfect tools, dispose of remains safely.\n• Some diseases are zoonotic.'),
              style: const TextStyle(fontSize: 15)),
          const SizedBox(height: 20),
          FilledButton(
              onPressed: () => setState(() => acknowledged = true),
              child: Text(context.tr('قرأت التحذير — أنا مختص أو أعمل بإشراف بيطري', 'I have read this — I am qualified / vet-supervised'))),
        ]),
      );
    }
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('أطلس وتسجيل التشريح', 'Necropsy atlas & findings'))),
      body: ListView(children: [
        InfoBanner(
            context.tr('لا يحتوي التطبيق على صور مرجعية مرخصة مدمجة. أضف صورك المرجعية الموثقة لكل عضو لمقارنتها. التحليل الآلي لصور التشريح غير متوفر — سجّل ما تراه.',
                'No licensed reference images are bundled. Add your own documented references per organ. Automated necropsy image analysis is not available — record what you see.'),
            color: AppColors.grey),
        for (final e in organs.entries)
          ExpansionTile(
            title: Text(ar ? e.value[0] as String : e.value[1] as String),
            subtitle: Text(ar ? e.value[2] as String : e.value[3] as String, style: const TextStyle(fontSize: 12)),
            children: [
              for (final f in e.value[4] as List<String>)
                CheckboxListTile(
                  dense: true,
                  value: findings[f] == true,
                  title: Text(FactCatalog.facts[f]?[ar ? 1 : 2] ?? f),
                  onChanged: (v) => setState(() => findings[f] = v == true),
                ),
              Row(children: [
                TextButton.icon(onPressed: () => _photo(e.key), icon: const Icon(Icons.camera_alt), label: Text(context.tr('صورة العضو', 'Organ photo'))),
                TextButton.icon(onPressed: () => _addRef(e.key), icon: const Icon(Icons.add_photo_alternate), label: Text(context.tr('إضافة مرجع', 'Add reference'))),
              ]),
              FutureBuilder<List<DbRow>>(
                future: _refs(e.key),
                builder: (c, s) {
                  final refs = s.data ?? const [];
                  final mine = photos[e.key];
                  if (refs.isEmpty && mine == null) return const SizedBox.shrink();
                  return SizedBox(
                    height: 130,
                    child: ListView(scrollDirection: Axis.horizontal, children: [
                      if (mine != null)
                        Padding(
                            padding: const EdgeInsets.all(4),
                            child: Column(children: [Image.file(File(mine), height: 100), Text(context.tr('الحالة الحالية', 'This case'))])),
                      for (final r in refs)
                        Padding(
                            padding: const EdgeInsets.all(4),
                            child: Column(children: [
                              Image.file(File(r['path'] as String), height: 100),
                              SizedBox(width: 120, child: Text('${r['notes'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis)),
                            ])),
                    ]),
                  );
                },
              ),
            ],
          ),
        Padding(
          padding: const EdgeInsets.all(12),
          child: FilledButton.icon(
            onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                    builder: (_) => GuidedExamScreen(
                          necropsy: true,
                          presetFacts: {for (final e in findings.entries) if (e.value) e.key: true},
                          photoPath: photos.values.isEmpty ? null : photos.values.first,
                        ))),
            icon: const Icon(Icons.psychology),
            label: Text(context.tr('تحليل النتائج (احتمالات تشخيصية)', 'Analyse findings (diagnostic possibilities)')),
          ),
        ),
      ]),
    );
  }
}
