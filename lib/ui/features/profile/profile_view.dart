import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../../data/notifications/notify_prefs.dart';
import '../../../data/notifications/punch_reminders.dart';
import '../../../domain/models/workforce.dart';
import '../../core/alpha_theme.dart';
import '../../core/view_refresh.dart';
import '../../core/format.dart';
import '../../core/session_scope.dart';
import '../../core/widgets/brand_logo.dart';
import '../../core/widgets/motion.dart';
import '../../core/widgets/sign_out_button.dart';
import '../leaves/leaves_view.dart';

bool get _phoneProfile {
  final platform = defaultTargetPlatform;
  return platform != TargetPlatform.macOS && platform != TargetPlatform.windows;
}

class ProfileView extends StatelessWidget {
  const ProfileView({super.key, required this.onSignOut});

  final VoidCallback onSignOut;

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.of(context);
    final employee = session.employee;
    final leads = session.careDepartmentNames;
    final role = leads.isEmpty ? employee.role : 'Team lead';
    final place = leads.isEmpty
        ? '${employee.team}  ·  ${employee.code}'
        : '${leads.join(', ')}  ·  ${employee.code}';
    return Column(
      children: [
        ColoredBox(
          color: AlphaColors.black,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 14),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 680),
                child: SizedBox(
                  width: double.infinity,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'SIGNED IN',
                        style: AlphaType.mark(
                          11,
                          color: AlphaColors.mist,
                          tracking: 2,
                        ),
                      ),
                      Text(
                        employee.name.trim().isEmpty ? 'You' : employee.name,
                        style: AlphaType.display(48),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 680),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    RiseIn(
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(20),
                        decoration: alphaPanel(bright: true),
                        child: Row(
                          children: [
                            const BrandLogo(size: 54),
                            const SizedBox(width: 16),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    employee.name,
                                    style: AlphaType.display(28),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    role,
                                    style: AlphaType.body(
                                      14,
                                      color: AlphaColors.mist,
                                    ),
                                  ),
                                  Text(
                                    place,
                                    style: AlphaType.body(
                                      12,
                                      color: AlphaColors.mute,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    RiseIn(
                      delay: const Duration(milliseconds: 60),
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(18),
                        decoration: alphaPanel(),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'THIS WEEK',
                                    style: AlphaType.body(
                                      11,
                                      color: AlphaColors.mute,
                                      tracking: 1.4,
                                    ),
                                  ),
                                  Text(
                                    formatHours(session.weekWorked),
                                    style: AlphaType.figures(32),
                                  ),
                                ],
                              ),
                            ),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'TODAY',
                                    style: AlphaType.body(
                                      11,
                                      color: AlphaColors.mute,
                                      tracking: 1.4,
                                    ),
                                  ),
                                  Text(
                                    formatHours(session.todayWorked),
                                    style: AlphaType.figures(32),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    RiseIn(
                      delay: const Duration(milliseconds: 80),
                      child: Material(
                        color: Colors.transparent,
                        child: InkWell(
                          onTap: () => openLeaves(context),
                          borderRadius: BorderRadius.circular(24),
                          child: Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(18),
                            decoration: alphaPanel(),
                            child: Row(
                              children: [
                                const Icon(
                                  Icons.event_available_outlined,
                                  color: AlphaColors.white,
                                ),
                                const SizedBox(width: 14),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'Leaves',
                                        style: AlphaType.body(
                                          16,
                                          weight: FontWeight.w800,
                                        ),
                                      ),
                                      Text(
                                        'Leave, work from home, unpaid, maternity',
                                        style: AlphaType.body(
                                          12,
                                          color: AlphaColors.mute,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const Icon(
                                  Icons.chevron_right,
                                  color: AlphaColors.mist,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (_phoneProfile && !session.isAdmin) ...[
                      const SizedBox(height: 14),
                      const RiseIn(
                        delay: Duration(milliseconds: 90),
                        child: _NotificationPrefs(),
                      ),
                    ],
                    const SizedBox(height: 14),
                    RiseIn(
                      delay: const Duration(milliseconds: 100),
                      child: Container(
                        decoration: alphaPanel(),
                        child: Column(
                          children: [
                            _InfoRow(label: 'Studio', value: employee.studio),
                            const _Hairline(),
                            _InfoRow(label: 'Email', value: employee.email),
                            const _Hairline(),
                            _InfoRow(label: 'Desk', value: employee.phone),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    RiseIn(
                      delay: const Duration(milliseconds: 140),
                      child: _ComingUp(tasks: session.upcoming),
                    ),
                    if (StudioSignOutButton.shown) ...[
                      const SizedBox(height: 14),
                      RiseIn(
                        delay: const Duration(milliseconds: 180),
                        child: StudioSignOutButton(onSignOut: onSignOut),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
        const _LoginDate(),
      ],
    );
  }
}

class _LoginDate extends StatefulWidget {
  const _LoginDate();

  @override
  State<_LoginDate> createState() => _LoginDateState();
}

class _LoginDateState extends State<_LoginDate> {
  late final Timer _ticker;

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _ticker.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Text(
        formatSlashDate(DateTime.now()),
        textAlign: TextAlign.center,
        style: AlphaType.figures(16, color: AlphaColors.mist),
      ),
    );
  }
}

class _NotificationPrefs extends StatefulWidget {
  const _NotificationPrefs();

  @override
  State<_NotificationPrefs> createState() => _NotificationPrefsState();
}

class _NotificationPrefsState extends State<_NotificationPrefs>
    with ReloadOnRefresh {
  bool _notifications = true;
  bool _messages = true;
  bool _ready = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  Future<void> reloadView() => _load();

  Future<void> _load() async {
    final notifications = await NotifyPrefs.notificationsOn();
    final messages = await NotifyPrefs.messagesOn();
    if (!mounted) return;
    setState(() {
      _notifications = notifications;
      _messages = messages;
      _ready = true;
    });
  }

  Future<void> _save({bool? notifications, bool? messages}) async {
    if (_saving) return;
    final previousNotifications = _notifications;
    final previousMessages = _messages;
    final nextNotifications = notifications ?? _notifications;
    final nextMessages = messages ?? _messages;
    setState(() {
      _notifications = nextNotifications;
      _messages = nextMessages;
      _saving = true;
    });
    final id = SessionScope.of(context).account?.employeeId ?? '';
    final saved = await NotifyPrefs.save(
      employeeId: id,
      notifications: nextNotifications,
      messages: nextMessages,
    );
    if (!mounted) return;
    setState(() => _saving = false);
    if (!saved) {
      setState(() {
        _notifications = previousNotifications;
        _messages = previousMessages;
      });
      await NotifyPrefs.save(
        employeeId: id,
        notifications: previousNotifications,
        messages: previousMessages,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AlphaColors.ink,
          content: Text(
            'Notification choices were not saved.',
            style: AlphaType.body(14),
          ),
        ),
      );
      return;
    }
    if (nextNotifications) {
      SessionScope.of(context).alignReminders();
    } else {
      await PunchReminders.clear();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(18, 16, 10, 8),
      decoration: alphaPanel(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Text(
              'NOTIFICATIONS',
              style: AlphaType.mark(11, color: AlphaColors.mist, tracking: 1.6),
            ),
          ),
          const SizedBox(height: 6),
          _ToggleRow(
            label: 'Notification',
            detail: 'Studio alerts, tasks, punch, and leave',
            value: _notifications,
            onChanged: !_ready || _saving
                ? null
                : (value) => _save(notifications: value),
          ),
          const _Hairline(),
          _ToggleRow(
            label: 'Message',
            detail: 'Chat message notifications on this phone',
            value: _messages,
            onChanged: !_ready || _saving
                ? null
                : (value) => _save(messages: value),
          ),
        ],
      ),
    );
  }
}

class _ToggleRow extends StatelessWidget {
  const _ToggleRow({
    required this.label,
    required this.detail,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final String detail;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(0, 8, 0, 8),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: AlphaType.body(16, weight: FontWeight.w800)),
                Text(
                  detail,
                  style: AlphaType.body(12, color: AlphaColors.mute),
                ),
              ],
            ),
          ),
          Switch(
            value: value,
            onChanged: onChanged,
            activeThumbColor: AlphaColors.black,
            activeTrackColor: AlphaColors.white,
            inactiveThumbColor: AlphaColors.mist,
            inactiveTrackColor: AlphaColors.line,
          ),
        ],
      ),
    );
  }
}

class _ComingUp extends StatelessWidget {
  const _ComingUp({required this.tasks});

  final List<WorkTask> tasks;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 8),
      decoration: alphaPanel(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'COMING UP',
            style: AlphaType.mark(11, color: AlphaColors.mist, tracking: 1.6),
          ),
          const SizedBox(height: 10),
          if (tasks.isEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(
                'Nothing open on your desk.',
                style: AlphaType.body(14, color: AlphaColors.mute),
              ),
            )
          else
            for (final task in tasks)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      task.title,
                      style: AlphaType.body(15, weight: FontWeight.w700),
                    ),
                    Text(
                      [
                        priorityLabel(task.priority),
                        if (task.project != null && task.project!.isNotEmpty)
                          task.project!,
                        task.timeLabel,
                      ].join('  ·  '),
                      style: AlphaType.body(12, color: AlphaColors.mute),
                    ),
                  ],
                ),
              ),
        ],
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 72,
            child: Text(
              label,
              style: AlphaType.body(13, color: AlphaColors.mute),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: AlphaType.body(14, weight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}

class _Hairline extends StatelessWidget {
  const _Hairline();

  @override
  Widget build(BuildContext context) {
    return const Divider(height: 1, thickness: 1, color: AlphaColors.line);
  }
}
