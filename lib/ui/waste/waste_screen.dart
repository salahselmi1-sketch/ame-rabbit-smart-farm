import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_state.dart';
import '../../core/i18n.dart';
import '../../core/repo.dart';
import '../../core/theme.dart';
import '../../engines/farm_design.dart';
import '../widgets/common.dart';

class WasteScreen extends StatefulWidget {
  const WasteScreen({super.key});
  @override
  State<WasteScreen> createState() => _WasteScreenState();
}

class _WasteScreenState extends State<WasteScreen> {
  final feed = TextEditingController();
  final dm = TextEditingController(text: '0.89');
  final dig = TextEditingController();
  final moist = TextEditingController();
  final yieldC = TextEditingController();
  final price = TextEditingController();
  final handling = TextEditingController();
  double? avgFeed;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final st = context.read<AppState>();
    final since = Repo.dayIso(DateTime.now().subtract(const Duration(days: 14)));
    final r = await Repo.i.raw('SELECT date, SUM(quantity_kg) q FROM feed_logs WHERE farm_id = ? AND date >= ? GROUP BY date', [st.farmId, since]);
    if (r.isNotEmpty) {
      avgFeed = r.fold<double>(0, (s, x) => s + (x['q'] as num).toDouble()) / r.length;
      feed.text = avgFeed!.toStringAsFixed(1);
    }
    final s = await Repo.i.settingsWithPrefix('waste.');
    dig.text = s['waste.dig'] ?? '';
    moist.text = s['waste.moist'] ?? '';
    yieldC.text = s['waste.yield'] ?? '';
    price.text = s['waste.price'] ?? '';
    handling.text = s['waste.handling'] ?? '';
    if (mounted) setState(() {});
  }

  double? _v(TextEditingController c) => double.tryParse(c.text.replaceAll(',', '.'));

  void _save(String k, String v) => Repo.i.setSetting('waste.$k', v.trim().isEmpty ? null : v.trim());

  @override
  Widget build(BuildContext context) {
    final f = _v(feed), d = _v(dig), m = _v(moist);
    final r = (f != null && d != null && m != null && d >= 0 && d < 1 && m >= 0 && m < 1)
        ? WasteEngine.run(
            feedKgPerDay: f,
            feedDm: _v(dm) ?? 0.89,
            dmDigestibility: d,
            manureMoisture: m,
            compostYield: _v(yieldC),
            compostPricePerKg: _v(price),
            handlingCostPerKg: _v(handling))
        : null;
    Widget tf(TextEditingController c, String ar, String en, [String? key, String? help]) => Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: TextField(
            controller: c,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(labelText: context.tr(ar, en), helperText: help),
            onChanged: (v) {
              if (key != null) _save(key, v);
              setState(() {});
            },
          ),
        );
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('إدارة المخلفات والاستفادة منها', 'Waste management & valorisation'))),
      body: ListView(padding: const EdgeInsets.all(12), children: [
        InfoBanner(
            context.tr('النموذج: المادة الجافة في البراز = علف × مادة جافة × (1 − معامل الهضم). الروث الرطب = المادة الجافة ÷ (1 − الرطوبة). أدخل المعاملات من تحليل العلف أو قياس مزرعتك.',
                'Model: faecal DM = feed × DM × (1 − digestibility). Wet manure = DM ÷ (1 − moisture). Enter coefficients from feed analysis or farm measurement.'),
            color: AppColors.grey),
        tf(feed, 'العلف المستهلك (كغ/يوم)', 'Feed consumed (kg/day)', null, avgFeed == null ? null : context.tr('متوسط سجلات آخر 14 يوماً', 'Mean of last 14 days logs')),
        tf(dm, 'نسبة المادة الجافة في العلف (0–1)', 'Feed dry matter (0–1)'),
        tf(dig, 'معامل هضم المادة الجافة (0–1)', 'DM digestibility (0–1)', 'dig'),
        tf(moist, 'رطوبة الروث (0–1)', 'Manure moisture (0–1)', 'moist'),
        tf(yieldC, 'إنتاج السماد كغ لكل كغ روث رطب', 'Compost kg per kg wet manure', 'yield'),
        tf(price, 'سعر بيع كغ السماد', 'Compost price per kg', 'price'),
        tf(handling, 'تكلفة معالجة كغ روث', 'Handling cost per kg manure', 'handling'),
        if (r == null)
          InfoBanner(context.tr('أدخل العلف ومعامل الهضم والرطوبة لحساب الكميات', 'Enter feed, digestibility and moisture to compute'))
        else ...[
          SectionTitle(context.tr('النتائج', 'Results')),
          ListTile(title: Text(context.tr('المادة الجافة للروث (كغ/يوم)', 'Manure DM (kg/day)')), trailing: Text(fmt(r.manureDmKgDay, digits: 2))),
          ListTile(title: Text(context.tr('الروث الرطب (كغ/يوم)', 'Wet manure (kg/day)')), trailing: Text(fmt(r.manureWetKgDay, digits: 1))),
          ListTile(title: Text(context.tr('الروث الرطب (كغ/شهر)', 'Wet manure (kg/month)')), trailing: Text(fmt(r.manureWetKgMonth, digits: 0))),
          ListTile(title: Text(context.tr('السماد العضوي (كغ/شهر)', 'Compost (kg/month)')), trailing: Text(fmt(r.compostKgMonth, digits: 0))),
          ListTile(title: Text(context.tr('العائد المحتمل/شهر', 'Potential revenue/month')), trailing: Text(fmt(r.revenueMonth, digits: 2))),
          ListTile(title: Text(context.tr('تكلفة المعالجة/شهر', 'Handling cost/month')), trailing: Text(fmt(r.costMonth, digits: 2))),
        ],
        SectionTitle(context.tr('التخزين والمعالجة الآمنة', 'Safe storage & treatment')),
        Text(context.tr(
            '• إزالة الروث بانتظام — تراكمه يرفع الأمونيا ويهيئ للأمراض التنفسية (Merck).\n'
                '• تخزين في منطقة مسقوفة ذات أرضية غير منفذة بعيداً عن مصادر المياه والقطيع.\n'
                '• التسميد الهوائي (كومبوست) بالتقليب المنتظم ومراقبة الرطوبة والحرارة يقلل الروائح والمسببات المرضية.\n'
                '• إدارة الروائح: تهوية جيدة، تجفيف الفرشة، تغطية الكومة، عدم ترك الماء يتسرب للروث.\n'
                '• تقليل التلوث: منع الجريان السطحي، الالتزام بمسافات القوانين المحلية عن الآبار والمجاري.\n'
                '• الطاقة الحيوية: إنتاج الغاز الحيوي يعتمد على المادة الجافة والمواد الصلبة المتطايرة — يلزم تقييم فني متخصص؛ يعرض التطبيق كمية المادة الجافة أعلاه كمدخل للدراسة.',
            '• Remove manure regularly — accumulation raises ammonia and predisposes to respiratory disease (Merck).\n'
                '• Store under roof on an impermeable floor away from water sources and the herd.\n'
                '• Aerobic composting with turning and moisture/temperature control reduces odour and pathogens.\n'
                '• Odour: good ventilation, dry litter, covered piles, keep water out of manure.\n'
                '• Pollution: prevent run-off, respect local distances from wells and watercourses.\n'
                '• Bioenergy: biogas yield depends on DM and volatile solids — needs a specialist study; the DM figure above is an input.')),
      ]),
    );
  }
}
