import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/app_state.dart';
import '../../core/i18n.dart';
import '../../core/repo.dart';
import '../../core/security.dart';
import '../../core/theme.dart';
import '../../services/background.dart';
import '../../services/sync_service.dart';
import '../../services/web_summary.dart';
import '../widgets/common.dart';

class SyncScreen extends StatefulWidget {
  const SyncScreen({super.key});
  @override
  State<SyncScreen> createState() => _SyncScreenState();
}

class _SyncScreenState extends State<SyncScreen> {
  List<DbRow> imports = [];
  final server = TextEditingController();
  final token = TextEditingController();
  bool busy = false;
  String device = '';
  bool webOn = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    imports = await Repo.i.query('sync_imports', orderBy: 'id DESC', limit: 30);
    server.text = await SyncService.server() ?? '';
    device = await SyncService.deviceId();
    webOn = await WebSummary.enabled();
    if (mounted) setState(() {});
  }

  Future<void> _run(Future<void> Function() f) async {
    setState(() => busy = true);
    try {
      await f();
    } catch (e, st) {
      await Repo.i.logError('sync', e, st);
      if (mounted) toast(context, '$e', error: true);
    }
    if (mounted) setState(() => busy = false);
    _load();
  }

  Future<Map<String, dynamic>?> _build() async {
    final st = context.read<AppState>();
    final pkg = await SyncService.buildPackage(userName: st.userName);
    if (pkg == null && mounted) toast(context, context.tr('لا توجد سجلات جديدة للإرسال', 'No new records to send'));
    return pkg;
  }

  Future<void> _share() => _run(() async {
        final pkg = await _build();
        if (pkg == null) return;
        final f = await SyncService.writePackage(pkg);
        await Share.shareXFiles([XFile(f.path)],
            text: 'AME field package • ${(pkg['entries'] as List).length} records • ${pkg['user']}');
        await SyncService.markSent(pkg);
        if (mounted) toast(context, context.tr('أُرسلت ${(pkg['entries'] as List).length} سجلات', 'Sent ${(pkg['entries'] as List).length} records'));
      });

  Future<void> _upload() => _run(() async {
        final pkg = await _build();
        if (pkg == null) return;
        await SyncService.upload(pkg);
        await SyncService.markSent(pkg);
        if (mounted) toast(context, context.tr('رُفعت الحزمة إلى الخادم', 'Package uploaded'));
      });

  Future<void> _import() => _run(() async {
        final st = context.read<AppState>();
        final r = await FilePicker.platform.pickFiles(type: FileType.any);
        final path = r?.files.single.path;
        if (path == null) return;
        final res = await SyncService.importPackage(jsonDecode(await File(path).readAsString()), st.farmId);
        if (!mounted) return;
        toast(
            context,
            res.duplicate
                ? context.tr('هذه الحزمة استُوردت سابقاً', 'Package already imported')
                : context.tr('طُبق ${res.applied} سجل • تُخطي ${res.skipped}', 'Applied ${res.applied} • skipped ${res.skipped}'));
      });

  Future<void> _pull() => _run(() async {
        final st = context.read<AppState>();
        final res = await SyncService.pull(st.farmId);
        if (mounted) {
          toast(context,
              context.tr('${res.packages} حزمة • ${res.applied} سجل • تُخطي ${res.skipped}', '${res.packages} packages • ${res.applied} records • ${res.skipped} skipped'));
        }
      });

  @override
  Widget build(BuildContext context) {
    final st = context.watch<AppState>();
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('المزامنة بين الأجهزة', 'Device sync'))),
      body: ListView(padding: const EdgeInsets.all(12), children: [
        InfoBanner(
            context.tr(
                'طريقة العمل: (1) المالك يصدّر نسخة احتياطية ويستعيدها مرة واحدة على هاتف العامل. (2) العامل يسجل الأوزان والعلف والبيئة والأمراض والنفوق والمهام، ثم يرسل "حزمة سجلات". (3) المالك يستورد الحزمة؛ تُطابق الأرانب برقمها والأقفاص برمزها، ولا تُستورد الحزمة نفسها مرتين.',
                'How it works: (1) the owner exports a backup and restores it once on the worker phone. (2) The worker records weights, feed, environment, sickness, deaths and tasks, then sends a "field package". (3) The owner imports it; rabbits are matched by tag and cages by code, and a package is never applied twice.'),
            color: AppColors.grey),
        Text('${context.tr('معرّف هذا الجهاز', 'This device id')}: $device', style: const TextStyle(fontSize: 11)),
        if (busy) const LinearProgressIndicator(),
        SectionTitle(context.tr('إرسال سجلات هذا الجهاز', 'Send this device’s records')),
        FilledButton.icon(
            onPressed: busy ? null : _share,
            icon: const Icon(Icons.share),
            label: Text(context.tr('حزمة سجلات (واتساب/بلوتوث/بريد)', 'Field package (WhatsApp/Bluetooth/e-mail)'))),
        OutlinedButton.icon(
            onPressed: busy ? null : _upload, icon: const Icon(Icons.cloud_upload), label: Text(context.tr('رفع إلى خادم المزرعة', 'Upload to farm server'))),
        if (st.canManage) ...[
          SectionTitle(context.tr('استقبال (المالك/المدير)', 'Receive (owner/manager)')),
          FilledButton.icon(
              onPressed: busy ? null : _import, icon: const Icon(Icons.file_open), label: Text(context.tr('استيراد حزمة من ملف', 'Import package file'))),
          OutlinedButton.icon(
              onPressed: busy ? null : _pull, icon: const Icon(Icons.cloud_download), label: Text(context.tr('جلب الحزم من الخادم', 'Pull packages from server'))),
          for (final i in imports)
            ListTile(
              dense: true,
              leading: const Icon(Icons.move_to_inbox),
              title: Text('${i['ts']}'.replaceFirst('T', ' ').split('.').first),
              subtitle: Text('${i['device']} • ${i['rows']} ${context.tr('سجل', 'records')} • ${context.tr('تخطي', 'skipped')} ${i['skipped']} • ${i['notes'] ?? ''}'),
            ),
        ],
        if (st.isOwner) ...[
          SectionTitle(context.tr('خادم المزرعة (اختياري)', 'Farm server (optional)')),
          TextField(
              controller: server,
              textDirection: TextDirection.ltr,
              decoration: const InputDecoration(labelText: 'URL', hintText: 'http://192.168.1.10:8080')),
          TextField(
              controller: token,
              obscureText: true,
              decoration: InputDecoration(labelText: context.tr('رمز الوصول (AME_API_TOKEN)', 'Access token (AME_API_TOKEN)'))),
          TextButton(
              onPressed: () async {
                await Repo.i.setSetting('sync.server', server.text.trim().replaceAll(RegExp(r'/+$'), ''));
                if (token.text.isNotEmpty) await Security.saveSecret('sync.token', token.text);
                if (context.mounted) toast(context, context.tr('حُفظ', 'Saved'));
              },
              child: Text(context.tr('حفظ إعدادات الخادم', 'Save server settings'))),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: webOn,
            title: Text(context.tr('نشر لوحة المتابعة على الويب', 'Publish web dashboard')),
            subtitle: Text(context.tr('ملخص مجمّع (أعداد، بيئة، تنبيهات، مهام) يُرسل لخادمك كل ~15 دقيقة؛ افتح ‎/dashboard‎ من أي متصفح.',
                'Aggregated summary (counts, environment, alerts, tasks) sent to your server every ~15 min; open /dashboard in any browser.')),
            onChanged: (v) => _run(() async {
              await Repo.i.setSetting('web.publish', v ? '1' : '0');
              await BackgroundMonitor.refresh();
              if (v) await WebSummary.publish();
              webOn = v;
            }),
          ),
          Text(context.tr('الخادم هو backend/ المرفق بالمشروع، يعمل على حاسوب في شبكة المزرعة. على كل هاتف أدخل العنوان والرمز نفسيهما.',
              'The server is the bundled backend/, running on a PC in the farm network. Enter the same URL and token on every phone.'),
              style: const TextStyle(fontSize: 11)),
        ],
      ]),
    );
  }
}
