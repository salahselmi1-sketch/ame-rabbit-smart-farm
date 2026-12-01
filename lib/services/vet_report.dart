import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../core/repo.dart';
import '../engines/inference.dart';
import 'reports.dart';

/// One-page case file for the veterinarian: signs, suspicions, photo,
/// environment, recent treatments/vaccinations and farm mortality.
class VetReport {
  static Future<File> build(int caseId, {required bool ar, required String farmName}) async {
    final c = (await Repo.i.get('health_cases', caseId))!;
    final rabbit = c['rabbit_id'] == null ? null : await Repo.i.get('rabbits', c['rabbit_id'] as int);
    final facts = <String, dynamic>{};
    try {
      facts.addAll(Map<String, dynamic>.from(jsonDecode((c['facts_json'] as String?) ?? '{}') as Map));
    } catch (_) {}
    String label(String k) => FactCatalog.facts[k]?[ar ? 1 : 2] ?? k;
    final positive = [for (final e in facts.entries) if (e.value == true) label(e.key)];
    final measured = [for (final e in facts.entries) if (e.value is num) '${label(e.key)}: ${e.value}'];
    final negative = [for (final e in facts.entries) if (e.value == false) label(e.key)];

    final env = <String>[];
    for (final prm in const ['temp_c', 'humidity_pct', 'nh3_ppm', 'co2_ppm']) {
      final r = await Repo.i.query('env_readings', where: 'farm_id = ? AND param = ?', args: [c['farm_id'], prm], orderBy: 'ts DESC', limit: 1);
      if (r.isNotEmpty) env.add('${label(prm)}: ${r.first['value']} (${'${r.first['ts']}'.split('T').first})');
    }
    final treatments = rabbit == null
        ? <DbRow>[]
        : await Repo.i.query('treatments', where: 'rabbit_id = ?', args: [rabbit['id']], orderBy: 'date_start DESC', limit: 5);
    final vaccines = rabbit == null
        ? <DbRow>[]
        : await Repo.i.raw(
            'SELECT v.date, p.name FROM vaccinations v LEFT JOIN products p ON p.id = v.product_id WHERE v.rabbit_id = ? ORDER BY v.date DESC LIMIT 5',
            [rabbit['id']]);
    final since = DateTime.now().subtract(const Duration(days: 7)).toIso8601String().split('T').first;
    final deaths7 = await Repo.i.count('rabbits', where: "farm_id = ? AND status = 'dead' AND exit_date >= ?", args: [c['farm_id'], since]);

    final base = await ReportService.font(false);
    final bold = await ReportService.font(true);
    final doc = pw.Document(theme: pw.ThemeData.withFont(base: base, bold: bold));
    pw.MemoryImage? photo;
    final pp = c['photo_path'] as String?;
    if (pp != null && File(pp).existsSync()) photo = pw.MemoryImage(await File(pp).readAsBytes());
    pw.Widget sec(String t, List<String> lines) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.SizedBox(height: 8),
          pw.Text(t, style: pw.TextStyle(fontWeight: pw.FontWeight.bold, color: PdfColors.green900)),
          if (lines.isEmpty) pw.Text(ar ? '—' : '—') else for (final l in lines) pw.Text('• $l', style: const pw.TextStyle(fontSize: 10)),
        ]);
    doc.addPage(pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      textDirection: ar ? pw.TextDirection.rtl : pw.TextDirection.ltr,
      margin: const pw.EdgeInsets.all(28),
      build: (_) => [
        pw.Text(ar ? 'ملف حالة للطبيب البيطري' : 'Case file for the veterinarian',
            style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold, color: PdfColors.green900)),
        pw.Text('$farmName • ${c['date']} • #${c['id']}', style: const pw.TextStyle(fontSize: 10)),
        sec(ar ? 'الحيوان' : 'Animal', [
          if (rabbit == null) (ar ? 'مستوى المزرعة/المجموعة' : 'Farm / group level'),
          if (rabbit != null) '${ar ? 'الرقم' : 'Tag'} ${rabbit['tag']} • ${rabbit['sex']} • ${ar ? 'الميلاد' : 'born'} ${rabbit['birth_date'] ?? '-'} • ${rabbit['status']}',
        ]),
        sec(ar ? 'العلامات الملاحظة' : 'Observed signs', positive),
        sec(ar ? 'قياسات' : 'Measurements', measured),
        sec(ar ? 'علامات نُفيت' : 'Signs ruled out', negative),
        sec(ar ? 'اشتباهات البرنامج (ليست تشخيصاً)' : 'App suspicions (not a diagnosis)', [if (c['suspected'] != null) '${c['suspected']}']),
        sec(ar ? 'البيئة (آخر قراءات)' : 'Environment (latest)', env),
        sec(ar ? 'آخر العلاجات' : 'Recent treatments',
            [for (final t in treatments) '${t['date_start']} • ${t['dose_text'] ?? ''} • ${t['prescribed_by'] ?? ''}']),
        sec(ar ? 'آخر التحصينات' : 'Recent vaccinations', [for (final v in vaccines) '${v['date']} • ${v['name'] ?? ''}']),
        sec(ar ? 'المزرعة' : 'Farm', ['${ar ? 'نفوق آخر 7 أيام' : 'Deaths last 7 days'}: $deaths7']),
        if ((c['notes'] as String?)?.isNotEmpty == true) sec(ar ? 'ملاحظات' : 'Notes', ['${c['notes']}']),
        if (photo != null) ...[pw.SizedBox(height: 10), pw.Center(child: pw.Image(photo, height: 260))],
        pw.SizedBox(height: 12),
        pw.Text(
            ar
                ? 'أُعد هذا الملف بواسطة AME Rabbit Smart Farm. يُرجى إرسال التشخيص والعلاج ليُسجلا في ملف الحالة.'
                : 'Prepared by AME Rabbit Smart Farm. Please reply with diagnosis and treatment to be recorded in the case.',
            style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700)),
      ],
    ));
    final dir = await getApplicationDocumentsDirectory();
    final f = File(p.join(dir.path, 'vet_case_${c['id']}_${DateTime.now().millisecondsSinceEpoch}.pdf'));
    await f.writeAsBytes(await doc.save());
    return f;
  }
}
