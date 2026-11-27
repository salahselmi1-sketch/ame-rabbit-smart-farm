import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_state.dart';
import '../../core/i18n.dart';
import '../../core/repo.dart';
import '../../core/theme.dart';
import '../../engines/finance.dart';
import '../specs.dart';
import '../widgets/common.dart';
import '../widgets/entity.dart';

class FinanceScreen extends StatelessWidget {
  const FinanceScreen({super.key});
  @override
  Widget build(BuildContext context) => DefaultTabController(
        length: 4,
        child: Scaffold(
          appBar: AppBar(
            title: Text(context.tr('الإدارة المالية', 'Finance')),
            actions: [
              IconButton(
                  tooltip: context.tr('المعاملات', 'Transactions'),
                  icon: const Icon(Icons.receipt_long),
                  onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => EntityListScreen(spec: Specs.transactions)))),
            ],
            bottom: TabBar(isScrollable: true, tabs: [
              Tab(text: context.tr('الأرباح والخسائر', 'Profit & loss')),
              Tab(text: context.tr('نقطة التعادل والعائد', 'Break-even & ROI')),
              Tab(text: context.tr('دراسة الجدوى', 'Feasibility study')),
              Tab(text: context.tr('أسعار الصرف', 'Exchange rates')),
            ]),
          ),
          body: const TabBarView(children: [PnlTab(), BreakEvenTab(), FeasibilityTab(), FxTab()]),
        ),
      );
}

Future<Map<String, double>> loadFx() async {
  final s = await Repo.i.settingsWithPrefix('fx.');
  return {for (final e in s.entries) e.key.substring(3): double.tryParse(e.value) ?? 0};
}

class PnlTab extends StatefulWidget {
  const PnlTab({super.key});
  @override
  State<PnlTab> createState() => _PnlTabState();
}

