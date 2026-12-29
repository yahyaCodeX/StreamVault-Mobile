import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../models/download_job.dart';
import '../models/media_info.dart';
import '../models/quality_option.dart';
import 'app_providers.dart';

class DownloadsNotifier extends Notifier<List<DownloadJob>> {
  static const int _maxConcurrent = 2;
  final Set<String> _runningIds = {};
  final Uuid _uuid = const Uuid();
  Timer? _persistDebounce;

  @override
  List<DownloadJob> build() {
    ref.onDispose(() => _persistDebounce?.cancel());
    return ref.read(prefsServiceProvider).loadJobs();
  }

  /// Enqueues a new download job and starts queue processing.
  DownloadJob enqueue({
    required MediaInfo mediaInfo,
    required MediaMode mode,
    required String format,
    required QualityOption quality,
  }) {
    final job = _buildJob(
      mediaInfo: mediaInfo,
      mode: mode,
      format: format,
      quality: quality,
    );

    state = [job, ...state];
    unawaited(ref.read(prefsServiceProvider).saveJobs(state));
    _pumpQueue();
    return job;
  }

  /// Used by `ShareOverlayScreen` (separate Flutter engine) to persist a new
  /// queued job into `SharedPreferences` without starting the download inside
  /// the short-lived overlay isolate.
  Future<DownloadJob> enqueueAndPersistOnly({
    required MediaInfo mediaInfo,
    required MediaMode mode,
    required String format,
    required QualityOption quality,
  }) async {
    final prefs = ref.read(prefsServiceProvider);
    final existing = await prefs.reloadAndLoadJobs();
    final job = _buildJob(
      mediaInfo: mediaInfo,
      mode: mode,
      format: format,
      quality: quality,
    );
    final updated = [job, ...existing];
    state = updated;
    await prefs.saveJobs(updated);
    return job;
  }

  /// Reloads persisted jobs from `SharedPreferences` (e.g., after
  /// `ShareOverlayActivity` queued a job) and starts any newly queued items.
  Future<void> reloadFromPrefsAndPump() async {
    final diskJobs = await ref.read(prefsServiceProvider).reloadAndLoadJobs();
    final currentById = {for (final j in state) j.id: j};

    final merged = <DownloadJob>[];
    var changed = false;

    for (final diskJob in diskJobs) {
      final inMem = currentById.remove(diskJob.id);
      if (inMem != null) {
        merged.add(inMem);
      } else {
        merged.add(diskJob);
        changed = true;
      }
    }

    if (currentById.isNotEmpty) {
      merged.insertAll(0, currentById.values);
      changed = true;
    }

    if (changed) {
      state = merged;
    }
    _pumpQueue();
  }

  DownloadJob _buildJob({
    required MediaInfo mediaInfo,
    required MediaMode mode,
    required String format,
    required QualityOption quality,
  }) {
    return DownloadJob(
      id: _uuid.v4(),
      url: mediaInfo.url,
      title: mediaInfo.title,
      source: mediaInfo.source,
      format: format.toUpperCase(),
      qualityLabel: quality.label,
      mode: mode,
      status: DownloadStatus.queued,
      createdAt: DateTime.now(),
      thumbnailUrl: mediaInfo.thumbnailUrl,
      streamUrl: quality.streamUrl,
      audioStreamUrl: quality.audioStreamUrl,
      httpHeaders: quality.httpHeaders,
      targetHeight: quality.height,
      targetBitrateKbps: quality.targetBitrateKbps ?? quality.bitrateKbps,
      totalBytes: quality.estimatedBytes ?? 0,
      durationSeconds: mediaInfo.duration?.inSeconds,
      statusNote: 'Waiting in queue...',
    );
  }

  Future<void> cancel(String jobId) async {
    final idx = state.indexWhere((j) => j.id == jobId);
    if (idx == -1) return;
    final job = state[idx];

    if (job.status == DownloadStatus.queued) {
      _replaceJob(
        job.copyWith(
          status: DownloadStatus.cancelled,
          speedBytesPerSec: 0,
          clearEta: true,
          statusNote: 'Cancelled',
        ),
      );
      return;
    }

    await ref.read(downloadServiceProvider).cancelJob(jobId);
  }

  void retry(String jobId) {
    final idx = state.indexWhere((j) => j.id == jobId);
    if (idx == -1) return;
    final job = state[idx];
    if (job.status.isActive) return;

    _replaceJob(
      job.copyWith(
        status: DownloadStatus.queued,
        progress: 0,
        downloadedBytes: 0,
        speedBytesPerSec: 0,
        clearEta: true,
        clearError: true,
        statusNote: 'Queued for retry...',
      ),
    );
    _pumpQueue();
  }

  Future<void> remove(String jobId) async {
    final idx = state.indexWhere((j) => j.id == jobId);
    if (idx != -1 && state[idx].status.isActive) {
      await cancel(jobId);
    }
    state = state.where((j) => j.id != jobId).toList(growable: false);
    _persistSoon();
  }

  void clearCompleted() {
    state = state.where((j) => !j.status.isDone).toList(growable: false);
    _persistSoon();
  }

  void _pumpQueue() {
    if (_runningIds.length >= _maxConcurrent) return;

    final queued = state
        .where((j) => j.status == DownloadStatus.queued && !_runningIds.contains(j.id))
        .toList()
        .reversed;

    for (final job in queued) {
      if (_runningIds.length >= _maxConcurrent) break;
      _startJob(job);
    }
  }

  void _startJob(DownloadJob job) {
    _runningIds.add(job.id);
    unawaited(
      ref
          .read(downloadServiceProvider)
          .runJob(
            job: job,
            onUpdate: (updated) {
              _replaceJob(updated);
            },
          )
          .whenComplete(() {
        _runningIds.remove(job.id);
        _persistSoon();
        _pumpQueue();
      }),
    );
  }

  void _replaceJob(DownloadJob updated) {
    final idx = state.indexWhere((j) => j.id == updated.id);
    if (idx == -1) return;
    final copy = [...state];
    copy[idx] = updated;
    state = copy;
    if (!updated.status.isActive || updated.status == DownloadStatus.queued) {
      _persistSoon();
    }
  }

  void _persistSoon() {
    _persistDebounce?.cancel();
    _persistDebounce = Timer(const Duration(milliseconds: 400), () {
      ref.read(prefsServiceProvider).saveJobs(state);
    });
  }
}

final downloadsProvider =
    NotifierProvider<DownloadsNotifier, List<DownloadJob>>(
  DownloadsNotifier.new,
);

final activeDownloadsCountProvider = Provider<int>((ref) {
  return ref.watch(downloadsProvider).where((j) => j.status.isActive).length;
});
