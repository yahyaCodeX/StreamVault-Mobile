import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/media_info.dart';
import '../models/quality_option.dart';
import '../services/extractor_service.dart';
import '../utils/url_validator.dart';
import 'app_providers.dart';
import 'settings_provider.dart';

class MediaSelectionState {
  const MediaSelectionState({
    this.url = '',
    this.isLoading = false,
    this.loadingNote,
    this.error,
    this.validationError,
    this.mediaInfo,
    this.mode = MediaMode.video,
    this.videoContainer = 'MP4',
    this.audioContainer = 'M4A',
    this.selectedQualityId,
  });

  final String url;
  final bool isLoading;
  final String? loadingNote;
  final String? error;
  final String? validationError;
  final MediaInfo? mediaInfo;
  final MediaMode mode;
  final String videoContainer;
  final String audioContainer;
  final String? selectedQualityId;

  String get activeContainer =>
      mode == MediaMode.video ? videoContainer : audioContainer;

  List<QualityOption> get availableQualities {
    final info = mediaInfo;
    if (info == null) return const [];
    return mode == MediaMode.video ? info.videoQualities : info.audioQualities;
  }

  QualityOption? get selectedQuality {
    final list = availableQualities;
    if (list.isEmpty) return null;
    if (selectedQualityId != null) {
      for (final q in list) {
        if (q.id == selectedQualityId) return q;
      }
    }
    return list.first;
  }

  MediaSelectionState copyWith({
    String? url,
    bool? isLoading,
    String? loadingNote,
    bool clearLoadingNote = false,
    String? error,
    bool clearError = false,
    String? validationError,
    bool clearValidationError = false,
    MediaInfo? mediaInfo,
    bool clearMediaInfo = false,
    MediaMode? mode,
    String? videoContainer,
    String? audioContainer,
    String? selectedQualityId,
    bool clearSelectedQuality = false,
  }) {
    return MediaSelectionState(
      url: url ?? this.url,
      isLoading: isLoading ?? this.isLoading,
      loadingNote: clearLoadingNote ? null : (loadingNote ?? this.loadingNote),
      error: clearError ? null : (error ?? this.error),
      validationError: clearValidationError
          ? null
          : (validationError ?? this.validationError),
      mediaInfo: clearMediaInfo ? null : (mediaInfo ?? this.mediaInfo),
      mode: mode ?? this.mode,
      videoContainer: videoContainer ?? this.videoContainer,
      audioContainer: audioContainer ?? this.audioContainer,
      selectedQualityId: clearSelectedQuality
          ? null
          : (selectedQualityId ?? this.selectedQualityId),
    );
  }
}

class MediaSelectionNotifier extends Notifier<MediaSelectionState> {
  @override
  MediaSelectionState build() {
    final settings = ref.read(settingsProvider);
    return MediaSelectionState(
      videoContainer: settings.defaultVideoContainer,
      audioContainer: settings.defaultAudioContainer,
    );
  }

  void updateUrl(String value) {
    state = state.copyWith(
      url: value,
      clearValidationError: true,
      clearError: true,
    );
  }

  Future<void> fetchMedia(String rawUrl) async {
    final trimmed = rawUrl.trim();
    final validation = UrlValidator.validate(trimmed);
    if (!validation.isValid) {
      state = state.copyWith(
        url: trimmed,
        validationError: validation.error,
        clearError: true,
      );
      return;
    }

    state = state.copyWith(
      url: trimmed,
      isLoading: true,
      clearLoadingNote: true,
      clearError: true,
      clearValidationError: true,
      clearMediaInfo: true,
      clearSelectedQuality: true,
    );

    final extractor = ref.read(extractorServiceProvider);
    var completed = false;
    extractor.fetchYouTubeQuickPreview(trimmed).then((preview) {
      if (completed || preview == null) return;
      state = state.copyWith(loadingNote: 'Loading formats: ${preview.title}');
    });

    try {
      final info = await extractor.extract(
        trimmed,
        onStatus: (msg) {
          state = state.copyWith(loadingNote: msg);
        },
      );
      completed = true;
      final preferredQuality = ref.read(settingsProvider).defaultQuality;
      final defaultSelection = _pickDefaultQuality(
        state.mode == MediaMode.video
            ? info.videoQualities
            : info.audioQualities,
        preferredQuality,
      );

      state = state.copyWith(
        isLoading: false,
        clearLoadingNote: true,
        mediaInfo: info,
        selectedQualityId: defaultSelection?.id,
      );
    } on ExtractorException catch (e) {
      state = state.copyWith(
        isLoading: false,
        clearLoadingNote: true,
        error: e.message,
      );
    } catch (e) {
      state = state.copyWith(
        isLoading: false,
        clearLoadingNote: true,
        error: 'Failed to analyze URL: $e',
      );
    }
  }

  void setMode(MediaMode mode) {
    if (state.mode == mode) return;
    final info = state.mediaInfo;
    final list = info == null
        ? const <QualityOption>[]
        : (mode == MediaMode.video ? info.videoQualities : info.audioQualities);
    final preferred = ref.read(settingsProvider).defaultQuality;
    final nextSelected = _pickDefaultQuality(list, preferred)?.id;
    state = state.copyWith(
      mode: mode,
      selectedQualityId: nextSelected,
      clearSelectedQuality: nextSelected == null,
    );
  }

  void setContainer(String container) {
    if (state.mode == MediaMode.video) {
      state = state.copyWith(videoContainer: container);
    } else {
      state = state.copyWith(audioContainer: container);
    }
  }

  void selectQuality(String qualityId) {
    state = state.copyWith(selectedQualityId: qualityId);
  }

  void clear() {
    final settings = ref.read(settingsProvider);
    state = MediaSelectionState(
      videoContainer: settings.defaultVideoContainer,
      audioContainer: settings.defaultAudioContainer,
    );
  }

  QualityOption? _pickDefaultQuality(
    List<QualityOption> list,
    String preferredLabel,
  ) {
    if (list.isEmpty) return null;
    for (final q in list) {
      if (q.label.toLowerCase() == preferredLabel.toLowerCase()) return q;
    }
    return list.first;
  }
}

final mediaSelectionProvider =
    NotifierProvider<MediaSelectionNotifier, MediaSelectionState>(
  MediaSelectionNotifier.new,
);
