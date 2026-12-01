import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_state.dart';
import '../../core/i18n.dart';
import '../../core/repo.dart';
import '../../core/security.dart';
import '../../core/theme.dart';
import '../../services/incidents.dart';
import '../../services/ble_sensor_service.dart';
import '../../services/mqtt_service.dart';
import '../herd/herd_screen.dart';
import '../specs.dart';
import '../widgets/common.dart';
import '../widgets/entity.dart';

const envParams = <String, List<String>>{
  'temp_c': ['درجة الحرارة', 'Temperature', '°C'],
  'humidity_pct': ['الرطوبة النسبية', 'Relative humidity', '%'],
  'nh3_ppm': ['الأمونيا', 'Ammonia', 'ppm'],
  'co2_ppm': ['ثاني أكسيد الكربون', 'CO₂', 'ppm'],
  'air_speed_ms': ['سرعة الهواء', 'Air speed', 'm/s'],
  'light_lux': ['شدة الإضاءة', 'Light intensity', 'lux'],
  'light_hours': ['ساعات الإضاءة/يوم', 'Light hours/day', 'h'],
  'water_temp_c': ['درجة حرارة الماء', 'Water temperature', '°C'],
  'ventilation_ok': ['التهوية تعمل (1/0)', 'Ventilation working (1/0)', ''],
  'water_ok': ['المياه متوفرة (1/0)', 'Water available (1/0)', ''],
  'power_ok': ['الكهرباء متوفرة (1/0)', 'Power available (1/0)', ''],
  'equipment_ok': ['المعدات سليمة (1/0)', 'Equipment OK (1/0)', ''],
  'cleanliness_score': ['نظافة الأقفاص (1–5)', 'Cage cleanliness (1–5)', ''],
  'manure_score': ['تراكم المخلفات (1–5)', 'Manure accumulation (1–5)', ''],
};

class EnvironmentScreen extends StatefulWidget {
  const EnvironmentScreen({super.key});
  @override
  State<EnvironmentScreen> createState() => _EnvironmentScreenState();
}