class _PnlTabState extends State<PnlTab> {
  DateTimeRange? range;
  ProfitLoss? pl;
  Map<String, double> unconverted = {};
  double debtsOwed = 0, debtsDue = 0;
  double kgSold = 0, headSold = 0;
  List<double> monthly = [];
  List<String> months = [];

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    range = DateTimeRange(start: DateTime(now.year, 1, 1), end: now);
    _load();
  }

  Future<void> _load() async {
    final st = context.read<AppState>();
    final fx = await loadFx();
    final rows = await Repo.i.query('transactions',
        where: 'farm_id = ? AND date BETWEEN ? AND ?', args: [st.farmId, Repo.dayIso(range!.start), Repo.dayIso(range!.end)], orderBy: 'date');
    final txns = <Txn>[];
    unconverted = {};
    kgSold = 0;
    headSold = 0;
    final byMonth = <String, double>{};
    for (final r in rows) {
      final cur = (r['currency'] as String?) ?? st.currency;
      var amt = Repo.d(r['amount']) ?? 0;
      if (cur != st.currency) {
        final rate = fx[cur];
        if (rate == null || rate <= 0) {
          unconverted[cur] = (unconverted[cur] ?? 0) + (r['type'] == 'income' ? amt : -amt);
          continue;
        }
        amt *= rate;
      }
      final inc = r['type'] == 'income';
      txns.add(Txn(DateTime.parse(r['date'] as String), inc, (r['category'] as String?) ?? 'other', amt));
      final m = (r['date'] as String).substring(0, 7);
      byMonth[m] = (byMonth[m] ?? 0) + (inc ? amt : -amt);
      if (inc && (r['category'] == 'sales_live' || r['category'] == 'sales_meat')) {
        kgSold += Repo.d(r['kg']) ?? 0;
        headSold += Repo.d(r['qty']) ?? 0;
      }
    }
    pl = FinanceEngine.profitLoss(txns);
    debtsOwed = await Repo.i.sum('transactions', 'amount', where: "farm_id = ? AND is_debt = 1 AND paid = 0 AND type = 'income'", args: [st.farmId]);
    debtsDue = await Repo.i.sum('transactions', 'amount', where: "farm_id = ? AND is_debt = 1 AND paid = 0 AND type = 'expense'", args: [st.farmId]);
    months = byMonth.keys.toList()..sort();
    monthly = [for (final m in months) byMonth[m]!];
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final st = context.watch<AppState>();
    final ar = context.isAr;
    final p = pl;
    if (p == null) return const Center(child: CircularProgressIndicator());
    final cur = st.currency;
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(children: [
        ListTile(
          leading: const Icon(Icons.date_range),
          title: Text('${fmtDate(range!.start)} → ${fmtDate(range!.end)}'),
          onTap: () async {
            final r = await showDateRangePicker(context: context, firstDate: DateTime(2010), lastDate: DateTime(2100), initialDateRange: range);
            if (r != null) {
              range = r;
              _load();
            }
          },
        ),
        KpiTile(label: context.tr('الإيرادات', 'Income'), value: '${fmt(p.income, digits: 2)} $cur', icon: Icons.arrow_downward, color: AppColors.ok),
        KpiTile(label: context.tr('المصروفات', 'Expenses'), value: '${fmt(p.expenses, digits: 2)} $cur', icon: Icons.arrow_upward, color: AppColors.danger),
        KpiTile(
            label: context.tr('صافي الربح/الخسارة', 'Net profit/loss'),
            value: '${fmt(p.net, digits: 2)} $cur',
            icon: Icons.account_balance,
            color: p.net >= 0 ? AppColors.ok : AppColors.danger),
        if (unconverted.isNotEmpty)
          InfoBanner(
              '${context.tr('معاملات بعملات بلا سعر صرف (غير مشمولة)', 'Transactions in currencies without exchange rate (excluded)')}: ${unconverted.entries.map((e) => '${e.key} ${fmt(e.value, digits: 2)}').join(', ')}'),
        ListTile(title: Text(context.tr('ديون لنا غير محصلة', 'Receivables (unpaid)')), trailing: Text(fmt(debtsOwed, digits: 2))),
        ListTile(title: Text(context.tr('ديون علينا غير مسددة', 'Payables (unpaid)')), trailing: Text(fmt(debtsDue, digits: 2))),
        ListTile(
            title: Text(context.tr('تكلفة إنتاج الأرنب المباع (المصروفات ÷ المباع)', 'Cost per rabbit sold (expenses ÷ head sold)')),
            trailing: Text(headSold > 0 ? fmt(p.expenses / headSold, digits: 2) : '-')),
        ListTile(
            title: Text(context.tr('تكلفة إنتاج كغ (المصروفات ÷ كغ مباع)', 'Cost per kg (expenses ÷ kg sold)')),
            trailing: Text(FinanceEngine.costPerKg(p.expenses, kgSold) == null ? '-' : fmt(FinanceEngine.costPerKg(p.expenses, kgSold), digits: 2))),
        SectionTitle(context.tr('حسب البند', 'By category')),
        for (final e in (p.byCategory.entries.toList()..sort((a, b) => a.value.compareTo(b.value))))
          ListTile(
              dense: true,
              title: Text(Labels.of(Specs.txnCategories, e.key, ar)),
              trailing: Text(fmt(e.value, digits: 2), style: TextStyle(color: e.value < 0 ? AppColors.danger : AppColors.ok))),
        SectionTitle(context.tr('الصافي الشهري', 'Monthly net')),
        Padding(padding: const EdgeInsets.all(8), child: SimpleChart(values: monthly, labels: months.map((m) => m.substring(2)).toList(), bars: true)),
        if (monthly.length >= 3) ...[
          Builder(builder: (_) {
            final avg = monthly.reduce((a, b) => a + b) / monthly.length;
            return ListTile(
              title: Text(context.tr('توقع الأشهر الثلاثة القادمة (متوسط الأشهر المسجلة)', 'Next 3 months projection (mean of recorded months)')),
              subtitle: Text(context.tr('توقع إحصائي بسيط وليس نتيجة فعلية', 'Simple statistical projection, not an actual result')),
              trailing: Text(fmt(avg * 3, digits: 2)),
            );
          }),
        ],
        const SizedBox(height: 20),
      ]),
    );
  }
}

class BreakEvenTab extends StatefulWidget {
  const BreakEvenTab({super.key});
  @override
  State<BreakEvenTab> createState() => _BreakEvenTabState();
}

