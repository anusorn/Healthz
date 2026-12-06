/// Android alert notifications (sound + vibration) via flutter_local_notifications.
/// Posted from the main isolate, which the foreground service keeps alive with the
/// screen off, so alerts also arrive in the background.
library;

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart' show Color;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

class AlertNotifier {
  final _plugin = FlutterLocalNotificationsPlugin();
  bool _ready = false;

  Future<void> init() async {
    if (!Platform.isAndroid || _ready) return;
    try {
      await _plugin.initialize(
          settings: const InitializationSettings(android: AndroidInitializationSettings('@mipmap/ic_launcher')));
      _ready = true;
    } catch (e) {
      debugPrint('notifications init: $e');
    }
  }

  Future<void> show({required int id, required String kind, required String device, required int bpm,
      required int threshold, required bool sound}) async {
    if (!_ready) return;
    final high = kind == 'high';
    final details = AndroidNotificationDetails(
      sound ? 'hr_alerts' : 'hr_alerts_silent',
      sound ? 'Heart-rate alerts' : 'Heart-rate alerts (silent)',
      channelDescription: 'HIGH / LOW heart-rate limit alerts',
      importance: Importance.max,
      priority: Priority.high,
      category: AndroidNotificationCategory.alarm,
      playSound: sound,
      enableVibration: sound,
      vibrationPattern: sound ? Int64List.fromList([0, 400, 200, 400]) : null,
      color: high ? const Color(0xFFFF1744) : const Color(0xFF2979FF),
      ticker: 'Heart-rate alert',
    );
    try {
      await _plugin.show(
        id: id,
        title: '${high ? 'HIGH' : 'LOW'} heart rate: $bpm bpm',
        body: '$device — ${high ? 'above' : 'below'} $threshold bpm',
        notificationDetails: NotificationDetails(android: details),
      );
    } catch (e) {
      debugPrint('notification: $e');
    }
  }
}
