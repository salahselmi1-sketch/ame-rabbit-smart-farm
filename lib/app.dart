import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:provider/provider.dart';

import 'core/app_info.dart';
import 'core/app_state.dart';
import 'core/i18n.dart';
import 'core/repo.dart';
import 'core/theme.dart';
import 'services/incidents.dart';
import 'ui/sync/sync_screen.dart';
import 'ui/business/business_screen.dart';
import 'ui/worker/worker_home.dart';
import 'ui/tasks/tasks_screen.dart';
import 'ui/assistant/assistant_screen.dart';
import 'ui/audio/audio_screen.dart';
import 'ui/breeding/breeding_screen.dart';
import 'ui/contacts/contacts_screen.dart';
import 'ui/design/design_screen.dart';
import 'ui/environment/environment_screen.dart';
import 'ui/feed/feed_screen.dart';
import 'ui/finance/finance_screen.dart';
import 'ui/genetics/genetics_screen.dart';
import 'ui/health/health_screen.dart';
import 'ui/herd/herd_screen.dart';
import 'ui/incidents/incidents_screen.dart';
import 'ui/inventory/inventory_screen.dart';
import 'ui/owner/owner_panel.dart';
import 'ui/production/production_screen.dart';
import 'ui/reports/reports_screen.dart';
import 'ui/specs.dart';
import 'ui/vaccines/vaccines_screen.dart';
import 'ui/vision/vision_screen.dart';
import 'ui/waste/waste_screen.dart';
import 'ui/widgets/common.dart';
import 'ui/widgets/entity.dart';

class AmeApp extends StatelessWidget {
  const AmeApp({super.key});
  @override
  Widget build(BuildContext context) {
    final st = context.watch<AppState>();
    return MaterialApp(
      title: 'AME Rabbit Smart Farm',
      debugShowCheckedModeBanner: false,
      locale: st.locale,
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: st.themeMode,
      home: const Gate(),
    );
  }
}

class Gate extends StatefulWidget {
  const Gate({super.key});
  @override
  State<Gate> createState() => _GateState();
}

class _GateState extends State<Gate> {
  bool? hasOwner;
  late final AppLifecycleListener _life;
  DateTime? _hiddenAt;

  @override
  void initState() {
    super.initState();
    context.read<AppState>().hasOwner().then((v) => setState(() => hasOwner = v));
    _life = AppLifecycleListener(onHide: () => _hiddenAt = DateTime.now(), onShow: _checkLock);
  }

  /// Auto-lock: asks for the PIN again after the app was in the background
  /// longer than the owner's setting (default 5 min, 0 = off).
  Future<void> _checkLock() async {
    final h = _hiddenAt;
    _hiddenAt = null;
    if (h == null) return;
    final m = int.tryParse(await Repo.i.setting('security.autolock_min') ?? '') ?? 5;
    if (m <= 0 || DateTime.now().difference(h).inMinutes < m || !mounted) return;
    final st = context.read<AppState>();
    if (!st.loggedIn) return;
    st.logout();
    Navigator.of(context).popUntil((r) => r.isFirst);
  }

  @override
  void dispose() {
    _life.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final st = context.watch<AppState>();
    if (hasOwner == null) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    if (!hasOwner!) return SetupScreen(onDone: () => setState(() => hasOwner = true));
    if (!st.loggedIn) return const LoginScreen();
    if (st.role == 'worker') {
      return WorkerHome(onFullUi: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const HomeScreen())));
    }
    return const HomeScreen();
  }
}

