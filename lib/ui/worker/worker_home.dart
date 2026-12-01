import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:provider/provider.dart';

import '../../core/app_state.dart';
import '../../core/i18n.dart';
import '../../core/repo.dart';
import '../../core/theme.dart';
import '../../engines/tasks.dart';
import '../environment/environment_screen.dart';
import '../herd/herd_screen.dart';
import '../incidents/incidents_screen.dart';
import '../tasks/tasks_screen.dart';
import '../widgets/common.dart';

/// Simplified home for barn work: big buttons, few words, QR first.
class WorkerHome extends StatefulWidget {
  final VoidCallback? onFullUi;
  const WorkerHome({super.key, this.onFullUi});
  @override
  State<WorkerHome> createState() => _WorkerHomeState();
}

class _WorkerHomeState extends State<WorkerHome> {
  int dueTasks = 0;
  int openIncidents = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final st = context.read<AppState>();
    dueTasks = await Repo.i.count('reminders', where: 'done = 0 AND due <= ?', args: [Repo.dayIso(DateTime.now())]);
    openIncidents = await Repo.i.count('incidents', where: "farm_id = ? AND status IN ('open','corrected','rechecking')", args: [st.farmId]);
    if (mounted) setState(() {});
  }

  Future<void> _go(Widget w) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => w));
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final st = context.watch<AppState>();
    Widget tile(IconData i, String ar, String en, VoidCallback onTap, {Color? color, int badge = 0}) => Card(
          color: color,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                Badge(isLabelVisible: badge > 0, label: Text('$badge'), child: Icon(i, size: 48)),
                const SizedBox(height: 8),
                Text(context.tr(ar, en), textAlign: TextAlign.center, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
              ]),
            ),
          ),
        );
    return Scaffold(
      appBar: AppBar(
        title: Text('${st.userName} • ${st.farmName}'),
        actions: [
          if (widget.onFullUi != null)
            IconButton(tooltip: context.tr('الواجهة الكاملة', 'Full interface'), icon: const Icon(Icons.dashboard), onPressed: widget.onFullUi),
          IconButton(tooltip: context.tr('خروج', 'Log out'), icon: const Icon(Icons.logout), onPressed: st.logout),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: GridView.count(
          crossAxisCount: 2,
          padding: const EdgeInsets.all(10),
          childAspectRatio: 1.05,
          children: [
            tile(Icons.qr_code_scanner, 'مسح QR', 'Scan QR', () => _go(const QrScanScreen()), color: AppColors.lightGreen.withOpacity(0.25)),
            tile(Icons.checklist, 'مهام اليوم', "Today's tasks", () => _go(const TasksScreen()), badge: dueTasks),
            tile(Icons.monitor_weight, 'وزن سريع', 'Quick weight', () => _go(const QuickEntryScreen(mode: QuickMode.weight))),
            tile(Icons.grass, 'تسجيل علف', 'Log feed', () => _go(const QuickEntryScreen(mode: QuickMode.feed))),
            tile(Icons.sick, 'مرض / نفوق', 'Sick / dead', () => _go(const QuickEntryScreen(mode: QuickMode.health)),
                color: AppColors.danger.withOpacity(0.08)),
            tile(Icons.thermostat, 'قراءة البيئة', 'Environment', () => _go(const EnvironmentScreen())),
            tile(Icons.warning_amber, 'التنبيهات', 'Alerts', () => _go(const IncidentsScreen()), badge: openIncidents),
            tile(Icons.pets, 'القطيع', 'Herd', () => _go(const HerdScreen())),
          ],
        ),
      ),
    );
  }
}

/// Camera QR scanner for rabbit cards printed by the app.
class QrScanScreen extends StatefulWidget {
  final bool pickOnly;
  const QrScanScreen({super.key, this.pickOnly = false});
  @override
  State<QrScanScreen> createState() => _QrScanScreenState();
}

class _QrScanScreenState extends State<QrScanScreen> {
  bool handled = false;

