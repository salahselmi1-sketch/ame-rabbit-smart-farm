import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';

import '../../core/app_state.dart';
import '../../core/i18n.dart';
import '../../core/repo.dart';
import '../../core/theme.dart';
import '../../services/incidents.dart';
import '../widgets/common.dart';

class IncidentsScreen extends StatefulWidget {
  const IncidentsScreen({super.key});
  @override
  State<IncidentsScreen> createState() => _IncidentsScreenState();
}

class _IncidentsScreenState extends State<IncidentsScreen> {
  List<DbRow> active = [], closed = [];

  @override
  void initState() {
    super.initState();
    _load(first: true);
  }

  Future<void> _load({bool first = false}) async {
    final st = context.read<AppState>();
    active = await Repo.i.query('incidents',
        where: "farm_id = ? AND status IN ('open','corrected','rechecking')", args: [st.farmId], orderBy: 'ts DESC');
    closed = await Repo.i.query('incidents',
        where: "farm_id = ? AND status IN ('resolved','overridden')", args: [st.farmId], orderBy: 'ts DESC', limit: 200);
    if (first && active.any((i) => i['severity'] == 'critical' || i['severity'] == 'high')) {
      SystemSound.play(SystemSoundType.alert);
      HapticFeedback.heavyImpact();
    }
    if (mounted) setState(() {});
  }

  Future<void> _report() async {
    final st = context.read<AppState>();
    final title = TextEditingController(), details = TextEditingController(), loc = TextEditingController();
    String sev = 'medium';
    String? photo;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: Text(context.tr('الإبلاغ عن مشكلة', 'Report a problem')),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(controller: title, decoration: InputDecoration(labelText: context.tr('العنوان *', 'Title *'))),
              TextField(controller: details, maxLines: 3, decoration: InputDecoration(labelText: context.tr('التفاصيل', 'Details'))),
              TextField(controller: loc, decoration: InputDecoration(labelText: context.tr('المكان/القفص', 'Location / cage'))),
              DropdownButtonFormField<String>(
                value: sev,
                items: [for (final s in Labels.severity.keys) DropdownMenuItem(value: s, child: Text(Labels.of(Labels.severity, s, context.isAr)))],
                onChanged: (v) => set(() => sev = v!),
              ),
              TextButton.icon(
                onPressed: () async {
                  final x = await ImagePicker().pickImage(source: ImageSource.camera, maxWidth: 1600, imageQuality: 85);
                  if (x == null) return;
                  final dir = await getApplicationDocumentsDirectory();
                  final dest = p.join(dir.path, 'evidence', 'inc_${DateTime.now().millisecondsSinceEpoch}.jpg');
                  await Directory(p.dirname(dest)).create(recursive: true);
                  await File(x.path).copy(dest);
                  set(() => photo = dest);
                },
                icon: const Icon(Icons.camera_alt),
                label: Text(photo == null ? context.tr('إرفاق صورة دليل', 'Attach evidence photo') : context.tr('تم إرفاق صورة', 'Photo attached')),
              ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: Text(context.tr('إلغاء', 'Cancel'))),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(context.tr('حفظ', 'Save'))),
          ],
        ),
      ),
    );
    if (ok != true || title.text.trim().isEmpty) return;
    await IncidentService.raise(
      farmId: st.farmId,
      dedupeKey: 'user:${DateTime.now().millisecondsSinceEpoch}',
      source: 'user',
      category: 'observation',
      title: title.text.trim(),
      details: details.text.trim(),
      location: loc.text.trim(),
      severity: sev,
      evidencePath: photo,
    );
    _load();
  }

  Widget _tile(DbRow i) => Card(
        shape: RoundedRectangleBorder(side: BorderSide(color: AppColors.severity(i['severity'] as String?)), borderRadius: BorderRadius.circular(10)),
        child: ListTile(
          leading: Icon(Icons.warning_amber, color: AppColors.severity(i['severity'] as String?)),
          title: Text('${i['title']}'),
          subtitle: Text('${(i['ts'] as String).replaceFirst('T', ' ').substring(0, 16)} • ${Labels.of(Labels.incidentStatus, i['status'] as String?, context.isAr)}'
              '${i['location'] != null && (i['location'] as String).isNotEmpty ? ' • ${i['location']}' : ''}'),
          trailing: SeverityChip(i['severity'] as String? ?? 'medium'),
          onTap: () async {
            await Navigator.push(context, MaterialPageRoute(builder: (_) => IncidentDetail(id: i['id'] as int)));
            _load();
          },
        ),
      );

  @override
  Widget build(BuildContext context) {
    final st = context.watch<AppState>();
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: Text(context.tr('المراقبة والإرشاد', 'Monitoring & guidance')),
          actions: [
            IconButton(
                icon: const Icon(Icons.radar),
                tooltip: context.tr('فحص الآن', 'Scan now'),
                onPressed: () async {
                  final n = await AlertScanner.scan(st.farmId, ar: context.isAr);
                  if (context.mounted) toast(context, context.tr('تنبيهات جديدة: $n', 'New alerts: $n'));
                  _load();
                }),
          ],
          bottom: TabBar(tabs: [
            Tab(text: '${context.tr('نشطة', 'Active')} (${active.length})'),
            Tab(text: context.tr('السجل الدائم', 'Permanent log')),
          ]),
        ),
        floatingActionButton: st.canEdit
            ? FloatingActionButton.extended(onPressed: _report, icon: const Icon(Icons.report), label: Text(context.tr('إبلاغ', 'Report')))
            : null,
        body: TabBarView(children: [
          RefreshIndicator(
            onRefresh: _load,
            child: active.isEmpty
                ? ListView(children: [EmptyState(context.tr('لا توجد مشكلات نشطة', 'No active problems'), icon: Icons.check_circle)])
                : ListView(children: [for (final i in active) _tile(i)]),
          ),
          ListView(children: [for (final i in closed) _tile(i)]),
        ]),
      ),
    );
  }
}

