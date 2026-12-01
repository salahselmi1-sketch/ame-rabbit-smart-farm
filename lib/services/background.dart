import 'package:flutter/widgets.dart';
import 'package:workmanager/workmanager.dart';

import '../core/db.dart';
import '../core/repo.dart';
import 'incidents.dart';
import 'notifications.dart';

/// Periodic background monitoring with Android WorkManager.
///
/// Every ~15 minutes (Android's minimum; the OS may defer it in Doze or
/// battery-saver) the app re-runs the same AlertScanner used in the
/// foreground over the RECORDED data of every farm: environment readings,
/// stock, expiry dates, mortality, overdue kindlings, withdrawal periods…
/// New problems become incidents and local notifications.
///
/// It never opens the camera or the microphone in the background and sends
/// nothing over the network.
const bgTaskName = 'ame.monitor.scan';
const bgSettingKey = 'bg.monitoring';

@pragma('vm:entry-point')
void bgDispatcher() {
  Workmanager().executeTask((task, input) async {
    WidgetsFlutterBinding.ensureInitialized();
    try {
      await AppDb.instance.open();
      if (await Repo.i.setting(bgSettingKey) != '1') return true;
      await Notifier.i.init(requestPermission: false);
      final ar = (await Repo.i.setting('language') ?? 'ar') != 'en';
      Repo.i.currentUser = 'background';
      var raised = 0;
      for (final f in await Repo.i.query('farms')) {
        raised += await AlertScanner.scan(f['id'] as int, ar: ar);
      }
      await Repo.i.setSetting('bg.last_run', '${DateTime.now().toIso8601String()} • $raised');
    } catch (e, st) {
      await Repo.i.logError('background.scan', e, st);
    }
    return true;
  });
}

class BackgroundMonitor {
  static bool _initialized = false;

  static Future<void> init() async {
    if (_initialized) return;
    try {
      await Workmanager().initialize(bgDispatcher, isInDebugMode: false);
      _initialized = true;
      if (await Repo.i.setting(bgSettingKey) == '1') await _register();
    } catch (e, st) {
      await Repo.i.logError('background.init', e, st);
    }
  }

  static Future<void> _register() => Workmanager().registerPeriodicTask(
        bgTaskName,
        bgTaskName,
        frequency: const Duration(minutes: 15),
        existingWorkPolicy: ExistingWorkPolicy.keep,
        constraints: Constraints(networkType: NetworkType.not_required),
      );

  static Future<bool> enabled() async => await Repo.i.setting(bgSettingKey) == '1';

  static Future<String?> lastRun() => Repo.i.setting('bg.last_run');

  static Future<void> setEnabled(bool on) async {
    await Repo.i.setSetting(bgSettingKey, on ? '1' : '0');
    if (!_initialized) return;
    if (on) {
      await _register();
    } else {
      await Workmanager().cancelByUniqueName(bgTaskName);
    }
  }
}
