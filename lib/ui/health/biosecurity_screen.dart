import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_state.dart';
import '../../core/i18n.dart';
import '../../core/repo.dart';
import '../../core/theme.dart';
import '../../services/notifications.dart';
import '../widgets/common.dart';

/// Biosecurity checklists. Items follow general farm-biosecurity principles
/// (FAO / WOAH guidance); periods and products are set by the farm's vet.
class BioTemplate {
  final String key;
  final List<String> name; // [ar, en]
  final List<List<String>> items; // [ar, en]
  final String subjectAr;
  final String subjectEn;
  const BioTemplate(this.key, this.name, this.items, this.subjectAr, this.subjectEn);
}

const bioTemplates = <BioTemplate>[
  BioTemplate('visitor', ['زائر للمزرعة', 'Farm visitor'], [
    ['سُجّل اسم الزائر وسبب الزيارة', 'Visitor name and purpose recorded'],
    ['أكد أنه لم يتعامل مع أرانب أو مزارع أخرى في الفترة التي يحددها المالك', 'Confirmed no contact with other rabbits/farms within the owner-defined period'],
    ['غسل اليدين وتعقيمها عند الدخول', 'Hands washed and sanitised at entry'],
    ['لبس ملابس وأحذية خاصة بالمزرعة أو أغطية أحذية', 'Farm clothing/boots or shoe covers worn'],
    ['مرّ بحوض تعقيم الأقدام', 'Used the foot dip'],
    ['لم يدخل منطقة الحجر الصحي', 'Did not enter the quarantine area'],
    ['لم يلمس الحيوانات إلا للضرورة', 'Touched animals only when necessary'],
  ], 'اسم الزائر', 'Visitor name'),
  BioTemplate('new_animals', ['استقبال حيوانات جديدة (حجر صحي)', 'New animals (quarantine)'], [
    ['المصدر معروف وموثوق وسُجّلت حالته الصحية والتحصينات', 'Known source; health and vaccination status recorded'],
    ['وُضعت في منطقة حجر منفصلة بعيداً عن القطيع', 'Placed in a separate quarantine area away from the herd'],
    ['أدوات ومعالف ومشارب خاصة بالحجر', 'Dedicated tools, feeders and drinkers for quarantine'],
    ['خدمة الحجر بعد القطيع وليس قبله', 'Quarantine served after the herd, not before'],
    ['فحص يومي للأنف والعينين والأذنين والجلد والبراز', 'Daily check of nose, eyes, ears, skin and droppings'],
    ['مدة الحجر والتحصين حسب تعليمات الطبيب البيطري', 'Quarantine length and vaccination per the veterinarian'],
    ['لا دمج مع القطيع قبل انتهاء الحجر دون أعراض', 'No mixing before quarantine ends without signs'],
  ], 'الحيوانات/المصدر', 'Animals / source'),
  BioTemplate('cleaning', ['تنظيف وتعقيم الأقفاص', 'Cage cleaning & disinfection'], [
    ['إزالة الروث والفرشة والشعر المتراكم', 'Manure, bedding and accumulated hair removed'],
    ['غسل الأقفاص بالماء والمنظف', 'Cages washed with water and detergent'],
    ['تجفيف كامل قبل التعقيم', 'Fully dried before disinfection'],
    ['تعقيم بمطهر معتمد بالتركيز ومدة التلامس المذكورة على العبوة', 'Approved disinfectant at the label concentration and contact time'],
    ['تنظيف صناديق الولادة والمعالف والمشارب', 'Nest boxes, feeders and drinkers cleaned'],
    ['تنظيف خطوط المياه والخزان', 'Water lines and tank cleaned'],
    ['تهوية المكان قبل إعادة الحيوانات', 'Area ventilated before animals return'],
  ], 'القسم/الأقفاص', 'Section / cages'),
  BioTemplate('dead_disposal', ['التعامل مع النافق', 'Handling dead animals'], [
    ['لبس قفازات (وكمامة عند الاشتباه بمرض معدٍ)', 'Gloves worn (and mask if infectious disease suspected)'],
    ['لم يُفتح الحيوان النافق عند الاشتباه بالنزف الفيروسي أو نفوق جماعي مفاجئ', 'Carcass NOT opened if RHD or sudden mass death suspected'],
    ['وُضع في كيس محكم مباشرة', 'Placed in a sealed bag immediately'],
    ['التخلص حسب أنظمة السلطات المحلية (دفن/حرق/جهة مختصة)', 'Disposed of per local regulations (burial/incineration/authorised service)'],
    ['تعقيم القفص والأدوات بعد الإزالة', 'Cage and tools disinfected afterwards'],
    ['تسجيل النفوق في التطبيق مع الأعراض', 'Death recorded in the app with signs'],
    ['إبلاغ البيطري عند تكرار النفوق', 'Vet informed if deaths repeat'],
  ], 'رقم الحيوان/القفص', 'Animal / cage'),
  BioTemplate('daily_round', ['الجولة اليومية', 'Daily round'], [
    ['كل المشارب تعمل والماء نظيف', 'All drinkers work, water clean'],
    ['العلف متوفر وغير متعفن', 'Feed available and not mouldy'],
    ['لا حيوان خامل أو منعزل أو لا يأكل', 'No lethargic, isolated or non-eating animal'],
    ['البراز طبيعي (لا إسهال ولا انقطاع)', 'Droppings normal (no diarrhoea, not absent)'],
    ['لا إفرازات أنفية أو عطس متكرر', 'No nasal discharge or repeated sneezing'],
    ['صناديق الولادة نظيفة والمواليد دافئة', 'Nest boxes clean, kits warm'],
    ['الحرارة والتهوية مناسبتان ولا رائحة أمونيا قوية', 'Temperature and ventilation fine, no strong ammonia'],
    ['حوض تعقيم الأقدام مملوء', 'Foot dip filled'],
  ], 'القسم', 'Section'),
];