  Future<void> _onDetect(BarcodeCapture cap) async {
    if (handled) return;
    for (final b in cap.barcodes) {
      final q = parseFarmQr(b.rawValue);
      if (q == null || q.kind != 'rabbit') continue;
      handled = true;
      final r = await Repo.i.get('rabbits', q.id);
      if (!mounted) return;
      if (r == null) {
        toast(context, context.tr('الأرنب ${q.label} غير موجود في هذا الجهاز', 'Rabbit ${q.label} not on this device'), error: true);
        handled = false;
        return;
      }
      if (widget.pickOnly) {
        Navigator.pop(context, q.id);
      } else {
        Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => RabbitDetailScreen(id: q.id)));
      }
      return;
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(context.tr('وجّه الكاميرا إلى رمز QR', 'Point the camera at a QR code'))),
        body: MobileScanner(onDetect: _onDetect),
      );
}

enum QuickMode { weight, feed, health }

/// One-screen entry for the most frequent barn records.
class QuickEntryScreen extends StatefulWidget {
  final QuickMode mode;
  const QuickEntryScreen({super.key, required this.mode});
  @override
  State<QuickEntryScreen> createState() => _QuickEntryScreenState();
}

class _QuickEntryScreenState extends State<QuickEntryScreen> {
  final tag = TextEditingController();
  final value = TextEditingController();
  final note = TextEditingController();
  final target = TextEditingController();
  DbRow? rabbit;
  String healthKind = 'sick';
  int saved = 0;

  Future<void> _find() async {
    final st = context.read<AppState>();
    final r = await Repo.i.query('rabbits', where: 'farm_id = ? AND tag = ?', args: [st.farmId, tag.text.trim()], limit: 1);
    setState(() => rabbit = r.isEmpty ? null : r.first);
    if (r.isEmpty && mounted) toast(context, context.tr('رقم غير موجود', 'Tag not found'), error: true);
  }

  Future<void> _scan() async {
    final id = await Navigator.push<int>(context, MaterialPageRoute(builder: (_) => const QrScanScreen(pickOnly: true)));
    if (id == null) return;
    final r = await Repo.i.get('rabbits', id);
    setState(() {
      rabbit = r;
      tag.text = '${r?['tag'] ?? ''}';
    });
  }

  Future<void> _save() async {
    final st = context.read<AppState>();
    final today = Repo.dayIso(DateTime.now());
    final v = double.tryParse(value.text.replaceAll(',', '.'));
    switch (widget.mode) {
      case QuickMode.weight:
        if (rabbit == null || v == null || v <= 0 || v > 15) {
          toast(context, context.tr('اختر الأرنب وأدخل وزناً صحيحاً (كغ)', 'Pick the rabbit and a valid weight (kg)'), error: true);
          return;
        }
        await Repo.i.insert('weights', {'rabbit_id': rabbit!['id'], 'date': today, 'weight_kg': v, 'note': note.text.trim()});
        break;
      case QuickMode.feed:
        if (v == null || v <= 0) {
          toast(context, context.tr('أدخل الكمية (كغ)', 'Enter quantity (kg)'), error: true);
          return;
        }
        await Repo.i.insert('feed_logs', {
          'farm_id': st.farmId,
          'date': today,
          'target': target.text.trim().isEmpty ? 'all' : target.text.trim(),
          'quantity_kg': v,
          'note': note.text.trim(),
        });
        break;
      case QuickMode.health:
        if (rabbit == null) {
          toast(context, context.tr('اختر الأرنب', 'Pick the rabbit'), error: true);
          return;
        }
        final id = rabbit!['id'] as int;
        if (healthKind == 'dead') {
          await Repo.i.update('rabbits', id, {'status': 'dead', 'exit_date': today, 'exit_reason': note.text.trim()});
        } else {
          await Repo.i.update('rabbits', id, {'status': healthKind == 'isolated' ? 'isolated' : 'sick'});
        }
        await Repo.i.insert('health_cases', {
          'farm_id': st.farmId,
          'rabbit_id': id,
          'cage_id': rabbit!['cage_id'],
          'date': today,
          'facts_json': '{}',
          'outcome': healthKind == 'dead' ? 'dead' : null,
          'notes': '${healthKind == 'dead' ? 'death' : healthKind} — ${note.text.trim()} (${st.userName})',
        });
        break;
    }
    setState(() {
      saved++;
      value.clear();
      note.clear();
      rabbit = null;
      tag.clear();
    });
    if (mounted) toast(context, context.tr('تم الحفظ ✓', 'Saved ✓'));
  }

