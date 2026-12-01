import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_state.dart';
import '../../core/i18n.dart';
import '../../core/theme.dart';
import '../../engines/business.dart';
import '../../services/incidents.dart';
import '../widgets/common.dart';

/// Where are sickness and deaths concentrated? Sections of the farm with
/// counts for 7 and 30 days; 7-day clusters are flagged for isolation.
class OutbreakScreen extends StatefulWidget {
  const OutbreakScreen({super.key});
  @override
  State<OutbreakScreen> createState() => _OutbreakScreenState();
}

class _OutbreakScreenState extends State<OutbreakScreen> {
  List<Cluster> week = [];
  List<Cluster> month = [];
  bool loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final st = context.read<AppState>();
    week = await AlertScanner.clusters(st.farmId);
    month = await AlertScanner.sectionCounts(st.farmId, days: 30);
    if (mounted) setState(() => loading = false);
  }

  @override
  Widget build(BuildContext context) {
    final flagged = {for (final c in week) c.section};
    final maxCases = month.isEmpty ? 1 : month.map((c) => c.cases).reduce((a, b) => a > b ? a : b);
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('خريطة الحالات والنفوق', 'Cases & deaths map'))),
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(padding: const EdgeInsets.all(12), children: [
              InfoBanner(
                  context.tr(
                      'يُعلَّم القسم بالأحمر عند 3 حالات أو أكثر في قفصين مختلفين على الأقل خلال 7 أيام. هذا مؤشر للتحقيق والعزل وليس تشخيصاً. الأقسام تأتي من حقل "القسم" في الأقفاص.',
                      'A section turns red with ≥3 cases in ≥2 different cages within 7 days — a signal to investigate and isolate, not a diagnosis. Sections come from the cage "section" field.'),
                  color: AppColors.grey),
              if (month.isEmpty) EmptyState(context.tr('لا حالات أو نفوق خلال 30 يوماً', 'No cases or deaths in 30 days'), icon: Icons.verified),
              GridView.count(
                crossAxisCount: 2,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                childAspectRatio: 1.4,
                children: [
                  for (final c in month)
                    Card(
                      color: flagged.contains(c.section)
                          ? AppColors.danger.withOpacity(0.25)
                          : AppColors.warning.withOpacity(0.08 + 0.3 * c.cases / maxCases),
                      child: Padding(
                        padding: const EdgeInsets.all(10),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Row(children: [
                            Expanded(child: Text(c.section, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16))),
                            if (flagged.contains(c.section)) const Icon(Icons.coronavirus, color: AppColors.danger),
                          ]),
                          Text('${context.tr('حالات', 'cases')}: ${c.cases}'),
                          Text('${context.tr('نفوق', 'deaths')}: ${c.deaths}'),
                          Text('${context.tr('أقفاص', 'cages')}: ${c.cages}'),
                          Text('${fmtDate(c.first)} → ${fmtDate(c.last)}', style: const TextStyle(fontSize: 11)),
                        ]),
                      ),
                    ),
                ],
              ),
            ]),
    );
  }
}
