import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:open_filex/open_filex.dart';

import '../models/download_job.dart';
import '../providers/downloads_provider.dart';
import '../theme/app_theme.dart';
import '../widgets/app_toast.dart';
import '../widgets/download_card.dart';

enum _DownloadFilter { all, active, done }

class DownloadsScreen extends ConsumerStatefulWidget {
  const DownloadsScreen({super.key});

  @override
  ConsumerState<DownloadsScreen> createState() => _DownloadsScreenState();
}

class _DownloadsScreenState extends ConsumerState<DownloadsScreen> {
  final TextEditingController _searchController = TextEditingController();
  _DownloadFilter _filter = _DownloadFilter.all;
  String _search = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  List<DownloadJob> _applyFilters(List<DownloadJob> jobs) {
    return jobs.where((j) {
      final matchesFilter = switch (_filter) {
        _DownloadFilter.all => true,
        _DownloadFilter.active => j.status.isActive,
        _DownloadFilter.done => j.status.isDone,
      };
      if (!matchesFilter) return false;
      if (_search.trim().isEmpty) return true;
      final q = _search.trim().toLowerCase();
      return j.title.toLowerCase().contains(q) ||
          j.source.displayName.toLowerCase().contains(q) ||
          j.format.toLowerCase().contains(q);
    }).toList();
  }

  Future<void> _openFile(DownloadJob job) async {
    final path = job.savedPath;
    if (path == null || path.isEmpty) {
      AppToast.show(context, 'File path unavailable.', type: ToastType.warning);
      return;
    }
    final mime = _mimeTypeForFormat(job.format);
    final result = await OpenFilex.open(path, type: mime);
    if (!mounted) return;
    if (result.type != ResultType.done) {
      AppToast.show(
        context,
        'Could not open file: ${result.message}',
        type: ToastType.warning,
      );
    }
  }

  String _mimeTypeForFormat(String format) {
    return switch (format.toUpperCase()) {
      'MP4' => 'video/mp4',
      'MKV' => 'video/x-matroska',
      'WEBM' => 'video/webm',
      'MP3' => 'audio/mpeg',
      'M4A' => 'audio/mp4',
      'AAC' => 'audio/aac',
      'OGG' => 'audio/ogg',
      'WAV' => 'audio/wav',
      _ => '*/*',
    };
  }

  Future<void> _copyUrl(String url, {String label = 'Source URL copied.'}) async {
    await Clipboard.setData(ClipboardData(text: url));
    if (mounted) {
      AppToast.show(context, label, type: ToastType.info);
    }
  }

