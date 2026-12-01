import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../core/i18n.dart';
import '../../core/theme.dart';
import '../../engines/inference.dart';
import '../../services/ai_provider.dart';
import '../../services/model_runner.dart';
import '../../services/vision_ai.dart';
import '../health/health_screen.dart';
import '../widgets/common.dart';

String factLabel(BuildContext context, String key) {
  final f = FactCatalog.facts[key];
  return f == null ? key : (context.isAr ? f[1] : f[2]);
}

/// Consent → upload → review. Nothing leaves the phone before the user sees
/// exactly which images and which text will be sent, and to which host.
Future<void> runVisionAi(
  BuildContext context, {
  required List<Uint8List> jpegs,
  String? photoPath,
  int? rabbitId,
  String contextText = '',
}) async {
  if (!await AiProvider.configured()) {
    if (context.mounted) {
      toast(
          context,
          context.tr('فعّل مزود ذكاء اصطناعي يدعم الصور من لوحة المالك ← الذكاء الاصطناعي',
              'Configure a vision-capable AI provider in Owner panel → AI'),
          error: true);
    }
    return;
  }
  final host = await AiProvider.host();
  final model = await AiProvider.model();
  if (!context.mounted) return;
  final kb = jpegs.fold<int>(0, (s, j) => s + j.length) ~/ 1024;
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(context.tr('موافقة على الإرسال', 'Consent to send')),
      content: SingleChildScrollView(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text(context.tr('سيُرسل إلى $host (النموذج: $model):', 'Will be sent to $host (model: $model):')),
          const SizedBox(height: 8),
          SizedBox(
            height: 80,
            child: ListView(scrollDirection: Axis.horizontal, children: [
              for (final j in jpegs)
                Padding(padding: const EdgeInsets.only(right: 6), child: Image.memory(j, height: 80, fit: BoxFit.cover)),
            ]),
          ),
          Text('${jpegs.length} ${context.tr('صورة', 'image(s)')} • $kb KB'),
          if (contextText.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(context.tr('ونص السياق:', 'and this context text:')),
            SelectableText(contextText, style: const TextStyle(fontSize: 12)),
          ],
          const SizedBox(height: 8),
          Text(
              context.tr('لا تُرسل أسماء أو أرقام هواتف أو بيانات مالية. النتيجة وصف مساعد وليست تشخيصاً.',
                  'No names, phone numbers or financial data are sent. The result is an assistive description, not a diagnosis.'),
              style: const TextStyle(fontSize: 12)),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: Text(context.tr('إلغاء', 'Cancel'))),
        FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(context.tr('أوافق وأرسل', 'Agree & send'))),
      ],
    ),
  );
  if (ok != true || !context.mounted) return;
  showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => const Center(child: CircularProgressIndicator()));
  try {
    final r = await VisionAi.analyze(jpegs, ar: context.isAr, context: contextText, photoPath: photoPath, rabbitId: rabbitId);
    if (!context.mounted) return;
    Navigator.pop(context);
    await Navigator.push(
        context, MaterialPageRoute(builder: (_) => AiReviewScreen(result: r, images: jpegs, photoPath: photoPath, rabbitId: rabbitId)));
  } catch (e) {
    if (!context.mounted) return;
    Navigator.pop(context);
    toast(context, '${context.tr('فشل التحليل', 'Analysis failed')}: $e', error: true);
  }
}

class AiReviewScreen extends StatefulWidget {
  final VisionAiResult result;
  final List<Uint8List> images;
  final String? photoPath;
  final int? rabbitId;
  const AiReviewScreen({super.key, required this.result, required this.images, this.photoPath, this.rabbitId});
  @override
  State<AiReviewScreen> createState() => _AiReviewScreenState();
}

class _AiReviewScreenState extends State<AiReviewScreen> {
  final Set<String> confirmed = {};

