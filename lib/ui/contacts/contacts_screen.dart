import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app.dart' show DashboardData;
import '../../core/app_state.dart';
import '../../core/i18n.dart';
import '../../core/repo.dart';
import '../specs.dart';
import '../widgets/common.dart';
import '../widgets/entity.dart';

class ContactsScreen extends StatelessWidget {
  const ContactsScreen({super.key});
  @override
  Widget build(BuildContext context) => EntityListScreen(
        spec: Specs.contacts,
        onOpen: (c, r) => Navigator.push(c, MaterialPageRoute(builder: (_) => ContactDetail(row: r))),
      );
}

Future<String> farmStatusText(BuildContext context) async {
  final st = context.read<AppState>();
  final ar = context.isAr;
  final d = await DashboardData.load(st.farmId);
  final open = await Repo.i.query('incidents', where: "farm_id = ? AND status IN ('open','corrected','rechecking')", args: [st.farmId], orderBy: 'ts DESC', limit: 10);
  final b = StringBuffer();
  b.writeln(ar ? 'تقرير حالة — ${st.farmName} — ${fmtDate(DateTime.now())}' : 'Status report — ${st.farmName} — ${fmtDate(DateTime.now())}');
  b.writeln(ar
      ? 'الأرانب: ${d.total} • أمهات ${d.does} • ذكور ${d.bucks} • مرضى ${d.sick} • معزول ${d.isolated}'
      : 'Rabbits: ${d.total} • does ${d.does} • bucks ${d.bucks} • sick ${d.sick} • isolated ${d.isolated}');
  if (d.temp != null) b.writeln('${ar ? 'الحرارة' : 'Temp'}: ${fmt(d.temp)}°C • ${ar ? 'الرطوبة' : 'RH'}: ${fmt(d.humidity, digits: 0)}% • NH3: ${fmt(d.nh3)} ppm');
  if (open.isNotEmpty) {
    b.writeln(ar ? 'المشكلات النشطة:' : 'Active problems:');
    for (final i in open) {
      b.writeln('- [${i['severity']}] ${i['title']}');
    }
  }
  b.writeln('— AME Rabbit Smart Farm');
  return b.toString();
}

class ContactDetail extends StatelessWidget {
  final DbRow row;
  const ContactDetail({super.key, required this.row});

  Future<void> _launch(BuildContext context, Uri u) async {
    if (!await launchUrl(u, mode: LaunchMode.externalApplication) && context.mounted) {
      toast(context, context.tr('تعذر فتح التطبيق', 'Could not open app'), error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final phone = (row['phone'] as String?)?.replaceAll(RegExp(r'[^0-9+]'), '');
    final email = row['email'] as String?;
    return Scaffold(
      appBar: AppBar(title: Text('${row['name']}'), actions: [
        IconButton(
            icon: const Icon(Icons.edit),
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => EntityFormScreen(spec: Specs.contacts, row: row)))),
      ]),
      body: ListView(padding: const EdgeInsets.all(12), children: [
        Text(Labels.of(Specs.contactCategories, row['category'] as String?, context.isAr)),
        if (row['address'] != null) Text('${row['address']}'),
        if (row['notes'] != null) Text('${row['notes']}'),
        const SizedBox(height: 12),
        if (phone != null && phone.isNotEmpty) ...[
          ListTile(leading: const Icon(Icons.call), title: Text(phone), onTap: () => _launch(context, Uri(scheme: 'tel', path: phone))),
          ListTile(leading: const Icon(Icons.sms), title: Text(context.tr('رسالة نصية', 'SMS')), onTap: () => _launch(context, Uri(scheme: 'sms', path: phone))),
          ListTile(
              leading: const Icon(Icons.chat),
              title: const Text('WhatsApp'),
              onTap: () => _launch(context, Uri.parse('https://wa.me/${phone.replaceAll('+', '')}'))),
        ],
        if (email != null && email.isNotEmpty)
          ListTile(leading: const Icon(Icons.email), title: Text(email), onTap: () => _launch(context, Uri(scheme: 'mailto', path: email))),
        const Divider(),
        FilledButton.icon(
          icon: const Icon(Icons.share),
          label: Text(context.tr('مشاركة تقرير حالة المزرعة', 'Share farm status report')),
          onPressed: () async {
            final text = await farmStatusText(context);
            if (!context.mounted) return;
            final ok = await showDialog<bool>(
              context: context,
              builder: (c) => AlertDialog(
                title: Text(context.tr('موافقة على المشاركة', 'Consent to share')),
                content: SingleChildScrollView(child: Text('${context.tr('سيتم إرسال النص التالي عبر التطبيق الذي تختاره:', 'The following text will be shared via the app you choose:')}\n\n$text')),
                actions: [
                  TextButton(onPressed: () => Navigator.pop(c, false), child: Text(context.tr('إلغاء', 'Cancel'))),
                  FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(context.tr('موافق', 'Agree'))),
                ],
              ),
            );
            if (ok == true) await Share.share(text);
          },
        ),
      ]),
    );
  }
}
