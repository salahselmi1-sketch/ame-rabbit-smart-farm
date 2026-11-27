import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_state.dart';
import '../../core/i18n.dart';
import '../../core/repo.dart';
import 'common.dart';

enum FType { text, multiline, number, integer, date, choice, check, ref }

class FieldSpec {
  final String name;
  final String ar;
  final String en;
  final FType type;
  final bool required;
  final Map<String, List<String>>? choices;
  final String? refTable;
  final String? refLabel; // column used as label
  final String? refWhere;
  final String? hintAr;
  final String? hintEn;
  final double? min;
  final double? max;
  const FieldSpec(this.name, this.ar, this.en,
      {this.type = FType.text,
      this.required = false,
      this.choices,
      this.refTable,
      this.refLabel,
      this.refWhere,
      this.hintAr,
      this.hintEn,
      this.min,
      this.max});
}

class EntitySpec {
  final String table;
  final String titleAr;
  final String titleEn;
  final List<FieldSpec> fields;
  final String titleField;
  final String Function(DbRow r, bool ar)? subtitle;
  final bool farmScoped;
  final String orderBy;
  final bool ownerOnlyEdit;
  final IconData icon;
  const EntitySpec({
    required this.table,
    required this.titleAr,
    required this.titleEn,
    required this.fields,
    required this.titleField,
    this.subtitle,
    this.farmScoped = false,
    this.orderBy = 'id DESC',
    this.ownerOnlyEdit = false,
    this.icon = Icons.list_alt,
  });
}

/// Generic list with search / add / edit / delete. All writes go through
/// Repo (audited). Used for every reference/master-data table.
class EntityListScreen extends StatefulWidget {
  final EntitySpec spec;
  final String? extraWhere;
  final List<Object?>? extraArgs;
  final void Function(BuildContext, DbRow)? onOpen;
  final List<Widget> headerWidgets;
  const EntityListScreen({super.key, required this.spec, this.extraWhere, this.extraArgs, this.onOpen, this.headerWidgets = const []});
  @override
  State<EntityListScreen> createState() => _EntityListScreenState();
}

class _EntityListScreenState extends State<EntityListScreen> {
  List<DbRow> rows = [];
  String q = '';
  bool loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final st = context.read<AppState>();
    final where = <String>[];
    final args = <Object?>[];
    if (widget.spec.farmScoped) {
      where.add('farm_id = ?');
      args.add(st.farmId);
    }
    if (widget.extraWhere != null) {
      where.add(widget.extraWhere!);
      args.addAll(widget.extraArgs ?? const []);
    }
    final r = await Repo.i.query(widget.spec.table,
        where: where.isEmpty ? null : where.join(' AND '), args: args, orderBy: widget.spec.orderBy);
    if (!mounted) return;
    setState(() {
      rows = r;
      loading = false;
    });
  }

  bool _canEdit(AppState st) => widget.spec.ownerOnlyEdit ? st.isOwner : st.canEdit;

  @override
  Widget build(BuildContext context) {
    final st = context.watch<AppState>();
    final ar = context.isAr;
    final filtered = q.isEmpty
        ? rows
        : rows.where((r) => r.values.any((v) => v != null && v.toString().toLowerCase().contains(q.toLowerCase()))).toList();
    return Scaffold(
      appBar: AppBar(title: Text(ar ? widget.spec.titleAr : widget.spec.titleEn)),
      floatingActionButton: _canEdit(st)
          ? FloatingActionButton(
              onPressed: () async {
                await Navigator.push(context, MaterialPageRoute(builder: (_) => EntityFormScreen(spec: widget.spec)));
                _load();
              },
              child: const Icon(Icons.add),
            )
          : null,
      body: Column(children: [
        ...widget.headerWidgets,
        Padding(
          padding: const EdgeInsets.all(8),
          child: TextField(
            decoration: InputDecoration(prefixIcon: const Icon(Icons.search), hintText: context.tr('بحث', 'Search')),
            onChanged: (v) => setState(() => q = v),
          ),
        ),
        Expanded(
          child: loading
              ? const Center(child: CircularProgressIndicator())
              : filtered.isEmpty
                  ? EmptyState(context.tr('لا توجد سجلات بعد. اضغط + للإضافة.', 'No records yet. Tap + to add.'))
                  : RefreshIndicator(
                      onRefresh: _load,
                      child: ListView.builder(
                        itemCount: filtered.length,
                        itemBuilder: (c, i) {
                          final r = filtered[i];
                          return Card(
                            child: ListTile(
                              leading: Icon(widget.spec.icon),
                              title: Text('${r[widget.spec.titleField] ?? '-'}'),
                              subtitle: widget.spec.subtitle == null ? null : Text(widget.spec.subtitle!(r, ar)),
                              onTap: () async {
                                if (widget.onOpen != null) {
                                  widget.onOpen!(context, r);
                                  return;
                                }
                                await Navigator.push(context,
                                    MaterialPageRoute(builder: (_) => EntityFormScreen(spec: widget.spec, row: r, readOnly: !_canEdit(st))));
                                _load();
                              },
                              trailing: _canEdit(st)
                                  ? IconButton(
                                      icon: const Icon(Icons.delete_outline),
                                      onPressed: () async {
                                        if (await confirm(context, context.tr('حذف السجل؟ سيتم تسجيل العملية.', 'Delete record? This is logged.'))) {
                                          await Repo.i.delete(widget.spec.table, r['id'] as int);
                                          _load();
                                        }
                                      })
                                  : null,
                            ),
                          );
                        },
                      ),
                    ),
        ),
      ]),
    );
  }
}

