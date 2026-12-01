import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_state.dart';
import '../../core/i18n.dart';
import '../../core/repo.dart';
import '../../core/theme.dart';
import '../../engines/tasks.dart';
import '../../services/notifications.dart';
import '../widgets/common.dart';

/// "Today's work": every reminder created by breeding, vaccination,
/// treatment and recurring farm routines, grouped as overdue / today / next 7
/// days, with completion recorded in the audit log.
class TasksScreen extends StatefulWidget {
  const TasksScreen({super.key});
  @override
  State<TasksScreen> createState() => _TasksScreenState();
}

class _TasksScreenState extends State<TasksScreen> {
  Map<TaskBucket, List<DbRow>> groups = {};
  List<DbRow> doneRecent = [];
  bool loading = true;

  static const typeIcons = <String, IconData>{
    'palpation': Icons.touch_app,
    'nestbox': Icons.inventory,
    'kindling': Icons.child_friendly,
    'weaning': Icons.call_split,
    'rebreed': Icons.favorite,
    'vaccination': Icons.vaccines,
    'treatment': Icons.medication,
    'withdrawal': Icons.block,
    'cleaning': Icons.cleaning_services,
    'weighing': Icons.monitor_weight,
    'general': Icons.task_alt,
  };

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final open = await Repo.i.query('reminders', where: 'done = 0', orderBy: 'due');
    doneRecent = await Repo.i.query('reminders', where: 'done = 1', orderBy: 'due DESC', limit: 20);
    groups = groupTasks(open, DateTime.now());
    if (mounted) setState(() => loading = false);
  }

  Future<void> _complete(DbRow r) async {
    await Reminders.complete(r['id'] as int);
    final every = repeatDays(r);
    if (every != null) {
      final due = DateTime.parse(r['due'] as String);
      await Reminders.add(
        due: nextOccurrence(due, DateTime.now(), every),
        type: (r['type'] as String?) ?? 'general',
        title: (r['title'] as String?) ?? '',
        body: (r['body'] as String?) ?? '',
        refTable: 'repeat_days',
        refId: every,
      );
    }
    await _load();
  }

  Future<void> _add() async {
    final title = TextEditingController();
    final note = TextEditingController();
    final every = TextEditingController();
    var type = 'cleaning';
    var due = DateTime.now();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: Text(context.tr('مهمة جديدة', 'New task')),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              DropdownButtonFormField<String>(
                value: type,
                decoration: InputDecoration(labelText: context.tr('النوع', 'Type')),
                items: [
                  DropdownMenuItem(value: 'cleaning', child: Text(context.tr('تنظيف وتعقيم', 'Cleaning & disinfection'))),
                  DropdownMenuItem(value: 'weighing', child: Text(context.tr('وزن دوري', 'Routine weighing'))),
                  DropdownMenuItem(value: 'general', child: Text(context.tr('عام', 'General'))),
                ],
                onChanged: (v) => set(() => type = v ?? 'general'),
              ),
              TextField(controller: title, decoration: InputDecoration(labelText: context.tr('العنوان', 'Title'))),
              TextField(controller: note, decoration: InputDecoration(labelText: context.tr('ملاحظات', 'Notes'))),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(context.tr('التاريخ', 'Date')),
                trailing: Text(fmtDate(due)),
                onTap: () async {
                  final d = await showDatePicker(
                      context: c, initialDate: due, firstDate: DateTime(2020), lastDate: DateTime(2100));
                  if (d != null) set(() => due = d);
                },
              ),
              TextField(
                controller: every,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                    labelText: context.tr('التكرار كل (يوم) — اتركه فارغاً لمرة واحدة', 'Repeat every (days) — empty = once')),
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
    if (ok != true) return;
    if (title.text.trim().isEmpty) {
      if (mounted) toast(context, context.tr('العنوان مطلوب', 'Title is required'), error: true);
      return;
    }
    final n = int.tryParse(every.text.trim());
    await Reminders.add(
      due: due,
      type: type,
      title: title.text.trim(),
      body: note.text.trim(),
      refTable: (n != null && n > 0) ? 'repeat_days' : null,
      refId: (n != null && n > 0) ? n : null,
    );
    await _load();
  }

  Widget _tile(DbRow r, {bool overdue = false, bool done = false}) {
    final st = context.read<AppState>();
    final every = repeatDays(r);
    final body = (r['body'] as String?) ?? '';
    return ListTile(
      leading: Icon(typeIcons[r['type']] ?? Icons.task_alt, color: overdue ? AppColors.danger : null),
      title: Text((r['title'] as String?) ?? '',
          style: done ? const TextStyle(decoration: TextDecoration.lineThrough, color: Colors.grey) : null),
      subtitle: Text([
        '${r['due']}',
        if (every != null) context.tr('يتكرر كل $every يوم', 'every $every days'),
        if (body.isNotEmpty) body,
      ].join(' • ')),
      trailing: done || !st.canEdit
          ? null
          : IconButton(
              tooltip: context.tr('تم', 'Done'),
              icon: const Icon(Icons.check_circle_outline),
              onPressed: () => _complete(r),
            ),
    );
  }

  Widget _section(String title, List<DbRow> rows, Color color, {bool overdue = false}) {
    if (rows.isEmpty) return const SizedBox.shrink();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Container(
        color: color.withOpacity(0.12),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Text('$title (${rows.length})', style: TextStyle(fontWeight: FontWeight.bold, color: color)),
      ),
      for (final r in rows) _tile(r, overdue: overdue),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final st = context.watch<AppState>();
    final empty = groups.values.every((l) => l.isEmpty);
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('مهام اليوم', "Today's tasks"))),
      floatingActionButton: st.canEdit ? FloatingActionButton(onPressed: _add, child: const Icon(Icons.add_task)) : null,
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(children: [
                if (empty)
                  EmptyState(context.tr('لا توجد مهام مفتوحة. مواعيد التزاوج والتحصين والعلاج تظهر هنا تلقائياً.',
                      'No open tasks. Breeding, vaccination and treatment dates appear here automatically.')),
                _section(context.tr('متأخرة', 'Overdue'), groups[TaskBucket.overdue] ?? [], AppColors.danger, overdue: true),
                _section(context.tr('اليوم', 'Today'), groups[TaskBucket.today] ?? [], AppColors.warning),
                _section(context.tr('خلال 7 أيام', 'Next 7 days'), groups[TaskBucket.upcoming] ?? [], AppColors.green),
                _section(context.tr('لاحقاً', 'Later'), groups[TaskBucket.later] ?? [], Colors.grey),
                if (doneRecent.isNotEmpty) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                    child: Text(context.tr('أُنجزت مؤخراً', 'Recently done'), style: Theme.of(context).textTheme.titleSmall),
                  ),
                  for (final r in doneRecent) _tile(r, done: true),
                ],
              ]),
            ),
    );
  }
}