class BiosecurityScreen extends StatefulWidget {
  const BiosecurityScreen({super.key});
  @override
  State<BiosecurityScreen> createState() => _BiosecurityScreenState();
}

class _BiosecurityScreenState extends State<BiosecurityScreen> {
  List<DbRow> history = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final st = context.read<AppState>();
    history = await Repo.i.query('checklists', where: 'farm_id = ?', args: [st.farmId], orderBy: 'id DESC', limit: 50);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final ar = context.isAr;
    final st = context.watch<AppState>();
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('السلامة الحيوية', 'Biosecurity'))),
      body: ListView(children: [
        InfoBanner(
            context.tr('قوائم فحص مبنية على مبادئ السلامة الحيوية العامة (FAO / WOAH). مدد الحجر والمطهرات والتحصينات يحددها الطبيب البيطري.',
                'Checklists based on general biosecurity principles (FAO / WOAH). Quarantine periods, disinfectants and vaccines are set by the veterinarian.'),
            color: AppColors.grey),
        for (final t in bioTemplates)
          ListTile(
            leading: const Icon(Icons.playlist_add_check),
            title: Text(ar ? t.name[0] : t.name[1]),
            subtitle: Text('${t.items.length} ${context.tr('بنود', 'items')}'),
            trailing: const Icon(Icons.chevron_right),
            onTap: st.canEdit
                ? () async {
                    await Navigator.push(context, MaterialPageRoute(builder: (_) => ChecklistRunScreen(template: t)));
                    _load();
                  }
                : null,
          ),
        SectionTitle(context.tr('السجل', 'History')),
        if (history.isEmpty) EmptyState(context.tr('لا قوائم منفذة بعد', 'No completed checklists yet')),
        for (final h in history)
          Builder(builder: (_) {
            final t = bioTemplates.where((x) => x.key == h['template']).toList();
            final items = (jsonDecode((h['items_json'] as String?) ?? '[]') as List);
            final done = items.where((e) => e == true).length;
            return ListTile(
              dense: true,
              leading: Icon(h['complete'] == 1 ? Icons.verified : Icons.warning_amber, color: h['complete'] == 1 ? AppColors.ok : AppColors.warning),
              title: Text('${t.isEmpty ? h['template'] : (ar ? t.first.name[0] : t.first.name[1])} • ${h['subject'] ?? ''}'),
              subtitle: Text('${h['date']} • $done/${items.length} • ${h['done_by'] ?? ''}${(h['notes'] as String?)?.isNotEmpty == true ? ' • ${h['notes']}' : ''}'),
            );
          }),
      ]),
    );
  }
}

class ChecklistRunScreen extends StatefulWidget {
  final BioTemplate template;
  const ChecklistRunScreen({super.key, required this.template});
  @override
  State<ChecklistRunScreen> createState() => _ChecklistRunScreenState();
}

class _ChecklistRunScreenState extends State<ChecklistRunScreen> {
  late final List<bool> checked = List.filled(widget.template.items.length, false);
  final subject = TextEditingController();
  final notes = TextEditingController();
  final quarantineDays = TextEditingController();

  Future<void> _save() async {
    final st = context.read<AppState>();
    final complete = checked.every((c) => c);
    if (!complete &&
        !await confirm(context,
            context.tr('بعض البنود غير منجزة. حفظ القائمة كغير مكتملة؟', 'Some items are not done. Save as incomplete?'))) {
      return;
    }
    await Repo.i.insert('checklists', {
      'farm_id': st.farmId,
      'template': widget.template.key,
      'date': Repo.dayIso(DateTime.now()),
      'subject': subject.text.trim(),
      'items_json': jsonEncode(checked),
      'done_by': st.userName,
      'complete': complete ? 1 : 0,
      'notes': notes.text.trim(),
    });
    final q = int.tryParse(quarantineDays.text.trim());
    if (widget.template.key == 'new_animals' && q != null && q > 0) {
      final end = DateTime.now().add(Duration(days: q));
      if (!mounted) return;
      await Reminders.add(
          due: end,
          type: 'general',
          title: context.tr('نهاية الحجر الصحي: ${subject.text.trim()} — افحص قبل الدمج', 'Quarantine ends: ${subject.text.trim()} — check before mixing'));
    }
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final ar = context.isAr;
    final t = widget.template;
    return Scaffold(
      appBar: AppBar(title: Text(ar ? t.name[0] : t.name[1])),
      body: ListView(padding: const EdgeInsets.all(12), children: [
        TextField(controller: subject, decoration: InputDecoration(labelText: ar ? t.subjectAr : t.subjectEn)),
        for (var i = 0; i < t.items.length; i++)
          CheckboxListTile(
            value: checked[i],
            onChanged: (v) => setState(() => checked[i] = v ?? false),
            title: Text(ar ? t.items[i][0] : t.items[i][1]),
          ),
        if (t.key == 'new_animals')
          TextField(
              controller: quarantineDays,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(labelText: context.tr('مدة الحجر بالأيام (حسب البيطري) — لإضافة تذكير', 'Quarantine days (per vet) — adds a reminder'))),
        TextField(controller: notes, decoration: InputDecoration(labelText: context.tr('ملاحظات', 'Notes'))),
        const SizedBox(height: 16),
        FilledButton.icon(onPressed: _save, icon: const Icon(Icons.save), label: Text(context.tr('حفظ القائمة', 'Save checklist'))),
      ]),
    );
  }
}
