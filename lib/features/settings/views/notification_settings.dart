import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../notifications/viewmodels/notification_view_model.dart';
import '../models/app_settings.dart';
import '../viewmodels/settings_view_model.dart';

/// Settings > Notifications: the daily reminder and photo prompts.
class NotificationSettings extends ConsumerWidget {
  const NotificationSettings({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings =
        ref.watch(settingsViewModelProvider).value ?? const AppSettings();
    final notifications = ref.watch(notificationViewModelProvider);
    final model = ref.read(notificationViewModelProvider.notifier);
    final status = notifications.value;
    final reminderTime = TimeOfDay(
      hour: settings.dailyReminderHour,
      minute: settings.dailyReminderMinute,
    );
    final timeLabel = MaterialLocalizations.of(context).formatTimeOfDay(
      reminderTime,
      alwaysUse24HourFormat: ref.watch(use24HourProvider),
    );

    return Column(
      children: [
        Card(
          child: SwitchListTile.adaptive(
            secondary: const Icon(Icons.notifications_outlined),
            title: const Text('Allow notifications'),
            subtitle: Text(
              status?.message ?? 'Checking notification status...',
            ),
            value: settings.notificationsEnabled,
            onChanged: notifications.isLoading || (status?.isBusy ?? false)
                ? null
                : model.setNotificationsEnabled,
          ),
        ),
        if (settings.notificationsEnabled) ...[
          // One row: the switch turns the reminder on, the row sets its time.
          Card(
            child: ListTile(
              leading: const Icon(Icons.edit_calendar_outlined),
              title: const Text('Daily diary reminder'),
              subtitle: Text(
                settings.dailyReminderEnabled
                    ? 'Every day at $timeLabel · tap to change'
                    : 'Remind me to finish today\'s entry',
              ),
              trailing: Switch.adaptive(
                value: settings.dailyReminderEnabled,
                onChanged: model.setDailyReminderEnabled,
              ),
              onTap: settings.dailyReminderEnabled
                  ? () => _pickReminderTime(context, model, reminderTime)
                  : null,
            ),
          ),
          Card(
            child: SwitchListTile.adaptive(
              secondary: const Icon(Icons.add_a_photo_outlined),
              title: const Text('Photo prompts'),
              subtitle: const Text(
                'Suggest adding a photo when you spend time somewhere new',
              ),
              value: settings.photoPromptsEnabled,
              onChanged: model.setPhotoPromptsEnabled,
            ),
          ),
        ],
      ],
    );
  }

  // Opens the platform time picker and reschedules the daily reminder.
  Future<void> _pickReminderTime(
    BuildContext context,
    NotificationViewModel model,
    TimeOfDay currentTime,
  ) async {
    final selected = await showTimePicker(
      context: context,
      initialTime: currentTime,
    );
    if (selected == null) return;
    await model.setDailyReminderTime(selected.hour, selected.minute);
  }
}
