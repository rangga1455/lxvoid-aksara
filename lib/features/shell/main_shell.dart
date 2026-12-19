import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants.dart';
import '../../providers/app_providers.dart';
import '../../services/app_update_platform_service.dart';
import '../browse/browse_screen.dart';
import '../history/history_screen.dart';
import '../library/library_screen.dart';
import '../more/app_update_dialog.dart';
import '../more/changelog_dialog.dart';
import '../more/more_screen.dart';
import '../updates/updates_screen.dart';

class MainShell extends ConsumerStatefulWidget {
  const MainShell({super.key});

  @override
  ConsumerState<MainShell> createState() => _MainShellState();
}

class _MainShellState extends ConsumerState<MainShell> {
  int _selectedIndex = 0;
  StreamSubscription<String>? _notifRouteSub;
  bool _startupUpdateChecked = false;

  @override
  void initState() {
    super.initState();
    _notifRouteSub = AppUpdatePlatformService.instance.routeStream.listen(
      _handleNotificationRoute,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _initNotificationAndUpdateCheck();
    });
  }

  @override
  void dispose() {
    _notifRouteSub?.cancel();
    super.dispose();
  }

  Future<void> _initNotificationAndUpdateCheck() async {
    final pending = await AppUpdatePlatformService.instance.consumePendingRoute();
    if (!mounted) return;
    if (pending != null) {
      _handleNotificationRoute(pending);
    }

    if (!_startupUpdateChecked &&
        !Platform.environment.containsKey('FLUTTER_TEST')) {
      _startupUpdateChecked = true;
      // "Yang Baru" first, so it never stacks on top of the update dialog.
      await showWhatsNewIfUpdated(context, ref);
      if (!mounted) return;
      final settings = ref.read(settingsProvider).value;
      if (settings == null || settings.autoCheckAppUpdate) {
        // Silent startup check (no-op on 404 / unpublished repo / offline).
        checkAndPromptAppUpdate(context, ref, manual: false).ignore();
      }
    }
  }

  void _handleNotificationRoute(String route) {
    if (!mounted) return;
    if (route == AppUpdatePlatformService.routeUpdates) {
      setState(() => _selectedIndex = 1);
      ref.invalidate(updatesProvider);
    } else if (route == AppUpdatePlatformService.routeAppUpdate) {
      checkAndPromptAppUpdate(context, ref, manual: true).ignore();
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider).value;
    final incognito = settings?.incognitoMode ?? false;
    final downloadState = ref.watch(downloadQueueProvider).value;
    final activeDownloads = downloadState?.activeCount ?? 0;

    final screens = <Widget>[
      LibraryScreen(onJumpToBrowse: () => setState(() => _selectedIndex = 3)),
      const UpdatesScreen(),
      const HistoryScreen(),
      const BrowseScreen(),
      const MoreScreen(),
    ];

    final isWide = MediaQuery.sizeOf(context).width >= 760;

    Widget bodyContent = IndexedStack(
      index: _selectedIndex,
      children: screens,
    );

    if (incognito) {
      bodyContent = Column(
        children: [
          Material(
            color: Theme.of(context).colorScheme.tertiaryContainer,
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      Icons.visibility_off_rounded,
                      size: 16,
                      color: Theme.of(context).colorScheme.onTertiaryContainer,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'Mode Incognito Aktif — Riwayat baca tidak dicatat',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color:
                            Theme.of(context).colorScheme.onTertiaryContainer,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Expanded(child: bodyContent),
        ],
      );
    }

    if (isWide) {
      final extended = MediaQuery.sizeOf(context).width >= 1100;
      return Scaffold(
        body: Row(
          children: [
            NavigationRail(
              selectedIndex: _selectedIndex,
              extended: extended,
              minWidth: 74,
              minExtendedWidth: 214,
              labelType: extended
                  ? NavigationRailLabelType.none
                  : NavigationRailLabelType.all,
              leading: Padding(
                padding: EdgeInsets.fromLTRB(
                  extended ? 14 : 0,
                  14,
                  extended ? 14 : 0,
                  18,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: Image.asset(
                        AppConstants.appLogoAsset,
                        width: 36,
                        height: 36,
                        filterQuality: FilterQuality.medium,
                      ),
                    ),
                    if (extended) ...[
                      const SizedBox(width: 11),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            AppConstants.appName,
                            style: Theme.of(context)
                                .textTheme
                                .titleMedium
                                ?.copyWith(
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: -0.2,
                                ),
                          ),
                          Text(
                            'v${AppConstants.appVersion}',
                            style: Theme.of(context)
                                .textTheme
                                .labelSmall
                                ?.copyWith(
                                  color: Theme.of(context)
                                      .colorScheme
                                      .onSurfaceVariant,
                                ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              onDestinationSelected: (i) => setState(() => _selectedIndex = i),
              destinations: [
                const NavigationRailDestination(
                  icon: Icon(Icons.collections_bookmark_outlined),
                  selectedIcon: Icon(Icons.collections_bookmark),
                  label: Text('Library'),
                ),
                const NavigationRailDestination(
                  icon: Icon(Icons.new_releases_outlined),
                  selectedIcon: Icon(Icons.new_releases),
                  label: Text('Updates'),
                ),
                const NavigationRailDestination(
                  icon: Icon(Icons.history_outlined),
                  selectedIcon: Icon(Icons.history),
                  label: Text('History'),
                ),
                const NavigationRailDestination(
                  icon: Icon(Icons.explore_outlined),
                  selectedIcon: Icon(Icons.explore),
                  label: Text('Browse'),
                ),
                NavigationRailDestination(
                  icon: Badge(
                    isLabelVisible: activeDownloads > 0,
                    label: Text('$activeDownloads'),
                    child: const Icon(Icons.more_horiz),
                  ),
                  selectedIcon: Badge(
                    isLabelVisible: activeDownloads > 0,
                    label: Text('$activeDownloads'),
                    child: const Icon(Icons.more_horiz),
                  ),
                  label: const Text('More'),
                ),
              ],
            ),
            const VerticalDivider(width: 1),
            Expanded(child: bodyContent),
          ],
        ),
      );
    }

    return Scaffold(
      body: bodyContent,
      bottomNavigationBar: NavigationBar(
        selectedIndex: _selectedIndex,
        onDestinationSelected: (i) => setState(() => _selectedIndex = i),
        destinations: [
          const NavigationDestination(
            icon: Icon(Icons.collections_bookmark_outlined),
            selectedIcon: Icon(Icons.collections_bookmark),
            label: 'Library',
          ),
          const NavigationDestination(
            icon: Icon(Icons.new_releases_outlined),
            selectedIcon: Icon(Icons.new_releases),
            label: 'Updates',
          ),
          const NavigationDestination(
            icon: Icon(Icons.history_outlined),
            selectedIcon: Icon(Icons.history),
            label: 'History',
          ),
          const NavigationDestination(
            icon: Icon(Icons.explore_outlined),
            selectedIcon: Icon(Icons.explore),
            label: 'Browse',
          ),
          NavigationDestination(
            icon: Badge(
              isLabelVisible: activeDownloads > 0,
              label: Text('$activeDownloads'),
              child: const Icon(Icons.more_horiz),
            ),
            selectedIcon: Badge(
              isLabelVisible: activeDownloads > 0,
              label: Text('$activeDownloads'),
              child: const Icon(Icons.more_horiz),
            ),
            label: 'More',
          ),
        ],
      ),
    );
  }
}
