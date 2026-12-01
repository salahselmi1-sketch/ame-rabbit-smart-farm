import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'app.dart';
import 'core/app_state.dart';
import 'core/db.dart';
import 'core/repo.dart';
import 'services/background.dart';
import 'services/notifications.dart';

Future<void> main() async {
  runZonedGuarded(() async {
    WidgetsFlutterBinding.ensureInitialized();
    await AppDb.instance.open();
    FlutterError.onError = (details) {
      FlutterError.presentError(details);
      Repo.i.logError('flutter', details.exception, details.stack);
    };
    await Notifier.i.init();
    final state = AppState();
    await state.load();
    await Reminders.rescheduleAll();
    await BackgroundMonitor.init();
    runApp(ChangeNotifierProvider.value(value: state, child: const AmeApp()));
  }, (e, st) {
    Repo.i.logError('zone', e, st);
  });
}
