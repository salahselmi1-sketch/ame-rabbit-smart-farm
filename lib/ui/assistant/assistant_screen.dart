import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app.dart' show DashboardData;
import '../../core/app_state.dart';
import '../../core/i18n.dart';
import '../../core/repo.dart';
import '../../core/theme.dart';
import '../../engines/inference.dart';
import '../../services/voice.dart';
import '../../services/ai_provider.dart';
import '../../services/facts.dart';
import '../../services/incidents.dart';
import '../contacts/contacts_screen.dart' show farmStatusText;
import '../widgets/common.dart';

class _Msg {
  final bool user;
  final String text;
  final bool online;
  const _Msg(this.user, this.text, {this.online = false});
}

/// Local assistant: answers from the farm database, the encyclopedia and
/// the inference engine (works offline). Optional online model only after
/// explicit consent showing exactly what will be sent.
class LocalAssistant {
  static bool _has(String q, List<String> words) => words.any((w) => q.contains(w));

  static Future<String> answer(BuildContext context, String q0) async {
    final st = context.read<AppState>();
    final ar = context.isAr;
    final q = q0.toLowerCase();
    String t(String a, String e) => ar ? a : e;
    final d = await DashboardData.load(st.farmId);

    if (_has(q, ['تحليل', 'تشخيص', 'مشكلة', 'لماذا', 'analy', 'diagnos', 'problem', 'why'])) {
      final facts = await FactsService.collect(st.farmId);
      final rules = await FactsService.loadRules();
      final hyp = InferenceEngine(rules).evaluate(facts);
      final b = StringBuffer(t('تحليل بيانات المزرعة الحالية:\n', 'Analysis of current farm data:\n'));
      b.writeln(t('البيانات المتوفرة: ', 'Available facts: ') + (facts.isEmpty ? '-' : facts.keys.map((k) => FactCatalog.facts[k]?[ar ? 1 : 2] ?? k).join('، ')));
      if (hyp.isEmpty) {
        b.writeln(t('لا يوجد اشتباه مطابق بدرجة كافية من السجلات وحدها. للتشخيص الفردي استخدم "الفحص الموجه" في قسم الصحة.',
            'No sufficiently matching suspicion from records alone. For an individual animal use the Guided exam.'));
      }
      for (final h in hyp.take(4)) {
        b.writeln('\n• ${ar ? h.rule.nameAr : h.rule.nameEn} — ${h.strength(ar)} (${t('خطورة', 'severity')}: ${Labels.of(Labels.severity, h.rule.severity, ar)})');
        b.writeln('  ${t('استند إلى', 'Based on')}: ${h.matched.map((e) => '${FactCatalog.facts[e.condition.fact]?[ar ? 1 : 2] ?? e.condition.fact}=${e.observed is double ? (e.observed as double).toStringAsFixed(1) : e.observed}').join('، ')}');
        if (h.missing.isNotEmpty) {
          b.writeln('  ${t('معلومات ناقصة قبل التوصية', 'Missing before recommending')}: ${h.missing.map((c) => FactCatalog.facts[c.fact]?[ar ? 1 : 2] ?? c.fact).join('، ')}');
        }
        b.writeln('  ${t('مقترح', 'Suggested')}: ${(ar ? h.rule.actionsAr : h.rule.actionsEn).join(' • ')}');
        final alt = ar ? h.rule.alternativesAr : h.rule.alternativesEn;
        if (alt.isNotEmpty) b.writeln('  ${t('بدائل', 'Alternatives')}: ${alt.join(' • ')}');
      }
      return b.toString();
    }
    if (_has(q, ['مريض', 'معزول', 'sick', 'isolat'])) {
      final rs = await Repo.i.query('rabbits', where: "farm_id = ? AND status IN ('sick','isolated')", args: [st.farmId]);
      if (rs.isEmpty) return t('لا توجد أرانب مسجلة كمريضة أو معزولة.', 'No rabbits recorded as sick or isolated.');
      return '${t('الأرانب المريضة/المعزولة', 'Sick/isolated rabbits')} (${rs.length}): ${rs.map((r) => '${r['tag']} (${Labels.of(Labels.status, r['status'] as String?, ar)})').join('، ')}';
    }
    if (_has(q, ['ولاد', 'kindl', 'birth', 'due'])) {
      final ms = await Repo.i.query('matings', where: "farm_id = ? AND status = 'active'", args: [st.farmId], orderBy: 'expected_kindling');
      if (ms.isEmpty) return t('لا توجد تلقيحات نشطة.', 'No active matings.');
      return '${t('الولادات المتوقعة', 'Expected kindlings')}:\n${ms.take(15).map((m) => '• ${m['expected_kindling']} — ${t('تلقيح', 'mating')} #${m['id']} (${m['palpation_result']})').join('\n')}';
    }
    if (_has(q, ['علف', 'غذ', 'feed'])) {
      final days = await AlertScanner.feedDaysLeft(st.farmId);
      return t('استهلاك العلف في آخر 7 أيام: ${fmt(d.feed7dKg)} كغ. ${days == null ? 'لا يمكن تقدير موعد النفاد (سجّل العلف اليومي وصنف علف في المخزون).' : 'يكفي المخزون نحو ${fmt(days)} يوماً حسب الاستهلاك الفعلي.'} لتحسين التغذية استخدم "تركيب العلف" بأسعار وتحاليل موادك.',
          'Feed used last 7 days: ${fmt(d.feed7dKg)} kg. ${days == null ? 'Run-out cannot be estimated (log daily feed and keep a feed inventory item).' : 'Stock lasts about ${fmt(days)} days at actual use.'} Use the formulator with your prices and analyses to improve the diet.');
    }
    if (_has(q, ['ربح', 'خسار', 'مال', 'profit', 'loss', 'money', 'financ'])) {
      return t('هذا الشهر: إيرادات ${fmt(d.income, digits: 2)}، مصروفات ${fmt(d.expense, digits: 2)}، صافي ${fmt(d.income - d.expense, digits: 2)} ${st.currency}.',
          'This month: income ${fmt(d.income, digits: 2)}, expenses ${fmt(d.expense, digits: 2)}, net ${fmt(d.income - d.expense, digits: 2)} ${st.currency}.');
    }
    if (_has(q, ['حرار', 'رطوب', 'أمونيا', 'بيئ', 'temp', 'humid', 'ammon', 'environment'])) {
      if (d.temp == null && d.humidity == null && d.nh3 == null) {
        return t('لا توجد قراءات بيئية حديثة (آخر 6 ساعات). أدخل قراءة أو اربط حساساً.', 'No recent environment readings (6 h). Enter one or connect a sensor.');
      }
      return t('آخر القراءات: حرارة ${fmt(d.temp)}°م، رطوبة ${fmt(d.humidity, digits: 0)}%، أمونيا ${fmt(d.nh3)} ppm. المجال الأمثل للحرارة حسب Merck نحو 16–22°م.',
          'Latest: temperature ${fmt(d.temp)}°C, humidity ${fmt(d.humidity, digits: 0)}%, ammonia ${fmt(d.nh3)} ppm. Merck optimal range ≈16–22°C.');
    }
    if (_has(q, ['توسع', 'ازدحام', 'expan', 'crowd', 'capacity'])) {
      final cap = await AlertScanner.capacityUse(st.farmId);
      return cap == null
          ? t('سجّل الأقفاص وسعاتها لحساب الإشغال والتوسع (تصميم المزرعة ← التنبؤ بالتوسع).', 'Register cages and capacities to compute occupancy (Farm design → Expansion).')
          : t('إشغال الأقفاص ${(cap * 100).round()}%. راجع "التنبؤ بالتوسع" في تصميم المزرعة لمعرفة الأيام المتوقعة حتى الامتلاء.',
              'Cage occupancy ${(cap * 100).round()}%. See Farm design → Expansion forecast for projected days until full.');
    }
    if (_has(q, ['تقرير', 'report', 'ملخص', 'summary'])) {
      if (!context.mounted) return '';
      return farmStatusText(context);
    }
    if (_has(q, ['كم', 'عدد', 'قطيع', 'how many', 'count', 'herd'])) {
      return t('القطيع: ${d.total} أرنب (أمهات ${d.does}، ذكور ${d.bucks}، حوامل ${d.pregnant}، مرضعات ${d.lactating}، تسمين ${d.fattening}، مواليد قبل الفطام ${d.kits}، مرضى ${d.sick}، معزول ${d.isolated}).',
          'Herd: ${d.total} rabbits (does ${d.does}, bucks ${d.bucks}, pregnant ${d.pregnant}, lactating ${d.lactating}, fattening ${d.fattening}, kits ${d.kits}, sick ${d.sick}, isolated ${d.isolated}).');
    }
    // encyclopedia search
    final words = q.split(RegExp(r'\s+')).where((w) => w.length >= 3).toList();
    if (words.isNotEmpty) {
      final all = await Repo.i.query('diseases');
      DbRow? best;
      var bestScore = 0;
      for (final r in all) {
        final hay = '${r['name_ar']} ${r['name_en']} ${r['symptoms']} ${r['agent']}'.toLowerCase();
        final s = words.where((w) => hay.contains(w)).length;
        if (s > bestScore) {
          bestScore = s;
          best = r;
        }
      }
      if (best != null) {
        return '${best['name_ar']} (${best['name_en']})\n${best['definition'] ?? ''}\n${t('الأعراض', 'Signs')}: ${best['symptoms'] ?? '-'}\n'
            '${t('الوقاية', 'Prevention')}: ${best['prevention'] ?? '-'}\n${t('متى البيطري', 'Call the vet')}: ${best['urgent_vet'] ?? '-'}\n'
            '${t('المرجع', 'Reference')}: ${best['refs'] ?? '-'}\n${t('لا يصف التطبيق أدوية أو جرعات.', 'The app does not prescribe drugs or doses.')}';
      }
    }
    return t(
        'يمكنني الإجابة محلياً عن: عدد القطيع، المرضى، الولادات المتوقعة، العلف والمخزون، الأرباح، البيئة، التوسع، تقرير الحالة، "حلّل مشكلات المزرعة"، والبحث في الموسوعة البيطرية (اكتب اسم مرض أو عرض). فعّل المساعد عبر الإنترنت من لوحة المالك للأسئلة المفتوحة.',
        'Offline I can answer: herd counts, sick animals, expected kindlings, feed & stock, profit, environment, expansion, status report, "analyse farm problems", and encyclopedia search (type a disease or sign). Enable the online assistant in the Owner panel for open questions.');
  }
}

