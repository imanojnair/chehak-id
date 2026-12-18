import 'dart:async';

import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'app.dart';
import 'services/notification_service.dart';
import 'services/scheduler_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  FlutterForegroundTask.init(
    androidNotificationOptions: AndroidNotificationOptions(
      channelId: 'chehak_capture_channel',
      channelName: 'Chehak ID Capture',
      channelDescription: 'Live ID and Scheduled ID acoustic monitoring',
      channelImportance: NotificationChannelImportance.LOW,
      priority: NotificationPriority.LOW,
    ),
    iosNotificationOptions: const IOSNotificationOptions(),
    foregroundTaskOptions: ForegroundTaskOptions(
      eventAction: ForegroundTaskEventAction.nothing(),
      allowWakeLock: true,
    ),
  );

  runApp(const ProviderScope(child: ChehakApp()));
  unawaited(_initBackgroundServices());
}

Future<void> _initBackgroundServices() async {
  await NotificationService.instance.initialize();
  await SchedulerService.initialize();
  await SchedulerService.applyBackgroundSyncSchedule();
}