class IncidentDetail extends StatefulWidget {
  final int id;
  const IncidentDetail({super.key, required this.id});
  @override
  State<IncidentDetail> createState() => _IncidentDetailState();
}

class _IncidentDetailState extends State<IncidentDetail> {
  DbRow? i;
  List<DbRow> events = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    i = await Repo.i.get('incidents', widget.id);
    events = await Repo.i.query('incident_events', where: 'incident_id = ?', args: [widget.id], orderBy: 'id');
    if (mounted) setState(() {});
  }

  String _action(String a) {
    const m = {
      'detected': ['اكتشاف وتسجيل', 'Detected & logged'],
      'corrected': ['المستخدم: تم التصحيح', 'User: corrected'],
      'recheck_started': ['بدء إعادة الفحص', 'Re-check started'],
      'verified_auto': ['تحقق آلي: زالت المشكلة', 'Auto-verified: condition cleared'],
      'verified_by_user': ['تحقق ميداني من المستخدم', 'Verified on site by user'],
      'recheck_failed_condition_persists': ['إعادة الفحص: المشكلة مستمرة', 'Re-check: condition persists'],
      'recheck_needs_user_verification': ['إعادة الفحص: يلزم تحقق ميداني', 'Re-check: on-site verification needed'],
      'continued_override': ['استكمال بتجاوز من المستخدم', 'Continued with user override'],
    };
    final v = m[a];
    return v == null ? a : (context.isAr ? v[0] : v[1]);
  }

  Future<void> _corrected() async {
    final note = await promptText(context, context.tr('ما الإجراء التصحيحي الذي نُفذ؟', 'What corrective action was taken?'));
    if (note == null) return;
    await IncidentService.markCorrected(widget.id, note);
    _load();
  }

  Future<void> _recheck() async {
    final auto = await AlertScanner.stillActive((i!['dedupe_key'] as String?) ?? '', (i!['farm_id'] as int?) ?? 1);
    var userVerified = false;
    var note = '';
    if (auto == null && mounted) {
      final r = await showDialog<String>(
        context: context,
        builder: (c) {
          final ctl = TextEditingController();
          var checked = false;
          return StatefulBuilder(
            builder: (c, set) => AlertDialog(
              title: Text(context.tr('تحقق ميداني', 'On-site verification')),
              content: Column(mainAxisSize: MainAxisSize.min, children: [
                Text(context.tr('هذه المشكلة لا يمكن التحقق منها آلياً. افحص المكان ثم أكد.', 'This problem cannot be verified automatically. Inspect, then confirm.')),
                CheckboxListTile(
                    value: checked,
                    onChanged: (v) => set(() => checked = v ?? false),
                    title: Text(context.tr('تحققت بنفسي من زوال المشكلة', 'I personally verified the problem is gone'))),
                TextField(controller: ctl, decoration: InputDecoration(labelText: context.tr('ملاحظة التحقق', 'Verification note'))),
              ]),
              actions: [
                TextButton(onPressed: () => Navigator.pop(c), child: Text(context.tr('إلغاء', 'Cancel'))),
                FilledButton(onPressed: () => Navigator.pop(c, checked ? 'Y:${ctl.text}' : 'N:${ctl.text}'), child: Text(context.tr('تأكيد', 'Confirm'))),
              ],
            ),
          );
        },
      );
      if (r == null) return;
      userVerified = r.startsWith('Y:');
      note = r.substring(2);
    }
    final ok = await IncidentService.recheck(widget.id, userVerified: userVerified, note: note);
    if (mounted) {
      toast(
          context,
          ok
              ? context.tr('تم التحقق — المشكلة محلولة. استؤنف سير العمل الطبيعي.', 'Verified — resolved. Normal workflow resumed.')
              : (auto == null
                  ? context.tr('لم يتم التحقق — تبقى المشكلة مفتوحة', 'Not verified — remains open')
                  : context.tr('المشكلة ما زالت قائمة حسب البيانات الحالية (أو لا توجد قراءة حديثة)', 'Condition still present per current data (or no fresh reading)')),
          error: !ok);
    }
    _load();
  }

  Future<void> _continue() async {
    final reason = await promptText(
        context,
        context.tr('الاستكمال لا يعني حل المشكلة. اكتب سبب المتابعة دون تحقق (يُسجل بشكل دائم):',
            'Continuing does not mean solved. Enter the reason to proceed without verification (permanently logged):'));
    if (reason == null) return;
    await IncidentService.continueWithOverride(widget.id, reason);
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final x = i;
    final st = context.watch<AppState>();
    if (x == null) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    final activeStatus = ['open', 'corrected', 'rechecking'].contains(x['status']);
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('تفاصيل المشكلة', 'Problem detail'))),
      body: ListView(padding: const EdgeInsets.all(12), children: [
        Row(children: [
          Expanded(child: Text('${x['title']}', style: Theme.of(context).textTheme.titleLarge)),
          SeverityChip(x['severity'] as String? ?? 'medium'),
        ]),
        const SizedBox(height: 6),
        Text('${context.tr('الحالة', 'Status')}: ${Labels.of(Labels.incidentStatus, x['status'] as String?, context.isAr)}'),
        Text('${context.tr('الوقت', 'Time')}: ${(x['ts'] as String).replaceFirst('T', ' ').substring(0, 19)}'),
        Text('${context.tr('المصدر', 'Source')}: ${x['source']} • ${x['category']}'),
        if ((x['location'] as String?)?.isNotEmpty == true) Text('${context.tr('المكان', 'Location')}: ${x['location']}'),
        if (x['cage_id'] != null) Text('${context.tr('القفص', 'Cage')}: #${x['cage_id']}'),
        if (x['rabbit_id'] != null) Text('${context.tr('الأرنب', 'Rabbit')}: #${x['rabbit_id']}'),
        if ((x['details'] as String?)?.isNotEmpty == true) ...[const SizedBox(height: 8), Text('${x['details']}')],
        if (x['probable_cause'] != null) ...[
          const SizedBox(height: 8),
          Text(context.tr('السبب المحتمل', 'Probable cause'), style: const TextStyle(fontWeight: FontWeight.bold)),
          Text('${x['probable_cause']}'),
        ],
        if (x['actions'] != null) ...[
          const SizedBox(height: 8),
          Text(context.tr('الإجراءات التصحيحية المقترحة', 'Suggested corrective actions'), style: const TextStyle(fontWeight: FontWeight.bold)),
          Text('${x['actions']}'),
        ],
        if (x['evidence_path'] != null && File(x['evidence_path'] as String).existsSync())
          Padding(padding: const EdgeInsets.only(top: 8), child: Image.file(File(x['evidence_path'] as String), height: 200)),
        if (x['override_reason'] != null)
          InfoBanner('${context.tr('سبب التجاوز', 'Override reason')}: ${x['override_reason']}', color: AppColors.warning),
        const SizedBox(height: 12),
        if (activeStatus && st.canEdit)
          Wrap(spacing: 8, runSpacing: 8, children: [
            FilledButton.icon(onPressed: _corrected, icon: const Icon(Icons.build), label: Text(context.tr('تم التصحيح', 'Corrected'))),
            FilledButton.tonalIcon(onPressed: _recheck, icon: const Icon(Icons.fact_check), label: Text(context.tr('إعادة الفحص', 'Re-check'))),
            OutlinedButton.icon(onPressed: _continue, icon: const Icon(Icons.skip_next), label: Text(context.tr('استكمال', 'Continue'))),
          ]),
        SectionTitle(context.tr('سجل الإجراءات (دائم)', 'Action log (permanent)')),
        for (final e in events)
          ListTile(
            dense: true,
            leading: const Icon(Icons.history, size: 18),
            title: Text(_action(e['action'] as String)),
            subtitle: Text('${(e['ts'] as String).replaceFirst('T', ' ').substring(0, 19)} • ${e['user'] ?? ''}${(e['note'] as String?)?.isNotEmpty == true ? '\n${e['note']}' : ''}'),
          ),
      ]),
    );
  }
}
