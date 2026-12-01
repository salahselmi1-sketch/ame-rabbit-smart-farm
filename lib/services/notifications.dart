import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import '../core/repo.dart';

/// Offline local notifications (no internet required).
class Notifier {
  Notifier._();
  static final Notifier i = Notifier._();
  final _plugin = FlutterLocalNotificationsPlugin();
  bool _ready = false;

  static const _details = NotificationDetails(
    android: AndroidNotificationDetails(
      'ame_farm_alerts',
      'AME Farm alerts',
      channelDescription: 'Reminders and farm alerts',
      importance: Importance.high,
      priority: Priority.high,
    ),
  );

  Future<void> init({bool requestPermission = true}) async {
    try {
      tzdata.initializeTimeZones();
      const android = AndroidInitializationSettings('@mipmap/ic_launcher');
      await _plugin.initialize(const InitializationSettings(android: android));
      final impl = _plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      if (requestPermission) await impl?.requestNotificationsPermission();
      _ready = true;
    } catch (e, st) {
      await Repo.i.logError('notifications.init', e, st);
    }
  }

  Future<void> show(int id, String title, String body) async {
    if (!_ready) return;
    try {
      await _plugin.show(id, title, body, _details);
    } catch (e, st) {
      await Repo.i.logError('notifications.show', e, st);
    }
  }

  Future<void> schedule(int id, DateTime when, String title, String body) async {
    if (!_ready || when.isBefore(DateTime.now())) return;
    try {
      await _plugin.zonedSchedule(
        id,
        title,
        body,
        tz.TZDateTime.from(when.toUtc(), tz.UTC),
        _details,
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        uiLocalNotificationDateInterpretation:
            UILocalNotificationDateInterpretation.absoluteTime,
      );
    } catch (e, st) {
      await Repo.i.logError('notifications.schedule', e, st);
    }
  }

  Future<void> cancel(int id) async {
    if (!_ready) return;
    await _plugin.cancel(id);
  }
}

/// Persistent reminders: stored in SQLite *and* scheduled as notifications
/// at 08:00 on the due day, so they survive reboots via re-scheduling at
/// app start.
class Reminders {
  static Future<int> add({
    required DateTime due,
    required String type,
    required String title,
    String body = '',
    String? refTable,
    int? refId,
  }) async {
    final id = await Repo.i.insert('reminders', {
      'due': Repo.dayIso(due),
      'type': type,
      'title': title,
      'body': body,
      'ref_table': refTable,
      'ref_id': refId,
      'notified': 0,
      'done': 0,
    }, audit: false);
    await Notifier.i.schedule(100000 + id, DateTime(due.year, due.month, due.day, 8), title, body);
    return id;
  }

  static Future<void> rescheduleAll() async {
    final rows = await Repo.i.query('reminders', where: 'done = 0 AND due >= ?', args: [Repo.dayIso(DateTime.now())]);
    for (final r in rows) {
      final due = DateTime.parse(r['due'] as String);
      await Notifier.i.schedule(100000 + (r['id'] as int), DateTime(due.year, due.month, due.day, 8),
          r['title'] as String, (r['body'] as String?) ?? '');
    }
  }

  static Future<void> complete(int id) async {
    await Repo.i.update('reminders', id, {'done': 1});
    await Notifier.i.cancel(100000 + id);
  }

  static Future<void> cancelFor(String table, int refId) async {
    final rows = await Repo.i.query('reminders', where: 'ref_table = ? AND ref_id = ? AND done = 0', args: [table, refId]);
    for (final r in rows) {
      await complete(r['id'] as int);
    }
  }
}