class SetupScreen extends StatefulWidget {
  final VoidCallback onDone;
  const SetupScreen({super.key, required this.onDone});
  @override
  State<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends State<SetupScreen> {
  final _f = GlobalKey<FormState>();
  final name = TextEditingController();
  final farm = TextEditingController();
  final pin = TextEditingController();
  final pin2 = TextEditingController();
  String currency = 'ILS';

  @override
  Widget build(BuildContext context) {
    final st = context.read<AppState>();
    return Scaffold(
      appBar: AppBar(title: const Text('AME Rabbit Smart Farm'), actions: [
        TextButton(
          onPressed: () => st.setLocale(context.isAr ? 'en' : 'ar'),
          child: Text(context.isAr ? 'English' : 'العربية', style: const TextStyle(color: Colors.white)),
        ),
      ]),
      body: Form(
        key: _f,
        child: ListView(padding: const EdgeInsets.all(16), children: [
          Text(context.tr('إعداد حساب المالك', 'Owner account setup'), style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 8),
          Text(context.tr('المالك يملك الصلاحية الكاملة: القواعد، البيانات العلمية، المستخدمين، النسخ الاحتياطي.',
              'The owner has full control: rules, scientific data, users, backups.')),
          const SizedBox(height: 16),
          TextFormField(
              controller: name,
              decoration: InputDecoration(labelText: context.tr('اسم المالك', 'Owner name')),
              validator: (v) => (v ?? '').trim().isEmpty ? context.tr('مطلوب', 'Required') : null),
          const SizedBox(height: 10),
          TextFormField(
              controller: farm,
              decoration: InputDecoration(labelText: context.tr('اسم المزرعة', 'Farm name')),
              validator: (v) => (v ?? '').trim().isEmpty ? context.tr('مطلوب', 'Required') : null),
          const SizedBox(height: 10),
          DropdownButtonFormField<String>(
            value: currency,
            decoration: InputDecoration(labelText: context.tr('العملة الأساسية', 'Base currency')),
            items: [
              for (final e in Specs.currencies.entries)
                DropdownMenuItem(value: e.key, child: Text(context.isAr ? e.value[0] : e.value[1]))
            ],
            onChanged: (v) => setState(() => currency = v ?? 'ILS'),
          ),
          const SizedBox(height: 10),
          TextFormField(
              controller: pin,
              obscureText: true,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(labelText: context.tr('رمز PIN (6 أرقام على الأقل)', 'PIN (min 6 digits)')),
              validator: (v) => (v ?? '').length < 6 ? context.tr('6 أرقام على الأقل', 'At least 6 digits') : null),
          const SizedBox(height: 10),
          TextFormField(
              controller: pin2,
              obscureText: true,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(labelText: context.tr('تأكيد الرمز', 'Confirm PIN')),
              validator: (v) => v != pin.text ? context.tr('غير متطابق', 'Does not match') : null),
          const SizedBox(height: 20),
          FilledButton(
            onPressed: () async {
              if (!_f.currentState!.validate()) return;
              await st.createOwner(name.text.trim(), pin.text, farm.text.trim(), currency);
              widget.onDone();
            },
            child: Text(context.tr('إنشاء والبدء', 'Create and start')),
          ),
        ]),
      ),
    );
  }
}

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});
  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  List<DbRow> users = [];
  int? selected;
  final pin = TextEditingController();
  String? error;
  int failures = 0;
  DateTime? lockedUntil;

  @override
  void initState() {
    super.initState();
    Repo.i.query('users', where: 'active = 1', orderBy: 'id').then((u) => setState(() {
          users = u;
          if (u.isNotEmpty) selected = u.first['id'] as int;
        }));
  }

  Future<void> _login() async {
    if (lockedUntil != null && DateTime.now().isBefore(lockedUntil!)) {
      setState(() => error = context.tr('محاولات كثيرة. انتظر 30 ثانية.', 'Too many attempts. Wait 30 s.'));
      return;
    }
    final ok = await context.read<AppState>().login(selected!, pin.text);
    if (!ok) {
      failures++;
      if (failures >= 5) {
        lockedUntil = DateTime.now().add(const Duration(seconds: 30));
        failures = 0;
      }
      await Repo.i.insert('audit_log', {
        'ts': DateTime.now().toIso8601String(),
        'user': 'user#$selected',
        'action': 'login_failed',
        'table_name': 'users',
      }, audit: false);
      setState(() => error = context.tr('رمز غير صحيح', 'Wrong PIN'));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('AME Rabbit Smart Farm')),
      body: ListView(padding: const EdgeInsets.all(20), children: [
        const Icon(Icons.agriculture, size: 72, color: AppColors.green),
        const SizedBox(height: 16),
        DropdownButtonFormField<int>(
          value: selected,
          decoration: InputDecoration(labelText: context.tr('المستخدم', 'User')),
          items: [
            for (final u in users)
              DropdownMenuItem(
                  value: u['id'] as int,
                  child: Text('${u['name']} — ${Labels.of(Labels.roles, u['role'] as String?, context.isAr)}'))
          ],
          onChanged: (v) => setState(() => selected = v),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: pin,
          obscureText: true,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(labelText: 'PIN', errorText: error),
          onSubmitted: (_) => _login(),
        ),
        const SizedBox(height: 16),
        FilledButton(onPressed: selected == null ? null : _login, child: Text(context.tr('دخول', 'Sign in'))),
      ]),
    );
  }
}

class DashboardData {
  int total = 0, does = 0, bucks = 0, pregnant = 0, lactating = 0, kits = 0, fattening = 0, sick = 0, isolated = 0;
  int expectedKindlings7d = 0;
  int urgent = 0;
  int openIncidents = 0;
  double feed7dKg = 0;
  double? temp, humidity, nh3;
  double income = 0, expense = 0;