class AssistantScreen extends StatefulWidget {
  const AssistantScreen({super.key});
  @override
  State<AssistantScreen> createState() => _AssistantScreenState();
}

class _AssistantScreenState extends State<AssistantScreen> {
  final msgs = <_Msg>[];
  final ctl = TextEditingController();
  bool busy = false;
  bool online = false;
  bool onlineAvailable = false;
  bool speakReplies = false;
  bool listening = false;

  Future<void> _mic() async {
    final ar = context.isAr;
    if (listening) {
      await Voice.i.stopListening();
      setState(() => listening = false);
      return;
    }
    if (await Repo.i.setting('voice.consent') != '1') {
      if (!mounted) return;
      final ok = await confirm(
          context,
          context.tr('يستخدم الإدخال الصوتي خدمة التعرف على الكلام في هاتفك (قد تعالجها Google عبر الإنترنت). لا يسجل التطبيق الصوت. متابعة؟',
              "Voice input uses your phone's speech service (may be processed online by Google). The app does not record audio. Continue?"));
      if (!ok) return;
      await Repo.i.setSetting('voice.consent', '1');
    }
    try {
      setState(() => listening = true);
      await Voice.i.listen(
          ar: ar,
          onText: (t, fin) {
            if (!mounted) return;
            setState(() => ctl.text = t);
            if (fin) {
              setState(() {
                listening = false;
                speakReplies = true;
              });
              _send();
            }
          });
    } catch (e) {
      if (mounted) {
        setState(() => listening = false);
        toast(context, context.tr('التعرف على الكلام غير متوفر في هذا الهاتف', 'Speech recognition not available on this phone'), error: true);
      }
    }
  }

