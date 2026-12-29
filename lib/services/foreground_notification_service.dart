import 'dart:io';

import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

/// Bridges Dart download progress/completion into Android's
/// `DownloadForegroundService` so downloads continue reliably in the background
/// with a live silent notification.
class ForegroundNotificationService {
  ForegroundNotificationService();

  static const MethodChannel _channel =
      MethodChannel('com.streamvault.mobile/foreground_download');

  bool _permissionChecked = false;

  Future<void> ensureNotificationPermission() async {
    if (!Platform.isAndroid || _permissionChecked) return;
    _permissionChecked = true;
    try {
      final status = await Permission.notification.status;
      if (status.isDenied) {
        await Permission.notification.request();
      }
    } catch (_) {
      // Gracefully ignore on older Android or restricted contexts.
    }
  }

  Future<void> startForeground({
    required String title,
    int progress = 0,
    String subtext = '',
    int activeCount = 1,
  }) async {
    if (!Platform.isAndroid) return;
    await ensureNotificationPermission();
    try {
      await _channel.invokeMethod<void>('startForeground', {
        'title': title,
        'progress': progress.clamp(0, 100),
        'subtext': subtext,
        'activeCount': activeCount,
      });
    } on PlatformException {
      // Ignore if running in a non-MainActivity isolate or unsupported device.
    } on MissingPluginException {
      // Ignore on non-Android platforms.
    }
  }

  Future<void> updateProgress({
    required String title,
    required int progress,
    String subtext = '',
    int activeCount = 1,
  }) async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<void>('updateProgress', {
        'title': title,
        'progress': progress.clamp(0, 100),
        'subtext': subtext,
        'activeCount': activeCount,
      });
    } on PlatformException {
      // Ignore transient platform errors.
    } on MissingPluginException {
      // Ignore on non-Android platforms.
    }
  }

  Future<void> complete({
    required String title,
    required bool success,
    required int activeCount,
  }) async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<void>('complete', {
        'title': title,
        'success': success,
        'activeCount': activeCount,
      });
    } on PlatformException {
      // Ignore transient platform errors.
    } on MissingPluginException {
      // Ignore on non-Android platforms.
    }
  }

  Future<void> stop() async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<void>('stop');
    } on PlatformException {
      // Ignore transient platform errors.
    } on MissingPluginException {
      // Ignore on non-Android platforms.
    }
  }
}