class EntityFormScreen extends StatefulWidget {
  final EntitySpec spec;
  final DbRow? row;
  final bool readOnly;
  final DbRow? defaults;
  const EntityFormScreen({super.key, required this.spec, this.row, this.readOnly = false, this.defaults});
  @override
  State<EntityFormScreen> createState() => _EntityFormScreenState();
}

class _EntityFormScreenState extends State<EntityFormScreen> {
  final _form = GlobalKey<FormState>();
  final Map<String, TextEditingController> _ctl = {};
  final Map<String, Object?> _val = {};
  final Map<String, List<DbRow>> _refs = {};

  @override
  void initState() {
    super.initState();
    final src = {...?widget.defaults, ...?widget.row};
    for (final f in widget.spec.fields) {
      if (f.type == FType.choice || f.type == FType.check || f.type == FType.ref || f.type == FType.date) {
        _val[f.name] = src[f.name];
      } else {
        _ctl[f.name] = TextEditingController(text: src[f.name]?.toString() ?? '');
      }
    }
    _loadRefs();
  }

  Future<void> _loadRefs() async {
    for (final f in widget.spec.fields.where((f) => f.type == FType.ref)) {
      _refs[f.name] = await Repo.i.query(f.refTable!, where: f.refWhere, orderBy: 'id DESC');
    }
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    for (final c in _ctl.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final st = context.read<AppState>();
    final v = <String, Object?>{};
    for (final f in widget.spec.fields) {
      switch (f.type) {
        case FType.number:
          final t = _ctl[f.name]!.text.trim();
          v[f.name] = t.isEmpty ? null : double.parse(t.replaceAll(',', '.'));
          break;
        case FType.integer:
          final t = _ctl[f.name]!.text.trim();
          v[f.name] = t.isEmpty ? null : int.parse(t);
          break;
        case FType.text:
        case FType.multiline:
          final t = _ctl[f.name]!.text.trim();
          v[f.name] = t.isEmpty ? null : t;
          break;
        default:
          v[f.name] = _val[f.name];
      }
    }
    if (widget.spec.farmScoped && widget.row == null) v['farm_id'] = st.farmId;
    if (widget.row != null) {
      await Repo.i.update(widget.spec.table, widget.row!['id'] as int, v);
    } else {
      await Repo.i.insert(widget.spec.table, v);
    }
    if (mounted) Navigator.pop(context, true);
  }

  String? _numValidator(FieldSpec f, String? s, bool integer) {
    final t = (s ?? '').trim();
    if (t.isEmpty) return f.required ? context.tr('مطلوب', 'Required') : null;
    final n = integer ? int.tryParse(t) : double.tryParse(t.replaceAll(',', '.'));
    if (n == null) return context.tr('قيمة رقمية غير صحيحة', 'Invalid number');
    if (f.min != null && n < f.min!) return context.tr('أقل من الحد ${f.min}', 'Below ${f.min}');
    if (f.max != null && n > f.max!) return context.tr('أكبر من الحد ${f.max}', 'Above ${f.max}');
    return null;
  }

  Widget _field(FieldSpec f) {
    final ar = context.isAr;
    final label = ar ? f.ar : f.en;
    final hint = ar ? f.hintAr : f.hintEn;
    final ro = widget.readOnly;
    switch (f.type) {
      case FType.text:
      case FType.multiline:
        return TextFormField(
          controller: _ctl[f.name],
          readOnly: ro,
          maxLines: f.type == FType.multiline ? null : 1,
          minLines: f.type == FType.multiline ? 2 : 1,
          decoration: InputDecoration(labelText: label + (f.required ? ' *' : ''), helperText: hint),
          validator: (s) => f.required && (s ?? '').trim().isEmpty ? context.tr('مطلوب', 'Required') : null,
        );
      case FType.number:
      case FType.integer:
        return TextFormField(
          controller: _ctl[f.name],
          readOnly: ro,
          keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
          decoration: InputDecoration(labelText: label + (f.required ? ' *' : ''), helperText: hint),
          validator: (s) => _numValidator(f, s, f.type == FType.integer),
        );
      case FType.date:
        final d = Repo.dt(_val[f.name]);
        return InputDecorator(
          decoration: InputDecoration(labelText: label + (f.required ? ' *' : ''), helperText: hint),
          child: Row(children: [
            Expanded(child: Text(d == null ? '-' : fmtDate(d))),
            if (!ro)
              IconButton(
                icon: const Icon(Icons.calendar_month),
                onPressed: () async {
                  final p = await showDatePicker(
                      context: context, firstDate: DateTime(2000), lastDate: DateTime(2100), initialDate: d ?? DateTime.now());
                  if (p != null) setState(() => _val[f.name] = Repo.dayIso(p));
                },
              ),
            if (!ro && d != null) IconButton(icon: const Icon(Icons.clear), onPressed: () => setState(() => _val[f.name] = null)),
          ]),
        );
      case FType.choice:
        final cur = _val[f.name] as String?;
        return DropdownButtonFormField<String>(
          value: f.choices!.containsKey(cur) ? cur : null,
          decoration: InputDecoration(labelText: label + (f.required ? ' *' : '')),
          items: [
            for (final e in f.choices!.entries) DropdownMenuItem(value: e.key, child: Text(ar ? e.value[0] : e.value[1]))
          ],
          onChanged: ro ? null : (v) => setState(() => _val[f.name] = v),
          validator: (v) => f.required && v == null ? context.tr('مطلوب', 'Required') : null,
        );
      case FType.check:
        return CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(label),
          subtitle: hint == null ? null : Text(hint),
          value: (_val[f.name] as int? ?? 0) == 1,
          onChanged: ro ? null : (v) => setState(() => _val[f.name] = v == true ? 1 : 0),
        );
      case FType.ref:
        final list = _refs[f.name] ?? const [];
        final cur = _val[f.name] as int?;
        return DropdownButtonFormField<int>(
          value: list.any((r) => r['id'] == cur) ? cur : null,
          isExpanded: true,
          decoration: InputDecoration(labelText: label + (f.required ? ' *' : '')),
          items: [
            for (final r in list) DropdownMenuItem(value: r['id'] as int, child: Text('${r[f.refLabel ?? 'name'] ?? r['id']}'))
          ],
          onChanged: ro ? null : (v) => setState(() => _val[f.name] = v),
          validator: (v) => f.required && v == null ? context.tr('مطلوب', 'Required') : null,
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final ar = context.isAr;
    return Scaffold(
      appBar: AppBar(
        title: Text('${ar ? widget.spec.titleAr : widget.spec.titleEn}${widget.row == null ? '' : ' #${widget.row!['id']}'}'),
        actions: [if (!widget.readOnly) IconButton(icon: const Icon(Icons.save), onPressed: _save)],
      ),
      body: Form(
        key: _form,
        child: ListView(padding: const EdgeInsets.all(12), children: [
          for (final f in widget.spec.fields) Padding(padding: const EdgeInsets.only(bottom: 10), child: _field(f)),
          if (!widget.readOnly)
            FilledButton.icon(onPressed: _save, icon: const Icon(Icons.save), label: Text(context.tr('حفظ', 'Save'))),
        ]),
      ),
    );
  }
}
