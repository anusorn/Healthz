import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:permission_handler/permission_handler.dart';

/// Android runtime permissions: BLUETOOTH_SCAN/CONNECT on API 31+, location on API <= 30,
/// plus notifications (API 33+) for the foreground-service notification.
Future<bool> requestBlePermissions() async {
  if (!Platform.isAndroid) return true;
  final sdk = (await DeviceInfoPlugin().androidInfo).version.sdkInt;
  final perms = <Permission>[
    if (sdk >= 31) ...[Permission.bluetoothScan, Permission.bluetoothConnect] else Permission.locationWhenInUse,
  ];
  final res = await perms.request();
  if (sdk >= 33) {
    final n = await FlutterForegroundTask.checkNotificationPermission();
    if (n != NotificationPermission.granted) await FlutterForegroundTask.requestNotificationPermission();
  }
  return res.values.every((s) => s.isGranted || s.isLimited);
}