  static Future<DashboardData> load(int farmId) async {
    final d = DashboardData();
    final r = Repo.i;
    const alive = "status IN ('present','sick','isolated')";
    d.total = await r.count('rabbits', where: 'farm_id = ? AND $alive', args: [farmId]);
    d.does = await r.count('rabbits',
        where: "farm_id = ? AND $alive AND sex = 'F' AND production_status IN ('breeding','pregnant','lactating','resting')", args: [farmId]);
    d.bucks = await r.count('rabbits', where: "farm_id = ? AND $alive AND sex = 'M' AND production_status = 'breeding'", args: [farmId]);
    d.pregnant = await r.count('rabbits', where: "farm_id = ? AND $alive AND production_status = 'pregnant'", args: [farmId]);
    d.lactating = await r.count('rabbits', where: "farm_id = ? AND $alive AND production_status = 'lactating'", args: [farmId]);
    d.fattening = await r.count('rabbits', where: "farm_id = ? AND $alive AND production_status = 'fattening'", args: [farmId]);
    d.sick = await r.count('rabbits', where: "farm_id = ? AND status = 'sick'", args: [farmId]);
    d.isolated = await r.count('rabbits', where: "farm_id = ? AND status = 'isolated'", args: [farmId]);
    final k = await r.raw(
        'SELECT COALESCE(SUM(born_alive - died_pre_weaning + fostered_in - fostered_out),0) n FROM kindlings k '
        'JOIN rabbits d ON d.id = k.doe_id WHERE d.farm_id = ? AND k.weaning_date IS NULL',
        [farmId]);
    d.kits = ((k.first['n'] as num?) ?? 0).toInt();
    final today = Repo.dayIso(DateTime.now());
    final in7 = Repo.dayIso(DateTime.now().add(const Duration(days: 7)));
    d.expectedKindlings7d = await r.count('matings',
        where: "farm_id = ? AND status = 'active' AND palpation_result != 'negative' AND expected_kindling BETWEEN ? AND ?",
        args: [farmId, today, in7]);
    d.urgent = await r.count('incidents',
        where: "farm_id = ? AND status IN ('open','corrected','rechecking') AND severity IN ('high','critical')", args: [farmId]);
    d.openIncidents = await r.count('incidents', where: "farm_id = ? AND status IN ('open','corrected','rechecking')", args: [farmId]);
    d.feed7dKg = await r.sum('feed_logs', 'quantity_kg',
        where: 'farm_id = ? AND date >= ?', args: [farmId, Repo.dayIso(DateTime.now().subtract(const Duration(days: 7)))]);
    d.temp = await AlertScanner.latestEnv(farmId, 'temp_c');
    d.humidity = await AlertScanner.latestEnv(farmId, 'humidity_pct');
    d.nh3 = await AlertScanner.latestEnv(farmId, 'nh3_ppm');
    final now = DateTime.now();
    final m0 = Repo.dayIso(DateTime(now.year, now.month, 1));
    d.income = await r.sum('transactions', 'amount', where: "farm_id = ? AND type = 'income' AND date >= ?", args: [farmId, m0]);
    d.expense = await r.sum('transactions', 'amount', where: "farm_id = ? AND type = 'expense' AND date >= ?", args: [farmId, m0]);
    return d;
  }
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  DashboardData? data;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _refresh(scan: true);
    // While the app is open, re-scan every 15 minutes (no hidden background
    // recording; see docs for Android background limits).
    _timer = Timer.periodic(const Duration(minutes: 15), (_) => _refresh(scan: true));
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _refresh({bool scan = false}) async {
    final st = context.read<AppState>();
    final ar = context.isAr;
    if (scan) {
      try {
        await AlertScanner.scan(st.farmId, ar: ar);
      } catch (e, s) {
        await Repo.i.logError('scan', e, s);
      }
    }
    final d = await DashboardData.load(st.farmId);
    if (mounted) setState(() => data = d);
  }