class _BreakEvenTabState extends State<BreakEvenTab> {
  final fixed = TextEditingController(), price = TextEditingController(), varc = TextEditingController();
  final invest = TextEditingController(), net = TextEditingController();
  double? _v(TextEditingController c) => double.tryParse(c.text.replaceAll(',', '.'));
  @override
  Widget build(BuildContext context) {
    final be = (_v(fixed) != null && _v(price) != null && _v(varc) != null) ? FinanceEngine.breakEvenUnits(_v(fixed)!, _v(price)!, _v(varc)!) : null;
    final roi = (_v(invest) != null && _v(net) != null) ? FinanceEngine.roi(_v(net)!, _v(invest)!) : null;
    final pb = (_v(invest) != null && _v(net) != null) ? FinanceEngine.paybackYears(_v(invest)!, _v(net)!) : null;
    Widget f(TextEditingController c, String ar, String en) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: TextField(controller: c, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(labelText: context.tr(ar, en)), onChanged: (_) => setState(() {})));
    return ListView(padding: const EdgeInsets.all(12), children: [
      SectionTitle(context.tr('نقطة التعادل', 'Break-even')),
      f(fixed, 'التكاليف الثابتة للفترة', 'Fixed costs for the period'),
      f(price, 'سعر بيع الوحدة (أرنب أو كغ)', 'Selling price per unit (rabbit or kg)'),
      f(varc, 'التكلفة المتغيرة للوحدة', 'Variable cost per unit'),
      ListTile(
          title: Text(context.tr('وحدات التعادل', 'Break-even units')),
          trailing: Text(be == null ? (_v(price) != null && _v(varc) != null ? context.tr('لا تعادل: السعر ≤ التكلفة المتغيرة', 'none: price ≤ variable cost') : '-') : fmt(be, digits: 0))),
      SectionTitle(context.tr('العائد على الاستثمار', 'Return on investment')),
      f(invest, 'الاستثمار', 'Investment'),
      f(net, 'صافي الربح السنوي', 'Annual net profit'),
      ListTile(title: const Text('ROI %'), trailing: Text(fmt(roi, digits: 1))),
      ListTile(title: Text(context.tr('فترة الاسترداد (سنة)', 'Payback (years)')), trailing: Text(fmt(pb, digits: 1))),
    ]);
  }
}

class FeasibilityTab extends StatefulWidget {
  const FeasibilityTab({super.key});
  @override
  State<FeasibilityTab> createState() => _FeasibilityTabState();
}

class _FeasibilityTabState extends State<FeasibilityTab> {
  static const fields = <String, List<String>>{
    'does': ['عدد الأمهات', 'Does'],
    'bucks': ['عدد الذكور', 'Bucks'],
    'litters': ['البطون/أم/سنة', 'Litters/doe/year'],
    'born': ['المواليد الأحياء/بطن', 'Born alive/litter'],
    'preMort': ['نفوق قبل الفطام (0–1)', 'Pre-weaning mortality (0–1)'],
    'fatMort': ['نفوق التسمين (0–1)', 'Fattening mortality (0–1)'],
    'mktKg': ['وزن التسويق كغ', 'Market weight kg'],
    'weanKg': ['وزن الفطام كغ', 'Weaning weight kg'],
    'fcr': ['معدل التحويل في التسمين', 'Fattening FCR'],
    'doeFeed': ['علف الأم مع صغارها قبل الفطام (كغ/سنة)', 'Doe + litter feed (kg/year)'],
    'buckFeed': ['علف الذكر (كغ/سنة)', 'Buck feed (kg/year)'],
    'feedPrice': ['سعر كغ العلف', 'Feed price/kg'],
    'salePrice': ['سعر بيع كغ وزن حي', 'Sale price/kg live'],
    'stockCost': ['سعر شراء رأس التربية', 'Breeding stock price/head'],
    'cages': ['تكلفة الأقفاص والمعدات', 'Cages & equipment cost'],
    'building': ['تكلفة المبنى', 'Building cost'],
    'otherCapex': ['استثمارات أخرى', 'Other capex'],
    'labour': ['العمالة/سنة', 'Labour/year'],
    'vet': ['أدوية وتحصينات لكل أم/سنة', 'Vet & vaccines per doe/year'],
    'energy': ['كهرباء ومياه/سنة', 'Energy & water/year'],
    'maint': ['صيانة/سنة', 'Maintenance/year'],
    'otherOpex': ['مصاريف أخرى/سنة', 'Other opex/year'],
    'manure': ['إيراد السماد/سنة', 'Manure income/year'],
    'replace': ['نسبة إحلال الأمهات/سنة (0–1)', 'Doe replacement rate/year (0–1)'],
    'years': ['عدد سنوات الدراسة', 'Study years'],
    'rate': ['معدل الخصم (0–1)', 'Discount rate (0–1)'],
    'pess': ['معامل السيناريو المتشائم', 'Pessimistic factor'],
    'opt': ['معامل السيناريو المتفائل', 'Optimistic factor'],
  };
  final Map<String, TextEditingController> c = {for (final k in fields.keys) k: TextEditingController()};
  Map<String, FeasibilityResult>? res;
  List<String> missing = [];

