import 'dart:convert';
import 'dart:io';

import 'package:excel/excel.dart' as xl;
import 'package:flutter/services.dart' show rootBundle;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

class ReportSection {
  final String heading;
  final List<String> headers;
  final List<List<String>> rows;
  final String? note;
  const ReportSection(this.heading, this.headers, this.rows, {this.note});
}

class ReportData {
  final String title;
  final String subtitle;
  final List<ReportSection> sections;
  const ReportData(this.title, this.subtitle, this.sections);

  Map<String, dynamic> toJson() => {
        'title': title,
        'subtitle': subtitle,
        'generated_at': DateTime.now().toIso8601String(),
        'sections': [
          for (final s in sections)
            {
              'heading': s.heading,
              'note': s.note,
              'rows': [
                for (final r in s.rows) {for (var i = 0; i < s.headers.length; i++) s.headers[i]: i < r.length ? r[i] : ''}
              ],
            }
        ],
      };
}

/// Exports reports to PDF (Arabic RTL with bundled DejaVu Sans), Excel, CSV
/// and JSON. Files are written to the app documents folder.
class ReportService {
  static Future<pw.Font> font(bool bold) => _font(bold);

  static Future<pw.Font> _font(bool bold) async =>
      pw.Font.ttf(await rootBundle.load(bold ? 'assets/fonts/DejaVuSans-Bold.ttf' : 'assets/fonts/DejaVuSans.ttf'));

  static Future<File> _file(String name) async {
    final dir = await getApplicationDocumentsDirectory();
    final stamp = DateTime.now().toIso8601String().replaceAll(':', '-').split('.').first;
    return File(p.join(dir.path, '${name}_$stamp'));
  }

  static String _safe(String s) => s.replaceAll(RegExp(r'[^A-Za-z0-9_\-]'), '_');

  static Future<File> pdf(ReportData d, {bool rtl = true}) async {
    final base = await _font(false);
    final bold = await _font(true);
    final doc = pw.Document(theme: pw.ThemeData.withFont(base: base, bold: bold));
    final dir = rtl ? pw.TextDirection.rtl : pw.TextDirection.ltr;
    doc.addPage(pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      textDirection: dir,
      margin: const pw.EdgeInsets.all(28),
      header: (c) => pw.Text('AME Rabbit Smart Farm — ${d.title}',
          style: pw.TextStyle(fontSize: 9, color: PdfColors.grey700)),
      footer: (c) => pw.Text('${c.pageNumber}/${c.pagesCount}', style: const pw.TextStyle(fontSize: 9)),
      build: (c) => [
        pw.Text(d.title, style: pw.TextStyle(fontSize: 20, fontWeight: pw.FontWeight.bold, color: PdfColors.green900)),
        pw.Text(d.subtitle, style: const pw.TextStyle(fontSize: 10)),
        pw.SizedBox(height: 12),
        for (final s in d.sections) ...[
          pw.Text(s.heading, style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold)),
          if (s.note != null) pw.Text(s.note!, style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700)),
          pw.SizedBox(height: 4),
          if (s.rows.isEmpty)
            pw.Text(rtl ? 'لا توجد بيانات مسجلة' : 'No recorded data')
          else
            pw.TableHelper.fromTextArray(
              headers: s.headers,
              data: s.rows,
              headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 9),
              cellStyle: const pw.TextStyle(fontSize: 8),
              headerDecoration: const pw.BoxDecoration(color: PdfColors.green100),
              cellAlignment: rtl ? pw.Alignment.centerRight : pw.Alignment.centerLeft,
            ),
          pw.SizedBox(height: 14),
        ],
      ],
    ));
    final f = await _file(_safe(d.title));
    final out = File('${f.path}.pdf');
    await out.writeAsBytes(await doc.save());
    return out;
  }

  static Future<File> excel(ReportData d) async {
    final book = xl.Excel.createExcel();
    final sheet = book['Sheet1'];
    sheet.appendRow([xl.TextCellValue(d.title)]);
    sheet.appendRow([xl.TextCellValue(d.subtitle)]);
    for (final s in d.sections) {
      sheet.appendRow([xl.TextCellValue('')]);
      sheet.appendRow([xl.TextCellValue(s.heading)]);
      sheet.appendRow([for (final h in s.headers) xl.TextCellValue(h)]);
      for (final r in s.rows) {
        sheet.appendRow([
          for (final c in r) double.tryParse(c) != null ? xl.DoubleCellValue(double.parse(c)) : xl.TextCellValue(c)
        ]);
      }
    }
    final bytes = book.save();
    final f = await _file(_safe(d.title));
    final out = File('${f.path}.xlsx');
    await out.writeAsBytes(bytes ?? const []);
    return out;
  }

  static String _csvCell(String v) =>
      (v.contains(',') || v.contains('"') || v.contains('\n')) ? '"${v.replaceAll('"', '""')}"' : v;

  static Future<File> csv(ReportData d) async {
    final b = StringBuffer('﻿'); // BOM so Excel opens Arabic correctly
    for (final s in d.sections) {
      b.writeln(_csvCell(s.heading));
      b.writeln(s.headers.map(_csvCell).join(','));
      for (final r in s.rows) {
        b.writeln(r.map(_csvCell).join(','));
      }
      b.writeln();
    }
    final f = await _file(_safe(d.title));
    final out = File('${f.path}.csv');
    await out.writeAsString(b.toString());
    return out;
  }

  static Future<File> json(ReportData d) async {
    final f = await _file(_safe(d.title));
    final out = File('${f.path}.json');
    await out.writeAsString(const JsonEncoder.withIndent('  ').convert(d.toJson()));
    return out;
  }

  /// Printable QR identity cards (8 per A4 page).
  static Future<File> qrCards(List<Map<String, String>> cards, {bool rtl = true}) async {
    final base = await _font(false);
    final bold = await _font(true);
    final doc = pw.Document(theme: pw.ThemeData.withFont(base: base, bold: bold));
    final dir = rtl ? pw.TextDirection.rtl : pw.TextDirection.ltr;
    for (var i = 0; i < cards.length; i += 8) {
      final page = cards.sublist(i, i + 8 > cards.length ? cards.length : i + 8);
      doc.addPage(pw.Page(
        pageFormat: PdfPageFormat.a4,
        textDirection: dir,
        margin: const pw.EdgeInsets.all(20),
        build: (c) => pw.Wrap(spacing: 10, runSpacing: 10, children: [
          for (final card in page)
            pw.Container(
              width: 260,
              height: 175,
              padding: const pw.EdgeInsets.all(8),
              decoration: pw.BoxDecoration(border: pw.Border.all(color: PdfColors.green800, width: 1.2)),
              child: pw.Row(children: [
                pw.BarcodeWidget(barcode: pw.Barcode.qrCode(), data: card['qr'] ?? '', width: 95, height: 95),
                pw.SizedBox(width: 8),
                pw.Expanded(
                  child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
                    pw.Text(card['title'] ?? '', style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold)),
                    for (final line in (card['lines'] ?? '').split('\n'))
                      pw.Text(line, style: const pw.TextStyle(fontSize: 9)),
                  ]),
                ),
              ]),
            ),
        ]),
      ));
    }
    final f = await _file('qr_cards');
    final out = File('${f.path}.pdf');
    await out.writeAsBytes(await doc.save());
    return out;
  }
}