  void _reply(String text, {bool isOnline = false}) {
    setState(() => msgs.add(_Msg(false, text, online: isOnline)));
    if (speakReplies) Voice.i.speak(text, ar: context.isAr);
  }

  @override
  void initState() {
    super.initState();
    AiProvider.configured().then((v) => setState(() => onlineAvailable = v));
  }

  Future<void> _send() async {
    final q = ctl.text.trim();
    if (q.isEmpty) return;
    ctl.clear();
    setState(() {
      msgs.add(_Msg(true, q));
      busy = true;
    });
    try {
      if (online && onlineAvailable) {
        final ctx = await farmStatusText(context);
        if (!mounted) return;
        final ok = await showDialog<bool>(
          context: context,
          builder: (c) => AlertDialog(
            title: Text(context.tr('موافقة على إرسال البيانات', 'Consent to send data')),
            content: SingleChildScrollView(
                child: Text('${context.tr('سيُرسل سؤالك مع ملخص المزرعة التالي إلى مزود الذكاء الاصطناعي الذي حدده المالك:', 'Your question plus this farm summary will be sent to the owner-selected AI provider:')}\n\n$ctx')),
            actions: [
              TextButton(onPressed: () => Navigator.pop(c, false), child: Text(context.tr('لا، أجب محلياً', 'No, answer offline'))),
              FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(context.tr('موافق', 'Agree'))),
            ],
          ),
        );
        if (ok == true) {
          final ar = mounted && context.isAr;
          final system = 'You are an expert assistant for rabbit farm management inside the "AME Rabbit Smart Farm" app. '
              'Answer in ${ar ? 'Arabic' : 'English'}. Use the farm summary as data. Be explicit about uncertainty, list missing information before recommending, '
              'never prescribe drugs or doses (refer to a veterinarian), and never invent data, sources or contacts.\n\nFarm summary:\n$ctx';
          final history = [
            for (final m in msgs.where((m) => m.user || m.online).toList().reversed.take(8).toList().reversed)
              {'role': m.user ? 'user' : 'assistant', 'content': m.text}
          ];
          while (history.isNotEmpty && history.first['role'] != 'user') {
            history.removeAt(0);
          }
          final reply = await AiProvider.chat(system, history);
          await Repo.i.insert('audit_log', {
            'ts': DateTime.now().toIso8601String(),
            'user': Repo.i.currentUser,
            'action': 'ai_online_query',
            'table_name': 'assistant',
            'after_json': q,
          }, audit: false);
          _reply(reply, isOnline: true);
          return;
        }
      }
      if (!mounted) return;
      final a = await LocalAssistant.answer(context, q);
      _reply(a);
    } catch (e, s) {
      await Repo.i.logError('assistant', e, s);
      if (mounted) setState(() => msgs.add(_Msg(false, '${context.tr('خطأ', 'Error')}: $e')));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('المساعد الذكي', 'AI assistant')), actions: [
        IconButton(
            tooltip: context.tr('قراءة الردود بصوت', 'Read replies aloud'),
            icon: Icon(speakReplies ? Icons.volume_up : Icons.volume_off),
            onPressed: () {
              if (speakReplies) Voice.i.stopSpeaking();
              setState(() => speakReplies = !speakReplies);
            }),
        if (onlineAvailable)
          Row(children: [
            Text(context.tr('عبر الإنترنت', 'Online'), style: const TextStyle(color: Colors.white)),
            Switch(value: online, onChanged: (v) => setState(() => online = v)),
          ]),
      ]),
      body: Column(children: [
        if (!onlineAvailable)
          InfoBanner(context.tr('يعمل المساعد محلياً دون إنترنت. لتفعيل نموذج متقدم عبر الإنترنت: لوحة المالك ← الذكاء الاصطناعي.',
              'Assistant runs offline. To enable an online model: Owner panel → AI.'), color: AppColors.grey),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.all(8),
            itemCount: msgs.length,
            itemBuilder: (c, i) {
              final m = msgs[i];
              return Align(
                alignment: m.user ? AlignmentDirectional.centerEnd : AlignmentDirectional.centerStart,
                child: Container(
                  margin: const EdgeInsets.symmetric(vertical: 4),
                  padding: const EdgeInsets.all(10),
                  constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.85),
                  decoration: BoxDecoration(
                    color: m.user ? AppColors.green.withOpacity(0.15) : Theme.of(context).colorScheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    SelectableText(m.text),
                    if (!m.user)
                      Text(m.online ? context.tr('نموذج عبر الإنترنت', 'online model') : context.tr('محلي — من بيانات المزرعة', 'local — farm data'),
                          style: const TextStyle(fontSize: 10, color: Colors.grey)),
                  ]),
                ),
              );
            },
          ),
        ),
        if (busy) const LinearProgressIndicator(),
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Row(children: [
              Expanded(
                  child: TextField(
                      controller: ctl,
                      minLines: 1,
                      maxLines: 4,
                      decoration: InputDecoration(hintText: context.tr('اسأل عن مزرعتك…', 'Ask about your farm…')),
                      onSubmitted: (_) => _send())),
              IconButton(
                  tooltip: context.tr('تحدث', 'Speak'),
                  onPressed: busy ? null : _mic,
                  icon: Icon(listening ? Icons.mic : Icons.mic_none, color: listening ? AppColors.danger : null)),
              IconButton(onPressed: busy ? null : _send, icon: const Icon(Icons.send)),
            ]),
          ),
        ),
        Wrap(spacing: 6, children: [
          for (final s in [
            context.tr('حلّل مشكلات المزرعة', 'Analyse farm problems'),
            context.tr('كم عدد القطيع؟', 'How many rabbits?'),
            context.tr('الولادات المتوقعة', 'Expected kindlings'),
            context.tr('تقرير الحالة', 'Status report'),
          ])
            ActionChip(
                label: Text(s, style: const TextStyle(fontSize: 12)),
                onPressed: () {
                  ctl.text = s;
                  _send();
                }),
        ]),
        const SizedBox(height: 6),
      ]),
    );
  }
}