  @override
  void initState() {
    super.initState();
    c['years']!.text = '5';
    c['pess']!.text = '0.85';
    c['opt']!.text = '1.10';
    c['manure']!.text = '0';
    c['replace']!.text = '0';
  }

  double? _v(String k) => double.tryParse(c[k]!.text.replaceAll(',', '.'));

  void _run() {
    const optional = {'manure', 'replace', 'otherCapex', 'otherOpex', 'pess', 'opt'};
    missing = [for (final k in fields.keys) if (!optional.contains(k) && _v(k) == null) k];
    if (missing.isNotEmpty) {
      setState(() => res = null);
      return;
    }
    final i = FeasibilityInput(
      does: _v('does')!.round(),
      bucks: _v('bucks')!.round(),
      littersPerDoeYear: _v('litters')!,
      bornAlivePerLitter: _v('born')!,
      preWeaningMortality: _v('preMort')!,
      fatteningMortality: _v('fatMort')!,
      marketWeightKg: _v('mktKg')!,
      weaningWeightKg: _v('weanKg')!,
      fcrFattening: _v('fcr')!,
      doeFeedKgPerYear: _v('doeFeed')!,
      buckFeedKgPerYear: _v('buckFeed')!,
      feedPricePerKg: _v('feedPrice')!,
      salePricePerKgLive: _v('salePrice')!,
      breedingStockCostPerHead: _v('stockCost')!,
      cagesAndEquipmentCost: _v('cages')!,
      buildingCost: _v('building')!,
      otherCapex: _v('otherCapex') ?? 0,
      labourPerYear: _v('labour')!,
      vetMedsPerDoeYear: _v('vet')!,
      energyWaterPerYear: _v('energy')!,
      maintenancePerYear: _v('maint')!,
      otherOpexPerYear: _v('otherOpex') ?? 0,
      manureIncomePerYear: _v('manure') ?? 0,
      replacementRatePerYear: _v('replace') ?? 0,
      years: _v('years')!.round(),
      discountRate: _v('rate')!,
    );
    setState(() => res = FeasibilityEngine.scenarios(i, pessimistic: _v('pess') ?? 0.85, optimistic: _v('opt') ?? 1.1));
  }