  @override
  Widget build(BuildContext context) {
    final r = widget.result;
    final present = r.observations.where((o) => o.present == true).toList();
    final unknown = r.observations.where((o) => o.present == null).toList();
    final absent = r.observations.where((o) => o.present == false).toList();
    final q = {
      'good': context.tr('جيدة', 'good'),
      'fair': context.tr('متوسطة', 'fair'),
      'poor': context.tr('ضعيفة', 'poor'),
    }[r.imageQuality];
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('مراجعة وصف الذكاء الاصطناعي', 'Review AI description'))),
      body: ListView(padding: const EdgeInsets.all(12), children: [
        InfoBanner(
            context.tr(
                'هذا وصف آلي لما يظهر في الصور من نموذج عام (${r.model})، وليس تشخيصاً ولا يحمل نسبة ثقة. أكّد بنفسك كل علامة تراها فعلاً على الحيوان قبل استخدامها.',
                'This is an automatic description of what is visible, from a general model (${r.model}); it is not a diagnosis and carries no confidence value. Confirm each sign yourself on the animal before using it.'),
            color: AppColors.warning),
        SizedBox(
          height: 110,
          child: ListView(scrollDirection: Axis.horizontal, children: [
            for (final j in widget.images)
              Padding(padding: const EdgeInsets.all(4), child: ClipRRect(borderRadius: BorderRadius.circular(6), child: Image.memory(j, height: 100))),
          ]),
        ),
        if (!r.parsed)
          InfoBanner(context.tr('تعذر قراءة رد النموذج بصيغة منظمة. النص الأصلي:', 'Could not parse a structured reply. Raw text:'),
              color: AppColors.danger),
        if (!r.parsed) SelectableText(r.raw),
        if (q != null) ListTile(leading: const Icon(Icons.photo_size_select_actual), title: Text('${context.tr('جودة الصور حسب النموذج', 'Image quality (model)')}: $q')),
        if (r.description.isNotEmpty)
          Card(child: Padding(padding: const EdgeInsets.all(12), child: Text(r.description))),
        if (present.isNotEmpty) SectionTitle(context.tr('علامات ذكر النموذج أنها ظاهرة — أكّد ما تراه', 'Signs the model reports as visible — confirm what you see')),
        for (final o in present)
          CheckboxListTile(
            value: confirmed.contains(o.fact),
            onChanged: (v) => setState(() => v == true ? confirmed.add(o.fact) : confirmed.remove(o.fact)),
            title: Text(factLabel(context, o.fact)),
            subtitle: o.evidence.isEmpty ? null : Text(o.evidence),
          ),
        if (unknown.isNotEmpty) ...[
          SectionTitle(context.tr('لا يمكن الحكم عليها من الصور', 'Cannot be judged from the images')),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(unknown.map((o) => factLabel(context, o.fact)).join('، ')),
          ),
        ],
        if (absent.isNotEmpty)
          ExpansionTile(
            title: Text('${context.tr('لم يرها النموذج', 'Not seen by the model')} (${absent.length})'),
            children: [for (final o in absent) ListTile(dense: true, title: Text(factLabel(context, o.fact)), subtitle: Text(o.evidence))],
          ),
        if (r.limitations.isNotEmpty)
          ListTile(leading: const Icon(Icons.info_outline), title: Text(context.tr('حدود التحليل', 'Limitations')), subtitle: Text(r.limitations)),
        const SizedBox(height: 12),
        FilledButton.icon(
          icon: const Icon(Icons.checklist),
          label: Text(context.tr('متابعة إلى الفحص الموجه (${confirmed.length} علامة مؤكدة)', 'Continue to guided exam (${confirmed.length} confirmed)')),
          onPressed: () => Navigator.pushReplacement(
              context,
              MaterialPageRoute(
                  builder: (_) => GuidedExamScreen(
                      photoPath: widget.photoPath, rabbitId: widget.rabbitId, presetFacts: {for (final f in confirmed) f: true}))),
        ),
      ]),
    );
  }
}

/// Result card for a validated on-device model, always with its validation data.
class ModelResultCard extends StatelessWidget {
  final ModelMeta meta;
  final List<ModelPrediction> predictions;
  final bool trial;
  final void Function(Map<String, bool> facts)? onUseFacts;
  const ModelResultCard({super.key, required this.meta, required this.predictions, this.trial = false, this.onUseFacts});

  @override
  Widget build(BuildContext context) {
    final mapped = {for (final p in predictions) if (p.fact != null) p.fact!: true};
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${context.tr('نموذج محلي', 'On-device model')}: ${meta.name}', style: const TextStyle(fontWeight: FontWeight.bold)),
          if (trial)
            Text(context.tr('تشغيل تجريبي لنموذج غير متحقق منه — للمالك فقط، لا يُستخدم في القرارات.',
                    'Trial run of a NOT validated model — owner only, not used for decisions.'),
                style: const TextStyle(color: AppColors.danger)),
          Text(meta.accuracy == null
              ? context.tr('لا توجد نتائج تحقق مسجلة', 'No validation results recorded')
              : '${context.tr('دقة التحقق', 'Validation accuracy')}: ${(meta.accuracy! * 100).toStringAsFixed(1)}% '
                  '${context.tr('على', 'on')} ${meta.testSize ?? '?'} ${context.tr('عينة', 'samples')}'
                  '${meta.dataset.isEmpty ? '' : ' • ${meta.dataset}'}'),
          if (!meta.rabbitSpecific)
            Text(context.tr('تنبيه: النموذج غير مدرب خصيصاً على الأرانب.', 'Note: the model was not trained specifically on rabbits.'),
                style: const TextStyle(color: AppColors.warning)),
          const Divider(),
          for (final p in predictions)
            ListTile(
              dense: true,
              title: Text(p.label),
              subtitle: p.fact == null ? null : Text('→ ${factLabel(context, p.fact!)}'),
              trailing: Text('${context.tr('مخرج النموذج', 'model output')} ${p.score.toStringAsFixed(2)}'),
            ),
          Text(
              context.tr('مخرج النموذج قيمة رقمية من النموذج نفسه وليس احتمال إصابة. الاعتماد على دقة التحقق أعلاه وعلى فحص الحيوان.',
                  'Model output is the model\'s own score, not a probability of disease. Rely on the validation accuracy above and on examining the animal.'),
              style: const TextStyle(fontSize: 11)),
          if (!trial && mapped.isNotEmpty && onUseFacts != null)
            TextButton.icon(
                onPressed: () => onUseFacts!(mapped),
                icon: const Icon(Icons.checklist),
                label: Text(context.tr('اقتراح العلامات المرتبطة في الفحص الموجه', 'Suggest linked signs in the guided exam'))),
        ]),
      ),
    );
  }
}