  @override
  Widget build(BuildContext context) {
    final big = const TextStyle(fontSize: 22);
    final needsRabbit = widget.mode != QuickMode.feed;
    return Scaffold(
      appBar: AppBar(
          title: Text(switch (widget.mode) {
        QuickMode.weight => context.tr('وزن سريع', 'Quick weight'),
        QuickMode.feed => context.tr('تسجيل علف', 'Log feed'),
        QuickMode.health => context.tr('مرض / نفوق', 'Sick / dead'),
      })),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        if (needsRabbit) ...[
          Row(children: [
            Expanded(
                child: TextField(
                    controller: tag,
                    style: big,
                    decoration: InputDecoration(labelText: context.tr('رقم الأرنب', 'Rabbit tag')),
                    onSubmitted: (_) => _find())),
            IconButton.filled(iconSize: 32, onPressed: _scan, icon: const Icon(Icons.qr_code_scanner)),
          ]),
          if (rabbit != null)
            ListTile(
                leading: const Icon(Icons.check_circle, color: AppColors.ok),
                title: Text('${rabbit!['tag']} • ${Labels.of(Labels.sex, rabbit!['sex'] as String?, context.isAr)}'),
                subtitle: Text('${Labels.of(Labels.status, rabbit!['status'] as String?, context.isAr)}'))
          else
            TextButton(onPressed: _find, child: Text(context.tr('بحث بالرقم', 'Find by tag'))),
        ],
        if (widget.mode == QuickMode.feed)
          TextField(controller: target, style: big, decoration: InputDecoration(labelText: context.tr('القسم/المجموعة', 'Section / group'))),
        if (widget.mode != QuickMode.health)
          TextField(
              controller: value,
              style: big,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(labelText: context.tr('الكمية بالكيلوغرام', 'Kilograms'))),
        if (widget.mode == QuickMode.health)
          SegmentedButton<String>(
            segments: [
              ButtonSegment(value: 'sick', label: Text(context.tr('مريض', 'Sick'))),
              ButtonSegment(value: 'isolated', label: Text(context.tr('معزول', 'Isolated'))),
              ButtonSegment(value: 'dead', label: Text(context.tr('نافق', 'Dead'))),
            ],
            selected: {healthKind},
            onSelectionChanged: (v) => setState(() => healthKind = v.first),
          ),
        TextField(controller: note, decoration: InputDecoration(labelText: context.tr('ملاحظة (اختياري)', 'Note (optional)'))),
        const SizedBox(height: 20),
        SizedBox(
          height: 64,
          child: FilledButton.icon(
              onPressed: _save, icon: const Icon(Icons.save, size: 30), label: Text(context.tr('حفظ', 'Save'), style: big)),
        ),
        if (saved > 0)
          Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text('${context.tr('سجلات محفوظة في هذه الجلسة', 'Records saved this session')}: $saved', textAlign: TextAlign.center)),
        if (widget.mode == QuickMode.health)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: InfoBanner(
                context.tr('عند نفوق عدة أرانب فجأة: لا تشرّح، اعزل القسم، وأبلغ المالك والبيطري فوراً.',
                    'If several rabbits die suddenly: do not open carcasses, isolate the section and alert the owner and vet immediately.'),
                color: AppColors.danger),
          ),
      ]),
    );
  }
}