  @override
  Widget build(BuildContext context) {
    final ar = context.isAr;
    final r = res;
    String n(double? v, [int d = 0]) => fmt(v, digits: d);
    return ListView(padding: const EdgeInsets.all(12), children: [
      InfoBanner(
          context.tr('كل المدخلات من المستخدم — لا توجد أسعار أو معدلات افتراضية تُعرض كحقائق سوقية. استخدم سجلاتك أو عروض أسعار حقيقية.',
              'All inputs are user-provided — no prices or rates are presented as market facts. Use your records or real quotes.'),
          color: AppColors.grey),
      for (final e in fields.entries)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: TextField(
            controller: c[e.key],
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(labelText: ar ? e.value[0] : e.value[1], errorText: missing.contains(e.key) ? context.tr('مطلوب', 'Required') : null),
          ),
        ),
      FilledButton.icon(onPressed: _run, icon: const Icon(Icons.calculate), label: Text(context.tr('احسب الجدوى', 'Run feasibility'))),
      if (r != null) ...[
        SectionTitle(context.tr('النتائج والسيناريوهات', 'Results & scenarios')),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: DataTable(columns: [
            const DataColumn(label: Text('')),
            DataColumn(label: Text(context.tr('متشائم', 'Pessimistic'))),
            DataColumn(label: Text(context.tr('أساسي', 'Base'))),
            DataColumn(label: Text(context.tr('متفائل', 'Optimistic'))),
          ], rows: [
            for (final row in <(String, String Function(FeasibilityResult))>[
              (context.tr('أرانب مباعة/سنة', 'Rabbits sold/yr'), (x) => n(x.rabbitsSoldPerYear)),
              (context.tr('كغ مباع/سنة', 'kg sold/yr'), (x) => n(x.kgSoldPerYear)),
              (context.tr('علف كغ/سنة', 'Feed kg/yr'), (x) => n(x.feedKgPerYear)),
              (context.tr('تكلفة العلف/سنة', 'Feed cost/yr'), (x) => n(x.feedCostPerYear)),
              (context.tr('الإيراد/سنة', 'Revenue/yr'), (x) => n(x.revenuePerYear)),
              (context.tr('التشغيل/سنة', 'Opex/yr'), (x) => n(x.opexPerYear)),
              (context.tr('الصافي/سنة', 'Net/yr'), (x) => n(x.netPerYear)),
              (context.tr('الاستثمار', 'Capex'), (x) => n(x.capex)),
              ('ROI %', (x) => n(x.roiPercent, 1)),
              (context.tr('الاسترداد (سنة)', 'Payback (yr)'), (x) => n(x.paybackYears, 1)),
              ('NPV', (x) => n(x.npv)),
              (context.tr('تكلفة كغ حي', 'Cost/kg live'), (x) => n(x.costPerKgLive, 2)),
              (context.tr('تكلفة الأرنب', 'Cost/rabbit'), (x) => n(x.costPerRabbit, 2)),
              (context.tr('سعر التعادل/كغ', 'Break-even price/kg'), (x) => n(x.breakEvenPricePerKg, 2)),
            ])
              DataRow(cells: [
                DataCell(Text(row.$1)),
                DataCell(Text(row.$2(r['pessimistic']!))),
                DataCell(Text(row.$2(r['base']!), style: const TextStyle(fontWeight: FontWeight.bold))),
                DataCell(Text(row.$2(r['optimistic']!))),
              ]),
          ]),
        ),
        InfoBanner(
            context.tr(
                'تحليل المخاطر: المتشائم يخفض السعر والإنتاج ويرفع سعر العلف بالمعامل المحدد؛ المتفائل عكس ذلك. هذه حساسية رياضية وليست تنبؤاً بالسوق. أهم المخاطر: الأمراض الوبائية (RHD)، تقلب أسعار العلف، الإجهاد الحراري، تصريف الإنتاج.',
                'Risk analysis: pessimistic lowers price & output and raises feed price by the set factor; optimistic the reverse. This is sensitivity math, not a market forecast. Key risks: epidemics (RHD), feed price volatility, heat stress, market access.'),
            color: AppColors.warning),
      ],
    ]);
  }
}

class FxTab extends StatefulWidget {
  const FxTab({super.key});
  @override
  State<FxTab> createState() => _FxTabState();
}

class _FxTabState extends State<FxTab> {
  Map<String, TextEditingController> c = {};
  @override
  void initState() {
    super.initState();
    loadFx().then((fx) => setState(() {
          c = {for (final k in Specs.currencies.keys) k: TextEditingController(text: fx[k]?.toString() ?? '')};
        }));
  }

  @override
  Widget build(BuildContext context) {
    final st = context.watch<AppState>();
    return ListView(padding: const EdgeInsets.all(12), children: [
      InfoBanner(
          context.tr('أدخل سعر الصرف لكل عملة مقابل عملة المزرعة الأساسية (${st.currency}). لا تُجلب الأسعار تلقائياً.',
              'Enter each currency\'s rate to the farm base currency (${st.currency}). Rates are not fetched automatically.'),
          color: AppColors.grey),
      for (final e in c.entries)
        if (e.key != st.currency)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: TextField(
              controller: e.value,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(labelText: '1 ${e.key} = ? ${st.currency}'),
              onChanged: (v) => Repo.i.setSetting('fx.${e.key}', v.trim().isEmpty ? null : v.trim()),
            ),
          ),
    ]);
  }
}
