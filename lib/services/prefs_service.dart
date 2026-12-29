import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/download_job.dart';

class AppSettings {
  const AppSettings({
    this.themeMode = ThemeMode.dark,
    this.defaultQuality = '1080p',
    this.defaultVideoContainer = 'MP4',
    this.defaultAudioContainer = 'M4A',
    this.autoAnalyzeClipboard = false,
  });

  final ThemeMode themeMode;
  final String defaultQuality;
  final String defaultVideoContainer;
  final String defaultAudioContainer;
  final bool autoAnalyzeClipboard;

  AppSettings copyWith({
    ThemeMode? themeMode,
    String? defaultQuality,
    String? defaultVideoContainer,
    String? defaultAudioContainer,
    bool? autoAnalyzeClipboard,
  }) {
    return AppSettings(
      themeMode: themeMode ?? this.themeMode,
      defaultQuality: defaultQuality ?? this.defaultQuality,
      defaultVideoContainer:
          defaultVideoContainer ?? this.defaultVideoContainer,
      defaultAudioContainer:
          defaultAudioContainer ?? this.defaultAudioContainer,
      autoAnalyzeClipboard: autoAnalyzeClipboard ?? this.autoAnalyzeClipboard,
    );
  }
}

class PrefsService {
  PrefsService(this._prefs);

  final SharedPreferences _prefs;

  static const _kThemeMode = 'sv_theme_mode';
  static const _kDefaultQuality = 'sv_default_quality';
  static const _kDefaultVideoContainer = 'sv_default_video_container';
  static const _kDefaultAudioContainer = 'sv_default_audio_container';
  static const _kAutoAnalyze = 'sv_auto_analyze_clipboard';
  static const _kJobs = 'sv_download_jobs';

  AppSettings loadSettings() {
    final themeRaw = _prefs.getString(_kThemeMode) ?? 'dark';
    final themeMode = switch (themeRaw) {
      'light' => ThemeMode.light,
      'system' => ThemeMode.system,
      _ => ThemeMode.dark,
    };

    return AppSettings(
      themeMode: themeMode,
      defaultQuality: _prefs.getString(_kDefaultQuality) ?? '1080p',
      defaultVideoContainer: _prefs.getString(_kDefaultVideoContainer) ?? 'MP4',
      defaultAudioContainer: _prefs.getString(_kDefaultAudioContainer) ?? 'M4A',
      autoAnalyzeClipboard: _prefs.getBool(_kAutoAnalyze) ?? false,
    );
  }

  Future<void> saveSettings(AppSettings settings) async {
    await _prefs.setString(_kThemeMode, settings.themeMode.name);
    await _prefs.setString(_kDefaultQuality, settings.defaultQuality);
    await _prefs.setString(
      _kDefaultVideoContainer,
      settings.defaultVideoContainer,
    );
    await _prefs.setString(
      _kDefaultAudioContainer,
      settings.defaultAudioContainer,
    );
    await _prefs.setBool(_kAutoAnalyze, settings.autoAnalyzeClipboard);
  }

  List<DownloadJob> loadJobs() {
    final rawList = _prefs.getStringList(_kJobs) ?? const [];
    final jobs = <DownloadJob>[];
    for (final raw in rawList) {
      try {
        jobs.add(DownloadJob.fromJson(raw));
      } catch (_) {
        // Skip corrupted legacy entries gracefully.
      }
    }
    return jobs;
  }

  Future<List<DownloadJob>> reloadAndLoadJobs() async {
    await _prefs.reload();
    return loadJobs();
  }

  Future<void> saveJobs(List<DownloadJob> jobs) async {
    final encoded = jobs.map((j) => j.toJson()).toList(growable: false);
    await _prefs.setStringList(_kJobs, encoded);
  }
}