class _EnvironmentScreenState extends State<EnvironmentScreen> {
  Map<String, DbRow> latest = {};
  Map<String, DbRow> thresholds = {};
  String chartParam = 'temp_c';
  List<DbRow> series = [];
  double? density;
  final host = TextEditingController();
  final port = TextEditingController(text: '1883');
  final topic = TextEditingController(text: 'ame/farm/sensors');
  final user = TextEditingController();
  final pass = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
    MqttService.i.addListener(_onMqtt);
    BleSensorService.i.addListener(_onMqtt);
  }

  @override
  void dispose() {
    MqttService.i.removeListener(_onMqtt);
    BleSensorService.i.removeListener(_onMqtt);
    super.dispose();
  }

  void _onMqtt() {
    if (mounted) setState(() {});
  }

  Future<void> _load() async {
    final st = context.read<AppState>();
    latest = {};
    for (final p in envParams.keys) {
      final r = await Repo.i.query('env_readings', where: 'farm_id = ? AND param = ?', args: [st.farmId, p], orderBy: 'ts DESC', limit: 1);
      if (r.isNotEmpty) latest[p] = r.first;
    }
    final th = await Repo.i.query('env_thresholds');
    thresholds = {for (final t in th) t['param'] as String: t};
    await _loadSeries();
    final area = await Repo.i.raw('SELECT COALESCE(SUM(length_cm * width_cm),0) a FROM cages WHERE farm_id = ?', [st.farmId]);
    final a = ((area.first['a'] as num?) ?? 0) / 10000;
    final head = await Repo.i.count('rabbits', where: 'farm_id = ? AND $aliveWhere', args: [st.farmId]);
    density = a > 0 ? head / a : null;
    host.text = await Repo.i.setting('mqtt.host') ?? '';
    port.text = await Repo.i.setting('mqtt.port') ?? '1883';
    topic.text = await Repo.i.setting('mqtt.topic') ?? 'ame/farm/sensors';
    user.text = await Repo.i.setting('mqtt.user') ?? '';
    pass.text = await Security.readSecret('mqtt.pass') ?? '';
    if (mounted) setState(() {});
  }

  Future<void> _loadSeries() async {
    final st = context.read<AppState>();
    final since = DateTime.now().subtract(const Duration(days: 7)).toIso8601String();
    series = await Repo.i.query('env_readings',
        where: 'farm_id = ? AND param = ? AND ts >= ?', args: [st.farmId, chartParam, since], orderBy: 'ts', limit: 500);
    if (mounted) setState(() {});
  }

  String? _status(String p, double v) {
    final t = thresholds[p];
    if (t == null) return null;
    final cmin = Repo.d(t['crit_min']), cmax = Repo.d(t['crit_max']), wmin = Repo.d(t['warn_min']), wmax = Repo.d(t['warn_max']);
    if ((cmin != null && v < cmin) || (cmax != null && v > cmax)) return 'high';
    if ((wmin != null && v < wmin) || (wmax != null && v > wmax)) return 'low';
    return 'ok';
  }

  Future<void> _add() async {
    final st = context.read<AppState>();
    String p = 'temp_c';
    final v = TextEditingController();
    final loc = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: Text(context.tr('قراءة يدوية', 'Manual reading')),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            DropdownButtonFormField<String>(
              value: p,
              isExpanded: true,
              items: [for (final e in envParams.entries) DropdownMenuItem(value: e.key, child: Text(context.isAr ? e.value[0] : e.value[1]))],
              onChanged: (x) => set(() => p = x!),
            ),
            TextField(controller: v, autofocus: true, keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true), decoration: InputDecoration(labelText: '${context.tr('القيمة', 'Value')} ${envParams[p]![2]}')),
            TextField(controller: loc, decoration: InputDecoration(labelText: context.tr('الموقع/العنبر', 'Location / hall'))),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: Text(context.tr('إلغاء', 'Cancel'))),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(context.tr('حفظ', 'Save'))),
          ],
        ),
      ),
    );
    if (ok != true) return;
    final val = double.tryParse(v.text.replaceAll(',', '.'));
    if (val == null) return;
    await Repo.i.insert('env_readings', {
      'farm_id': st.farmId,
      'ts': DateTime.now().toIso8601String(),
      'location': loc.text.trim().isEmpty ? null : loc.text.trim(),
      'param': p,
      'value': val,
      'unit': envParams[p]![2],
      'source': 'manual',
    });
    // binary failures raise incidents immediately
    if (!mounted) return;
    final ar = context.isAr;
    if (val == 0 && ['ventilation_ok', 'water_ok', 'power_ok', 'equipment_ok'].contains(p)) {
      await IncidentService.raise(
        farmId: st.farmId,
        dedupeKey: 'envbin:$p',
        source: 'environment',
        category: 'failure',
        title: ar ? 'عطل: ${envParams[p]![0]}' : 'Failure: ${envParams[p]![1]}',
        severity: 'high',
        location: loc.text.trim(),
        actions: ar ? 'إصلاح العطل ثم إعادة الفحص' : 'Fix the failure then re-check',
      );
    }
    await AlertScanner.scan(st.farmId, ar: ar);
    _load();
  }

  String _bleStatus(BuildContext context, String s) => switch (s) {
        'idle' => context.tr('غير متصل', 'Idle'),
        'scanning' => context.tr('جارٍ البحث…', 'Scanning…'),
        'found' => context.tr('اختر حساساً', 'Choose a sensor'),
        'not_found' => context.tr('لم يُعثر على حساس AME قريب', 'No AME sensor nearby'),
        'connecting' => context.tr('جارٍ الاتصال…', 'Connecting…'),
        'connected' => context.tr('متصل', 'Connected'),
        'disconnected' => context.tr('انقطع الاتصال', 'Disconnected'),
        'bluetooth_off' => context.tr('Bluetooth مطفأ', 'Bluetooth is off'),
        'unsupported' => context.tr('الجهاز لا يدعم Bluetooth LE', 'Bluetooth LE not supported'),
        'service_missing' => context.tr('الجهاز ليس حساس AME', 'Not an AME sensor'),
        _ => s,
      };

  @override
  Widget build(BuildContext context) {
    final ar = context.isAr;
    final st = context.watch<AppState>();
    final m = MqttService.i;
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: Text(context.tr('مراقبة البيئة', 'Environment')),
          actions: [
            if (st.isOwner)
              IconButton(
                  tooltip: context.tr('الحدود', 'Limits'),
                  icon: const Icon(Icons.tune),
                  onPressed: () async {
                    await Navigator.push(context, MaterialPageRoute(builder: (_) => EntityListScreen(spec: Specs.thresholds)));
                    _load();
                  }),
          ],
          bottom: TabBar(tabs: [
            Tab(text: context.tr('الوضع الحالي', 'Current')),
            Tab(text: context.tr('الرسم البياني', 'Chart')),
            Tab(text: context.tr('الحساسات', 'Sensors')),
          ]),
        ),
        floatingActionButton: st.canEdit ? FloatingActionButton(onPressed: _add, child: const Icon(Icons.add)) : null,
        body: TabBarView(children: [
          RefreshIndicator(
            onRefresh: _load,
            child: ListView(children: [
              InfoBanner(context.tr(
                  'الهاتف لا يحتوي على حساسات لحرارة المكان أو الرطوبة أو الغازات. القيم هنا يدوية أو من حساسات خارجية (ESP32/MQTT) فقط.',
                  'Phones have no sensors for room temperature, humidity or gases. Values here are manual or from external sensors (ESP32/MQTT) only.')),
              for (final e in envParams.entries)
                Builder(builder: (bc) {
                  final r = latest[e.key];
                  final v = Repo.d(r?['value']);
                  final s = v == null ? null : _status(e.key, v);
                  return ListTile(
                    leading: Icon(Icons.circle,
                        size: 14,
                        color: s == 'high'
                            ? AppColors.danger
                            : s == 'low'
                                ? AppColors.warning
                                : s == 'ok'
                                    ? AppColors.ok
                                    : Colors.grey),
                    title: Text(ar ? e.value[0] : e.value[1]),
                    subtitle: Text(r == null
                        ? context.tr('لا توجد قراءة', 'No reading')
                        : '${(r['ts'] as String).replaceFirst('T', ' ').substring(0, 16)} • ${r['source']}${r['location'] != null ? ' • ${r['location']}' : ''}'),
                    trailing: Text(v == null ? '-' : '${fmt(v)} ${e.value[2]}', style: const TextStyle(fontWeight: FontWeight.bold)),
                    onTap: () {
                      chartParam = e.key;
                      _loadSeries();
                      DefaultTabController.of(bc).animateTo(1);
                    },
                  );
                }),
              ListTile(
                leading: const Icon(Icons.dark_mode),
                title: Text(context.tr('ساعات الظلام/يوم', 'Dark hours/day')),
                trailing: Text(Repo.d(latest['light_hours']?['value']) == null ? '-' : fmt(24 - Repo.d(latest['light_hours']!['value'])!)),
              ),
              ListTile(
                leading: const Icon(Icons.grid_on),
                title: Text(context.tr('كثافة الأرانب (رأس/م² من مساحة الأقفاص)', 'Stocking density (head/m² cage floor)')),
                subtitle: density == null ? Text(context.tr('أدخل أبعاد الأقفاص لحسابها', 'Enter cage dimensions to compute')) : null,
                trailing: Text(fmt(density)),
              ),
            ]),
          ),
          ListView(padding: const EdgeInsets.all(12), children: [
            DropdownButtonFormField<String>(
              value: chartParam,
              items: [for (final e in envParams.entries) DropdownMenuItem(value: e.key, child: Text(ar ? e.value[0] : e.value[1]))],
              onChanged: (v) {
                chartParam = v!;
                _loadSeries();
              },
            ),
            const SizedBox(height: 12),
            SimpleChart(
              values: [for (final r in series) Repo.d(r['value'])!],
              labels: [for (final r in series) (r['ts'] as String).substring(5, 10)],
              height: 220,
              refLine: Repo.d(thresholds[chartParam]?['warn_max']),
            ),
            Text(context.tr('آخر 7 أيام • الخط الأحمر = حد التنبيه الأعلى', 'Last 7 days • red line = upper warning limit'), style: const TextStyle(fontSize: 11)),
          ]),
          ListView(padding: const EdgeInsets.all(12), children: [
            Text('MQTT (Wi-Fi / ESP32)', style: Theme.of(context).textTheme.titleMedium),
            Text('${context.tr('الحالة', 'Status')}: ${m.status}'),
            if (m.lastTs != null) Text('${context.tr('آخر رسالة', 'Last message')}: ${m.lastTs} — ${m.lastPayload}', style: const TextStyle(fontSize: 11)),
            const SizedBox(height: 8),
            TextField(controller: host, decoration: InputDecoration(labelText: context.tr('عنوان الخادم (Broker)', 'Broker host'))),
            const SizedBox(height: 6),
            TextField(controller: port, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Port')),
            const SizedBox(height: 6),
            TextField(controller: topic, decoration: const InputDecoration(labelText: 'Topic')),
            const SizedBox(height: 6),
            TextField(controller: user, decoration: InputDecoration(labelText: context.tr('اسم المستخدم (اختياري)', 'Username (optional)'))),
            const SizedBox(height: 6),
            TextField(controller: pass, obscureText: true, decoration: InputDecoration(labelText: context.tr('كلمة المرور (تُحفظ مشفرة)', 'Password (stored encrypted)'))),
            const SizedBox(height: 10),
            Row(children: [
              Expanded(
                child: FilledButton(
                  onPressed: () async {
                          if (host.text.trim().isEmpty) {
                            toast(context, context.tr('أدخل عنوان الخادم', 'Enter broker host'), error: true);
                            return;
                          }
                          await Repo.i.setSetting('mqtt.host', host.text.trim());
                          await Repo.i.setSetting('mqtt.port', port.text.trim());
                          await Repo.i.setSetting('mqtt.topic', topic.text.trim());
                          await Repo.i.setSetting('mqtt.user', user.text.trim());
                          await Security.saveSecret('mqtt.pass', pass.text);
                          await MqttService.i.connect(
                              host: host.text.trim(),
                              port: int.tryParse(port.text) ?? 1883,
                              topic: topic.text.trim(),
                              user: user.text.trim(),
                              pass: pass.text,
                              farm: st.farmId);
                        },
                  child: Text(context.tr('اتصال', 'Connect')),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton(onPressed: MqttService.i.disconnect, child: Text(context.tr('قطع', 'Disconnect'))),
            ]),
            const SizedBox(height: 12),
            InfoBanner(
                context.tr(
                    'صيغة الرسالة المتوقعة (JSON): {"location":"hall-1","temp_c":24.3,"humidity_pct":61,"nh3_ppm":4,"co2_ppm":850}. يوجد برنامج ESP32 جاهز في مجلد firmware. الاتصال يعمل أثناء فتح التطبيق.',
                    'Expected payload (JSON): {"location":"hall-1","temp_c":24.3,"humidity_pct":61,"nh3_ppm":4,"co2_ppm":850}. ESP32 firmware is provided in /firmware. Connection runs while the app is open.'),
                color: AppColors.grey),
            const Divider(height: 28),
            Text('Bluetooth LE (ESP32)', style: Theme.of(context).textTheme.titleMedium),
            Text('${context.tr('الحالة', 'Status')}: ${_bleStatus(context, BleSensorService.i.status)}'),
            if (BleSensorService.i.lastTs != null)
              Text('${context.tr('آخر قراءة', 'Last reading')}: ${BleSensorService.i.lastTs} — ${BleSensorService.i.lastPayload}',
                  style: const TextStyle(fontSize: 11)),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(
                child: FilledButton.icon(
                  icon: const Icon(Icons.bluetooth_searching),
                  onPressed: BleSensorService.i.status == 'scanning' ? null : () => BleSensorService.i.scan(),
                  label: Text(context.tr('بحث عن الحساسات', 'Scan for sensors')),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton(onPressed: BleSensorService.i.disconnect, child: Text(context.tr('قطع', 'Disconnect'))),
            ]),
            for (final r in BleSensorService.i.found)
              ListTile(
                leading: const Icon(Icons.sensors),
                title: Text(r.device.platformName.isNotEmpty ? r.device.platformName : r.device.remoteId.str),
                subtitle: Text('${r.device.remoteId.str} • RSSI ${r.rssi} dBm'),
                trailing: TextButton(
                  onPressed: () => BleSensorService.i.connect(r.device, st.farmId),
                  child: Text(context.tr('اتصال', 'Connect')),
                ),
              ),
            InfoBanner(
                context.tr(
                    'يعمل مع برنامج firmware/esp32_ble_sensor (نفس صيغة JSON). القراءات خارج المدى الفيزيائي المعقول تُرفض وتُسجل كخلل حساس. الاتصال يعمل أثناء فتح التطبيق، ومدى Bluetooth نحو 10 أمتار.',
                    'Works with firmware/esp32_ble_sensor (same JSON format). Physically implausible readings are rejected and logged as sensor faults. The link runs while the app is open; Bluetooth range is about 10 m.'),
                color: AppColors.grey),
          ]),
        ]),
      ),
    );
  }
}
