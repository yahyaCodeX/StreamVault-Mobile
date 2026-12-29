import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/app_providers.dart';
import '../providers/downloads_provider.dart';
import '../providers/settings_provider.dart';
import '../services/storage_service.dart';
import '../theme/app_theme.dart';
import '../widgets/app_toast.dart';
import '../widgets/developer_footer.dart';
import '../widgets/glass_card.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  static const _qualities = ['4K', '1440p', '1080p', '720p', '480p'];
  static const _videoContainers = ['MP4', 'MKV', 'WEBM'];
  static const _audioContainers = ['M4A', 'MP3'];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final notifier = ref.read(settingsProvider.notifier);
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final accent = isDark ? AppColors.lavender : AppColors.lightPrimary;
    final doneCount =
        ref.watch(downloadsProvider).where((j) => j.status.isDone).length;

    return SafeArea(
      top: false,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final hPad = constraints.maxWidth > 600 ? 28.0 : 16.0;
          return ListView(
            padding: EdgeInsets.fromLTRB(hPad, 10, hPad, 28),
            children: [
              Text(
                'Settings',
                style: theme.textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.4,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Choose your preferences',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 16),

              GlassCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _SectionTitle(
                      icon: Icons.palette_outlined,
                      title: 'Appearance',
                      color: accent,
                    ),
                    const SizedBox(height: 8),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Dark Theme'),
                      subtitle: const Text('Obsidian Violet dark interface'),
                      value: settings.themeMode == ThemeMode.dark,
                      onChanged: (isDarkMode) => notifier.setThemeMode(
                        isDarkMode ? ThemeMode.dark : ThemeMode.light,
                      ),
                    ),
                    const Divider(height: 16),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Auto-fetch pasted link'),
                      subtitle: const Text(
                        'Automatically look up video info when pasting',
                      ),
                      value: settings.autoAnalyzeClipboard,
                      onChanged: notifier.setAutoAnalyzeClipboard,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),

              GlassCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _SectionTitle(
                      icon: Icons.tune_rounded,
                      title: 'Download Defaults',
                      color: accent,
                    ),
                    const SizedBox(height: 14),
                    _SettingDropdown(
                      label: 'Preferred Quality',
                      value: settings.defaultQuality,
                      items: _qualities,
                      onChanged: (v) {
                        if (v != null) notifier.setDefaultQuality(v);
                      },
                    ),
                    const SizedBox(height: 12),
                    _SettingDropdown(
                      label: 'Video Format',
                      value: settings.defaultVideoContainer,
                      items: _videoContainers,
                      onChanged: (v) {
                        if (v != null) notifier.setDefaultVideoContainer(v);
                      },
                    ),
                    const SizedBox(height: 12),
                    _SettingDropdown(
                      label: 'Audio Format',
                      value: settings.defaultAudioContainer,
                      items: _audioContainers,
                      onChanged: (v) {
                        if (v != null) notifier.setDefaultAudioContainer(v);
                      },
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),

              GlassCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _SectionTitle(
                      icon: Icons.folder_outlined,
                      title: 'Storage & Engine',
                      color: accent,
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Icon(
                          Icons.folder_rounded,
                          color: accent,
                          size: 22,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                StorageService.publicDisplayPath,
                                style: AppTheme.mono(
                                  context,
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                'Saved files stay in your Downloads folder.',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size.fromHeight(44),
                        side: BorderSide(color: theme.colorScheme.outline),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      onPressed: doneCount == 0
                          ? null
                          : () {
                              ref
                                  .read(downloadsProvider.notifier)
                                  .clearCompleted();
                              AppToast.show(
                                context,
                                'Cleared completed history (files stay in Downloads).',
                                type: ToastType.info,
                              );
                            },
                      icon: const Icon(Icons.cleaning_services_rounded, size: 18),
                      label: Text('Clear Completed History ($doneCount)'),
                    ),
                    const SizedBox(height: 10),
                    _UpdateEngineButton(),
                  ],
                ),
              ),
              const SizedBox(height: 24),
              const DeveloperFooter(),
            ],
          );
        },
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({
    required this.icon,
    required this.title,
    required this.color,
  });

  final IconData icon;
  final String title;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 18, color: color),
        const SizedBox(width: 8),
        Text(
          title,
          style: Theme.of(context).textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
              ),
        ),
      ],
    );
  }
}

class _SettingDropdown extends StatelessWidget {
  const _SettingDropdown({
    required this.label,
    required this.value,
    required this.items,
    required this.onChanged,
  });

  final String label;
  final String value;
  final List<String> items;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w500,
                ),
          ),
        ),
        DropdownButtonHideUnderline(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: isDark ? AppColors.darkInput : AppColors.lightElevated,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Theme.of(context).colorScheme.outline),
            ),
            child: DropdownButton<String>(
              value: items.contains(value) ? value : items.first,
              items: items
                  .map(
                    (e) => DropdownMenuItem<String>(
                      value: e,
                      child: Text(
                        e,
                        style: AppTheme.mono(context, fontSize: 12.5),
                      ),
                    ),
                  )
                  .toList(),
              onChanged: onChanged,
            ),
          ),
        ),
      ],
    );
  }
}

class _UpdateEngineButton extends ConsumerStatefulWidget {
  @override
  ConsumerState<_UpdateEngineButton> createState() =>
      _UpdateEngineButtonState();
}

class _UpdateEngineButtonState extends ConsumerState<_UpdateEngineButton> {
  bool _updating = false;

  Future<void> _update() async {
    if (_updating) return;
    HapticFeedback.lightImpact();
    setState(() => _updating = true);
    try {
      final status = await ref.read(ytdlpServiceProvider).updateEngine();
      if (!mounted) return;
      final label = status == 'ALREADY_UP_TO_DATE'
          ? 'Download engine is already up to date.'
          : 'Download engine updated.';
      AppToast.show(context, label, type: ToastType.success);
    } on PlatformException catch (e) {
      if (!mounted) return;
      AppToast.show(
        context,
        'Engine update failed: ${e.message ?? e.code}',
        type: ToastType.error,
      );
    } catch (e) {
      if (!mounted) return;
      AppToast.show(
        context,
        'Engine update failed: $e',
        type: ToastType.error,
      );
    } finally {
      if (mounted) setState(() => _updating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return OutlinedButton.icon(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size.fromHeight(44),
        side: BorderSide(color: Theme.of(context).colorScheme.outline),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
        ),
      ),
      onPressed: _updating ? null : _update,
      icon: _updating
          ? const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.system_update_alt_rounded, size: 18),
      label: Text(
        _updating
            ? 'Updating Download Engine...'
            : 'Update Download Engine',
      ),
    );
  }
}