  @override
  Widget build(BuildContext context) {
    // Only rebuild the screen list when jobs are added, removed, or change status;
    // progress/speed/ETA ticks are scoped to individual _ScopedDownloadCard widgets.
    ref.watch(
      downloadsProvider.select(
        (jobs) => jobs.map((j) => '${j.id}:${j.status.index}').join('|'),
      ),
    );
    final allJobs = ref.read(downloadsProvider);
    final filtered = _applyFilters(allJobs);
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final accent = isDark ? AppColors.violet : AppColors.lightPrimary;
    final primaryText = isDark ? AppColors.darkText : AppColors.lightText;
    final mutedText =
        isDark ? AppColors.darkTextMuted : AppColors.lightTextMuted;

    final activeCount = allJobs.where((j) => j.status.isActive).length;
    final doneCount = allJobs.where((j) => j.status.isDone).length;

    return SafeArea(
      top: false,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final hPad = constraints.maxWidth > 600 ? 28.0 : 16.0;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(hPad, 10, hPad, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Your downloads',
                      style: theme.textTheme.headlineSmall?.copyWith(
                        color: primaryText,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.5,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      doneCount == 0
                          ? 'Saved videos and audio appear here'
                          : '$doneCount saved ${doneCount == 1 ? 'file' : 'files'} in Downloads/StreamVault',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: mutedText,
                      ),
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      height: 44,
                      child: TextField(
                        controller: _searchController,
                        onChanged: (v) => setState(() => _search = v),
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: primaryText,
                        ),
                        decoration: InputDecoration(
                          hintText: 'Search downloads',
                          hintStyle: TextStyle(color: mutedText, fontSize: 13.5),
                          filled: true,
                          fillColor: isDark
                              ? AppColors.darkSurface
                              : AppColors.lightElevated,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          prefixIcon: Icon(
                            Icons.search_rounded,
                            size: 19,
                            color: mutedText,
                          ),
                          suffixIcon: _search.isNotEmpty
                              ? IconButton(
                                  tooltip: 'Clear search',
                                  onPressed: () {
                                    _searchController.clear();
                                    setState(() => _search = '');
                                  },
                                  icon: Icon(
                                    Icons.close_rounded,
                                    size: 18,
                                    color: mutedText,
                                  ),
                                )
                              : null,
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: BorderSide(
                              color: isDark
                                  ? const Color(0x1AB49AFF)
                                  : AppColors.lightBorder,
                            ),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: BorderSide(
                              color: AppColors.violet.withValues(alpha: 0.55),
                              width: 1.3,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    _SegmentedFilterBar(
                      selected: _filter,
                      allCount: allJobs.length,
                      activeCount: activeCount,
                      doneCount: doneCount,
                      isDark: isDark,
                      onChanged: (f) => setState(() => _filter = f),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: filtered.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 52,
                                height: 52,
                                decoration: BoxDecoration(
                                  color: accent.withValues(alpha: 0.12),
                                  borderRadius: BorderRadius.circular(16),
                                ),
                                child: Icon(
                                  Icons.download_done_rounded,
                                  size: 26,
                                  color: isDark
                                      ? AppColors.lavender
                                      : AppColors.lightPrimary,
                                ),
                              ),
                              const SizedBox(height: 12),
                              Text(
                                allJobs.isEmpty
                                    ? 'No downloads yet'
                                    : 'No matching downloads',
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                allJobs.isEmpty
                                    ? 'Saved videos and audio will appear here.'
                                    : 'Try clearing your search or switching tabs.',
                                textAlign: TextAlign.center,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: mutedText,
                                ),
                              ),
                            ],
                          ),
                        ),
                      )
                    : ListView.separated(
                        padding: EdgeInsets.fromLTRB(hPad, 2, hPad, 24),
                        itemCount: filtered.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 10),
                        itemBuilder: (context, index) {
                          final jobId = filtered[index].id;
                          return _ScopedDownloadCard(
                            key: ValueKey(jobId),
                            jobId: jobId,
                            onOpen: _openFile,
                            onCopyUrl: _copyUrl,
                          );
                        },
                      ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _SegmentedFilterBar extends StatelessWidget {
  const _SegmentedFilterBar({
    required this.selected,
    required this.allCount,
    required this.activeCount,
    required this.doneCount,
    required this.isDark,
    required this.onChanged,
  });

  final _DownloadFilter selected;
  final int allCount;
  final int activeCount;
  final int doneCount;
  final bool isDark;
  final ValueChanged<_DownloadFilter> onChanged;

  @override
  Widget build(BuildContext context) {
    final containerBg =
        isDark ? AppColors.darkSecondaryBg : AppColors.lightElevated;
    final hairline =
        isDark ? const Color(0x1AB49AFF) : AppColors.lightBorder;

    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: containerBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: hairline),
      ),
      child: Row(
        children: [
          Expanded(
            child: _SegmentTab(
              label: 'All ($allCount)',
              selected: selected == _DownloadFilter.all,
              isDark: isDark,
              onTap: () => onChanged(_DownloadFilter.all),
            ),
          ),
          Expanded(
            child: _SegmentTab(
              label: 'Active ($activeCount)',
              selected: selected == _DownloadFilter.active,
              isDark: isDark,
              onTap: () => onChanged(_DownloadFilter.active),
            ),
          ),
          Expanded(
            child: _SegmentTab(
              label: 'Done ($doneCount)',
              selected: selected == _DownloadFilter.done,
              isDark: isDark,
              onTap: () => onChanged(_DownloadFilter.done),
            ),
          ),
        ],
      ),
    );
  }
}

class _SegmentTab extends StatelessWidget {
  const _SegmentTab({
    required this.label,
    required this.selected,
    required this.isDark,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final bool isDark;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final activeBg = isDark ? AppColors.darkInput : AppColors.lightSurface;
    final activeText = isDark ? AppColors.darkText : AppColors.lightPrimary;
    final inactiveText =
        isDark ? AppColors.darkTextMuted : AppColors.lightTextMuted;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOutCubic,
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
        decoration: BoxDecoration(
          color: selected ? activeBg : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          border: selected
              ? Border.all(
                  color: AppColors.violet.withValues(alpha: isDark ? 0.35 : 0.28),
                )
              : null,
        ),
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: TextStyle(
            color: selected ? activeText : inactiveText,
            fontSize: 12.5,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
          ),
        ),
      ),
    );
  }
}

/// Scopes progress/speed/ETA rebuilds to a single download card instead of
/// rebuilding the entire DownloadsScreen on every 200ms progress tick.
class _ScopedDownloadCard extends ConsumerWidget {
  const _ScopedDownloadCard({
    super.key,
    required this.jobId,
    required this.onOpen,
    required this.onCopyUrl,
  });

  final String jobId;
  final Future<void> Function(DownloadJob job) onOpen;
  final Future<void> Function(String url, {String label}) onCopyUrl;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final job = ref.watch(
      downloadsProvider.select((jobs) {
        for (final j in jobs) {
          if (j.id == jobId) return j;
        }
        return null;
      }),
    );

    if (job == null) return const SizedBox.shrink();

    return DownloadCard(
      job: job,
      onCancel: () {
        ref.read(downloadsProvider.notifier).cancel(job.id);
        AppToast.show(
          context,
          'Cancelling download...',
          type: ToastType.warning,
        );
      },
      onRetry: () {
        ref.read(downloadsProvider.notifier).retry(job.id);
        AppToast.show(
          context,
          'Re-queued for download.',
          type: ToastType.info,
        );
      },
      onRemove: () {
        ref.read(downloadsProvider.notifier).remove(job.id);
      },
      onOpen: () => onOpen(job),
      onCopyUrl: () => onCopyUrl(job.url),
      onCopyStreamUrl: job.streamUrl != null
          ? () => onCopyUrl(
                job.streamUrl!,
                label: 'Captured stream URL copied.',
              )
          : null,
    );
  }
}
