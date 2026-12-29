import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/prefs_service.dart';
import 'app_providers.dart';

class SettingsNotifier extends Notifier<AppSettings> {
  @override
  AppSettings build() {
    final prefs = ref.watch(prefsServiceProvider);
    return prefs.loadSettings();
  }

  Future<void> toggleTheme() async {
    final next =
        state.themeMode == ThemeMode.dark ? ThemeMode.light : ThemeMode.dark;
    await _update(state.copyWith(themeMode: next));
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    await _update(state.copyWith(themeMode: mode));
  }

  Future<void> setDefaultQuality(String quality) async {
    await _update(state.copyWith(defaultQuality: quality));
  }

  Future<void> setDefaultVideoContainer(String container) async {
    await _update(state.copyWith(defaultVideoContainer: container));
  }

  Future<void> setDefaultAudioContainer(String container) async {
    await _update(state.copyWith(defaultAudioContainer: container));
  }

  Future<void> setAutoAnalyzeClipboard(bool enabled) async {
    await _update(state.copyWith(autoAnalyzeClipboard: enabled));
  }

  Future<void> _update(AppSettings next) async {
    state = next;
    await ref.read(prefsServiceProvider).saveSettings(next);
  }
}

final settingsProvider = NotifierProvider<SettingsNotifier, AppSettings>(
  SettingsNotifier.new,
);
