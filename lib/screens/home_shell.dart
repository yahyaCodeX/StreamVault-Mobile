import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/app_providers.dart';
import '../providers/downloads_provider.dart';
import '../providers/media_provider.dart';
import '../providers/settings_provider.dart';
import '../theme/app_theme.dart';
import '../widgets/streamvault_logo.dart';
import '../widgets/violet_wave_backdrop.dart';
import 'downloader_screen.dart';
import 'downloads_screen.dart';
import 'settings_screen.dart';

class HomeShell extends ConsumerStatefulWidget {
  const HomeShell({super.key});

  @override
  ConsumerState<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends ConsumerState<HomeShell>
    with WidgetsBindingObserver {
  int _selectedIndex = 0;
  StreamSubscription<String>? _shareSub;
  StreamSubscription<void>? _queueSyncSub;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initShareIntent();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(ref.read(downloadsProvider.notifier).reloadFromPrefsAndPump());
    }
  }

  Future<void> _initShareIntent() async {
    final shareService = ref.read(shareIntentServiceProvider);
    _shareSub = shareService.onSharedUrl.listen(_handleSharedUrl);
    _queueSyncSub = shareService.onQueueSync.listen((_) {
      if (!mounted) return;
      unawaited(ref.read(downloadsProvider.notifier).reloadFromPrefsAndPump());
    });

    final initialUrl = await shareService.initialize();
    if (initialUrl != null && mounted) {
      _handleSharedUrl(initialUrl);
    }
  }

  void _handleSharedUrl(String url) {
    if (!mounted) return;
    setState(() => _selectedIndex = 0);
    FocusManager.instance.primaryFocus?.unfocus();
    ref.read(mediaSelectionProvider.notifier).fetchMedia(url);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _shareSub?.cancel();
    _queueSyncSub?.cancel();
    super.dispose();
  }

  void _goToDownloads() => setState(() => _selectedIndex = 1);

  @override
  Widget build(BuildContext context) {
    final activeCount = ref.watch(activeDownloadsCountProvider);
    final settings = ref.watch(settingsProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final activeIconColor = isDark ? AppColors.lavender : AppColors.lightPrimary;
    final inactiveIconColor =
        isDark ? AppColors.darkTextMuted : AppColors.lightTextMuted;

    final overlayStyle = SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
      statusBarBrightness: isDark ? Brightness.dark : Brightness.light,
      systemNavigationBarColor:
          isDark ? AppColors.darkSecondaryBg : AppColors.lightSurface,
      systemNavigationBarIconBrightness:
          isDark ? Brightness.light : Brightness.dark,
    );

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: overlayStyle,
      child: Stack(
        children: [
          Positioned.fill(
            child: ColoredBox(
              color: isDark ? AppColors.darkBg : AppColors.lightBg,
            ),
          ),
          const Positioned.fill(
            child: VioletWaveBackdrop(),
          ),
          Scaffold(
            backgroundColor: Colors.transparent,
            extendBody: false,
        appBar: AppBar(
          systemOverlayStyle: overlayStyle,
          titleSpacing: 16,
          title: const Row(
            children: [
              StreamVaultLogo(size: 34, borderRadius: 10),
              SizedBox(width: 11),
              Flexible(
                child: Text(
                  'StreamVault',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.3,
                  ),
                ),
              ),
            ],
          ),
        actions: [
          IconButton(
            tooltip: isDark ? 'Switch to light theme' : 'Switch to dark theme',
            onPressed: () {
              HapticFeedback.lightImpact();
              ref.read(settingsProvider.notifier).toggleTheme();
            },
            icon: Icon(
              settings.themeMode == ThemeMode.dark
                  ? Icons.light_mode_outlined
                  : Icons.dark_mode_outlined,
              size: 21,
              color: isDark
                  ? AppColors.darkTextSecondary
                  : AppColors.lightTextMuted,
            ),
          ),
          const SizedBox(width: 6),
        ],
      ),
      body: SafeArea(
        top: false,
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 180),
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          child: KeyedSubtree(
            key: ValueKey(_selectedIndex),
            child: switch (_selectedIndex) {
              0 => DownloaderScreen(onQueued: _goToDownloads),
              1 => const DownloadsScreen(),
              _ => const SettingsScreen(),
            },
          ),
        ),
      ),
      bottomNavigationBar: Container(
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(
              color: isDark ? AppColors.darkBorder : AppColors.lightBorder,
              width: 1,
            ),
          ),
        ),
        child: NavigationBar(
          selectedIndex: _selectedIndex,
          onDestinationSelected: (idx) {
            if (idx == _selectedIndex) return;
            HapticFeedback.selectionClick();
            setState(() => _selectedIndex = idx);
          },
          destinations: [
            NavigationDestination(
              icon: Icon(Icons.link_rounded, color: inactiveIconColor),
              selectedIcon: Icon(Icons.link_rounded, color: activeIconColor),
              label: 'Downloader',
            ),
            NavigationDestination(
              icon: Badge(
                isLabelVisible: activeCount > 0,
                backgroundColor:
                    isDark ? AppColors.violet : AppColors.lightPrimary,
                textColor: Colors.white,
                label: Text(
                  '$activeCount',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                child: Icon(Icons.download_rounded, color: inactiveIconColor),
              ),
              selectedIcon: Badge(
                isLabelVisible: activeCount > 0,
                backgroundColor:
                    isDark ? AppColors.violet : AppColors.lightPrimary,
                textColor: Colors.white,
                label: Text(
                  '$activeCount',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                child: Icon(Icons.download_rounded, color: activeIconColor),
              ),
              label: 'Downloads',
            ),
            NavigationDestination(
              icon: Icon(Icons.tune_rounded, color: inactiveIconColor),
              selectedIcon: Icon(Icons.tune_rounded, color: activeIconColor),
              label: 'Settings',
            ),
          ],
        ),
      ),
      ),
      ],
      ),
    );
  }
}
