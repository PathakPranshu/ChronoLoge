import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/database_providers.dart';
import '../../../core/notifications/notification_service.dart';
import '../../../core/services/automatic_diary_summary_service.dart';
import '../../entries/viewmodels/diary_entry_view_model.dart';
import '../../entries/viewmodels/entries_view_model.dart';
import '../../entries/viewmodels/trash_view_model.dart';
import '../../entries/views/entries_page.dart';
import '../../entries/views/diary_view_page.dart';
import '../../integrations/health/viewmodels/health_integration_view_model.dart';
import '../../notifications/viewmodels/notification_view_model.dart';
import '../../search/views/search_page.dart';
import '../../settings/viewmodels/settings_view_model.dart';
import '../../settings/views/settings_page.dart';
import '../../today/viewmodels/today_view_model.dart';
import '../../today/views/today_page.dart';
import '../../tracking/viewmodels/background_tracking_controller.dart';

/// Holds the main pages and switches them with the bottom navigation bar.
class AppShell extends ConsumerStatefulWidget {
  const AppShell({required this.userId, super.key});

  final String userId;

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> {
  int _selectedIndex = 0;
  late final AppLifecycleListener _lifecycleListener;
  late final StreamSubscription<String> _notificationSubscription;
  late final NotificationService _notifications;
  bool _openingNotification = false;
  bool _generatingSummary = false;

  static const _pages = [
    TodayPage(),
    EntriesPage(),
    SearchPage(),
    SettingsPage(),
  ];

  @override
  void initState() {
    super.initState();
    _lifecycleListener = AppLifecycleListener(onResume: _handleResume);
    _notifications = ref.read(notificationServiceProvider);
    _notificationSubscription = _notifications.payloads.listen(
      (_) => unawaited(_openPendingNotifications()),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_openPendingNotifications());
      unawaited(_generatePendingSummary());
    });
  }

  @override
  void dispose() {
    _lifecycleListener.dispose();
    unawaited(_notificationSubscription.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(healthIntegrationViewModelProvider.select((_) => 0));
    ref.watch(trashMaintenanceProvider);
    return Scaffold(
      body: IndexedStack(index: _selectedIndex, children: _pages),
      bottomNavigationBar: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(
              color: Theme.of(context).colorScheme.outlineVariant,
            ),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.only(top: 1),
          child: NavigationBar(
            selectedIndex: _selectedIndex,
            onDestinationSelected: (index) {
              FocusManager.instance.primaryFocus?.unfocus();
              setState(() => _selectedIndex = index);
              if (index == 0) _syncHealth();
              if (index == 1) ref.invalidate(entriesViewModelProvider);
            },
            destinations: const [
              NavigationDestination(
                icon: Icon(Icons.explore_outlined),
                selectedIcon: Icon(Icons.explore),
                label: 'Today',
              ),
              NavigationDestination(
                icon: Icon(Icons.menu_book_outlined),
                selectedIcon: Icon(Icons.menu_book),
                label: 'Entries',
              ),
              NavigationDestination(
                icon: Icon(Icons.search_outlined),
                selectedIcon: Icon(Icons.search),
                label: 'Search',
              ),
              NavigationDestination(
                icon: Icon(Icons.settings_outlined),
                selectedIcon: Icon(Icons.settings),
                label: 'Settings',
              ),
            ],
          ),
        ),
      ),
    );
  }

  // Catches up integrations that may have been paused by the operating system.
  void _handleResume() {
    ref.invalidate(trashMaintenanceProvider);
    _syncHealth();
    unawaited(_generatePendingSummary());
    unawaited(
      ref.read(backgroundTrackingControllerProvider.notifier).checkWeatherNow(),
    );
  }

  // Catches up on a completed day the OS couldn't process overnight.
  Future<void> _generatePendingSummary() async {
    if (!mounted || _generatingSummary) return;
    _generatingSummary = true;
    try {
      final settings = await ref.read(settingsViewModelProvider.future);
      if (!mounted || !settings.automaticSummariesEnabled) return;
      final date = await ref
          .read(automaticDiarySummaryServiceProvider)
          .generatePendingDay();
      if (mounted && date != null) {
        ref.invalidate(diaryEntryViewModelProvider(date));
        ref.invalidate(entriesViewModelProvider);
      }
    } catch (_) {
      // A later resume or background check can try again.
    } finally {
      _generatingSummary = false;
    }
  }

  // Refreshes health data when Today is opened or the app returns to view.
  void _syncHealth() {
    final settings = ref.read(settingsViewModelProvider).value;
    if (settings?.healthIntegrationEnabled != true) return;
    ref.read(healthIntegrationViewModelProvider.notifier).syncNow();
  }

  // Handles taps once the signed-in app has been unlocked and can show dialogs.
  Future<void> _openPendingNotifications() async {
    if (!mounted || _openingNotification) return;
    _openingNotification = true;
    try {
      while (mounted) {
        final payload = _notifications.takePendingPayload();
        if (payload == null) return;
        await _handleNotificationPayload(payload);
      }
    } finally {
      _openingNotification = false;
    }
  }

  Future<void> _handleNotificationPayload(String payload) async {
    final summaryDate = NotificationService.summaryDate(payload, widget.userId);
    if (summaryDate != null) {
      await _openSummary(summaryDate);
      return;
    }
    final target = NotificationService.timelineTarget(payload, widget.userId);
    if (payload != 'today' && target == null) return;
    if (_selectedIndex != 0) setState(() => _selectedIndex = 0);
    if (target == null) return;

    try {
      final item = await ref
          .read(todayViewModelProvider.notifier)
          .findSnippet(target.dateKey, target.itemId);
      if (!mounted) return;
      if (item == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('This timeline entry is unavailable.')),
        );
        return;
      }
      await showTimelineItemEditor(context, ref, item);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not open this timeline entry.')),
        );
      }
    }
  }

  Future<void> _openSummary(String dateKey) async {
    try {
      final entry = await ref.read(diaryDatabaseProvider).readEntry(dateKey);
      if (!mounted) return;
      if (entry == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('This diary entry is unavailable.')),
        );
        return;
      }
      ref.invalidate(diaryEntryViewModelProvider(dateKey));
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) =>
              DiaryViewPage(date: DateTime.parse(dateKey), openSummary: true),
        ),
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not open this diary entry.')),
        );
      }
    }
  }
}