  void _go(Widget w) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => w));
    _refresh();
  }

  List<(String, IconData, Widget Function())> _modules() => [
        ('tasks', Icons.checklist, () => const TasksScreen()),
        ('quick', Icons.touch_app, () => const WorkerHome()),
        ('herd', Icons.pets, () => const HerdScreen()),
        ('breeds', Icons.category, () => EntityListScreen(spec: Specs.breeds)),
        ('breeding', Icons.favorite, () => const BreedingScreen()),
        ('genetics', Icons.account_tree, () => const GeneticsScreen()),
        ('feed', Icons.grass, () => const FeedScreen()),
        ('environment', Icons.thermostat, () => const EnvironmentScreen()),
        ('vision', Icons.camera_alt, () => const VisionScreen()),
        ('audio', Icons.mic, () => const AudioScreen()),
        ('health', Icons.local_hospital, () => const HealthScreen()),
        ('vaccines', Icons.vaccines, () => const VaccinesScreen()),
        ('incidents', Icons.warning_amber, () => const IncidentsScreen()),
        ('design', Icons.architecture, () => const DesignScreen()),
        ('production', Icons.show_chart, () => const ProductionScreen()),
        ('finance', Icons.account_balance_wallet, () => const FinanceScreen()),
        ('business', Icons.storefront, () => const BusinessScreen()),
        ('inventory', Icons.inventory_2, () => const InventoryScreen()),
        ('waste', Icons.recycling, () => const WasteScreen()),
        ('contacts', Icons.contact_phone, () => const ContactsScreen()),
        ('sync', Icons.sync, () => const SyncScreen()),
        ('assistant', Icons.smart_toy, () => const AssistantScreen()),
        ('reports', Icons.picture_as_pdf, () => const ReportsScreen()),
      ];

  @override
  Widget build(BuildContext context) {
    final st = context.watch<AppState>();
    final ar = context.isAr;
    final d = data;
    final mods = _modules().where((m) => st.modules[m.$1] != false).toList();
    return Scaffold(
      appBar: AppBar(
        title: Text(st.farmName.isEmpty ? 'AME Rabbit Smart Farm' : st.farmName),
        actions: [
          IconButton(
              tooltip: context.tr('التنبيهات', 'Alerts'),
              icon: Badge(
                  isLabelVisible: (d?.openIncidents ?? 0) > 0,
                  label: Text('${d?.openIncidents ?? 0}'),
                  child: const Icon(Icons.notifications)),
              onPressed: () => _go(const IncidentsScreen())),
          IconButton(icon: const Icon(Icons.refresh), onPressed: () => _refresh(scan: true)),
        ],
      ),
      drawer: Drawer(
        child: ListView(children: [
          DrawerHeader(
            decoration: const BoxDecoration(color: AppColors.darkGreen),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.end, children: [
              const Text('AME Rabbit Smart Farm', style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold)),
              Text('${st.userName} — ${Labels.of(Labels.roles, st.role, ar)}', style: const TextStyle(color: Colors.white70)),
              const Text('v${AppInfo.version}', style: TextStyle(color: Colors.white54, fontSize: 11)),
            ]),
          ),
          for (final m in mods)
            ListTile(
              leading: Icon(m.$2),
              title: Text(ar ? Modules.all[m.$1]![0] : Modules.all[m.$1]![1]),
              onTap: () {
                Navigator.pop(context);
                _go(m.$3());
              },
            ),
          const Divider(),
          if (st.isOwner)
            ListTile(
                leading: const Icon(Icons.admin_panel_settings),
                title: Text(context.tr('لوحة تحكم المالك', 'Owner panel')),
                onTap: () {
                  Navigator.pop(context);
                  _go(const OwnerPanel());
                }),
          ListTile(
              leading: const Icon(Icons.language),
              title: Text(ar ? 'English' : 'العربية'),
              onTap: () => st.setLocale(ar ? 'en' : 'ar')),
          ListTile(
              leading: const Icon(Icons.dark_mode),
              title: Text(context.tr('الوضع الليلي/النهاري', 'Dark / light mode')),
              onTap: () => st.setTheme(Theme.of(context).brightness == Brightness.dark ? ThemeMode.light : ThemeMode.dark)),
          ListTile(leading: const Icon(Icons.logout), title: Text(context.tr('تسجيل الخروج', 'Sign out')), onTap: st.logout),
        ]),
      ),
      body: d == null
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: () => _refresh(scan: true),
              child: ListView(children: [
                if (d.urgent > 0)
                  InkWell(
                    onTap: () => _go(const IncidentsScreen()),
                    child: InfoBanner(context.tr('${d.urgent} تنبيهات عاجلة تحتاج إلى إجراء', '${d.urgent} urgent alerts need action'),
                        color: AppColors.danger, icon: Icons.warning),
                  ),
                Padding(
                  padding: const EdgeInsets.all(8),
                  child: Row(children: [
                    Expanded(
                        child: FilledButton.icon(
                            onPressed: () => _go(const VisionScreen()),
                            icon: const Icon(Icons.camera_alt),
                            label: Text(context.tr('المراقبة بالكاميرا', 'Camera monitor')))),
                    const SizedBox(width: 6),
                    Expanded(
                        child: FilledButton.icon(
                            onPressed: () => _go(const AudioScreen()),
                            icon: const Icon(Icons.mic),
                            label: Text(context.tr('تحليل الصوت', 'Audio')))),
                    const SizedBox(width: 6),
                    Expanded(
                        child: FilledButton.icon(
                            onPressed: () => _go(const AssistantScreen()),
                            icon: const Icon(Icons.smart_toy),
                            label: Text(context.tr('المساعد', 'Assistant')))),
                  ]),
                ),
                SectionTitle(context.tr('القطيع', 'Herd')),
                _grid([
                  KpiTile(label: context.tr('إجمالي الأرانب', 'Total rabbits'), value: '${d.total}', icon: Icons.pets, onTap: () => _go(const HerdScreen())),
                  KpiTile(label: context.tr('الأمهات', 'Does'), value: '${d.does}', icon: Icons.female),
                  KpiTile(label: context.tr('الذكور', 'Bucks'), value: '${d.bucks}', icon: Icons.male),
                  KpiTile(label: context.tr('الحوامل', 'Pregnant'), value: '${d.pregnant}', icon: Icons.pregnant_woman),
                  KpiTile(label: context.tr('المرضعات', 'Lactating'), value: '${d.lactating}', icon: Icons.child_care),
                  KpiTile(label: context.tr('المواليد (قبل الفطام)', 'Kits (pre-weaning)'), value: '${d.kits}', icon: Icons.egg),
                  KpiTile(label: context.tr('أرانب التسمين', 'Fattening'), value: '${d.fattening}', icon: Icons.trending_up),
                  KpiTile(
                      label: context.tr('حالات مرضية', 'Sick'),
                      value: '${d.sick}',
                      icon: Icons.sick,
                      color: d.sick > 0 ? AppColors.danger : null,
                      onTap: () => _go(const HealthScreen())),
                  KpiTile(label: context.tr('معزولة', 'Isolated'), value: '${d.isolated}', icon: Icons.block, color: d.isolated > 0 ? AppColors.warning : null),
                  KpiTile(
                      label: context.tr('ولادات متوقعة (7 أيام)', 'Expected kindlings (7 d)'),
                      value: '${d.expectedKindlings7d}',
                      icon: Icons.event,
                      onTap: () => _go(const BreedingScreen())),
                ]),
                SectionTitle(context.tr('التشغيل', 'Operations')),
                _grid([
                  KpiTile(
                      label: context.tr('تنبيهات عاجلة', 'Urgent alerts'),
                      value: '${d.urgent}',
                      icon: Icons.warning_amber,
                      color: d.urgent > 0 ? AppColors.danger : AppColors.ok,
                      onTap: () => _go(const IncidentsScreen())),
                  KpiTile(label: context.tr('استهلاك العلف (7 أيام، كغ)', 'Feed used (7 d, kg)'), value: fmt(d.feed7dKg), icon: Icons.grass, onTap: () => _go(const FeedScreen())),
                  KpiTile(
                      label: context.tr('الحرارة / الرطوبة', 'Temp / humidity'),
                      value: '${fmt(d.temp)}° / ${fmt(d.humidity, digits: 0)}%',
                      icon: Icons.thermostat,
                      onTap: () => _go(const EnvironmentScreen())),
                  KpiTile(label: context.tr('الأمونيا ppm', 'Ammonia ppm'), value: fmt(d.nh3), icon: Icons.air, onTap: () => _go(const EnvironmentScreen())),
                  KpiTile(
                      label: context.tr('صافي الشهر (${st.currency})', 'Month net (${st.currency})'),
                      value: fmt(d.income - d.expense),
                      icon: Icons.account_balance_wallet,
                      color: d.income - d.expense < 0 ? AppColors.danger : AppColors.ok,
                      onTap: () => _go(const FinanceScreen())),
                ]),
                if (d.temp == null)
                  InfoBanner(context.tr(
                      'لا توجد قراءة بيئية حديثة. الهاتف لا يقيس حرارة المكان أو الرطوبة أو الغازات — أدخل القراءات يدوياً أو اربط حساساً خارجياً.',
                      'No recent environment reading. The phone cannot measure room temperature, humidity or gases — enter readings manually or connect an external sensor.')),
                const SizedBox(height: 24),
              ]),
            ),
    );
  }

  Widget _grid(List<Widget> children) => LayoutBuilder(builder: (c, cons) {
        final cols = cons.maxWidth > 700 ? 4 : 2;
        final w = cons.maxWidth / cols;
        return Wrap(children: [for (final ch in children) SizedBox(width: w, child: ch)]);
      });
}
