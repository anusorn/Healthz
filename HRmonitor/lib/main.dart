import 'package:flutter/material.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';

import 'monitor_controller.dart';
import 'ui/home_page.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  FlutterForegroundTask.initCommunicationPort();
  FlutterForegroundTask.init(
    androidNotificationOptions: AndroidNotificationOptions(
      channelId: 'hr_monitor',
      channelName: 'Heart-rate monitoring',
      channelDescription: 'Shown while heart-rate monitoring runs in the background.',
      onlyAlertOnce: true,
    ),
    iosNotificationOptions: const IOSNotificationOptions(showNotification: false),
    foregroundTaskOptions: ForegroundTaskOptions(
      eventAction: ForegroundTaskEventAction.nothing(),
      allowWakeLock: true,
    ),
  );
  final controller = MonitorController();
  runApp(HrApp(controller: controller));
}

class HrApp extends StatelessWidget {
  final MonitorController controller;
  const HrApp({super.key, required this.controller});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'HR Monitor',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        colorSchemeSeed: const Color(0xFFFF5252),
        scaffoldBackgroundColor: const Color(0xFF14171C),
        useMaterial3: true,
      ),
      home: HomePage(controller: controller),
    );
  }
}
