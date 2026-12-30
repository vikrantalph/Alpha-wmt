import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_quill/flutter_quill.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'app_const.dart';
import 'data/firestore/app_const_directory.dart';
import 'data/firestore/leave_directory.dart';
import 'data/notifications/agency_push.dart';
import 'data/notifications/device_activity.dart';
import 'ui/core/alpha_theme.dart';
import 'ui/core/view_refresh.dart';
import 'ui/core/widgets/connection_banner.dart';
import 'ui/core/session_scope.dart';
import 'ui/features/shell/app_shell.dart';
import 'ui/features/splash/department_view.dart';
import 'ui/features/splash/employee_id_view.dart';
import 'ui/features/splash/force_update_view.dart';
import 'ui/features/splash/splash_view.dart';
import 'ui/features/splash/welcome_view.dart';
import 'ui/session/session_controller.dart';

class AlphaWorkforceApp extends StatefulWidget {
  const AlphaWorkforceApp({super.key});

  @override
  State<AlphaWorkforceApp> createState() => _AlphaWorkforceAppState();
}

class _AlphaWorkforceAppState extends State<AlphaWorkforceApp>
    with WidgetsBindingObserver {
  final SessionController _session = SessionController();
  bool _splashDone = false;
  bool _restoreDone = false;
  bool _configReady = false;
  bool _identified = false;
  bool _welcomed = false;
  int _epoch = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _session.addListener(_lockIfUpdate);
    ViewRefresh.bindApp(_refreshApp);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      AgencyPush.askPermission();
    });
    () async {
      await AppConstDirectory.ensure();
      final found = await _session.restore();
      if (found) {
        // A saved login skips the sign-in screen. Upload the current FCM
        // token again so this open is registered the same way as a login.
        unawaited(AgencyPush.publishWhenReady());
        final requests = await LeaveDirectory.everyone();
        if (requests != null) {
          await LeaveDirectory.syncBalances(requests);
        }
      }
      if (!mounted) return;
      setState(() {
        _configReady = true;
        _restoreDone = true;
        _identified = found;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _session.alignReminders();
        _session.bindStudioListeners();
      });
    }();
  }

  Future<void> _refreshApp() async {
    await AppConstDirectory.ensure();
    if (_session.account != null) {
      await _session.syncPunchState();
      await _session.reloadTasks();
      await _session.refreshActivityUnread();
    }
    if (mounted) setState(() {});
  }

  bool get _updateRequired {
    // Wait for the studio config. The cold-start placeholder is not a
    // required software version.
    if (!_configReady) return false;
    final desktop =
        defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.macOS;
    if (desktop && AppConst.softwareVersion.trim().isNotEmpty) {
      return AppConst.needsSoftwareUpdate;
    }
    return AppConst.needsUpdate;
  }

  void _lockIfUpdate() {
    if (!mounted || !_updateRequired) return;
    setState(() {});
  }

  @override
  void dispose() {
    ViewRefresh.unbindApp();
    _session.removeListener(_lockIfUpdate);
    WidgetsBinding.instance.removeObserver(this);
    _session.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    DeviceActivity.setLifecycle(state);
    if (state != AppLifecycleState.resumed) return;
    AppConstDirectory.ensure().then((_) {
      if (!mounted) return;
      setState(() {});
      _session.alignReminders();
      _session.bindAdminAlerts();
      AgencyPush.askPermission();
      AgencyPush.publishWhenReady();
    });
  }

  @override
  Widget build(BuildContext context) {
    return SessionScope(
      controller: _session,
      child: MaterialApp(
        title: 'The Alpha Agency',
        debugShowCheckedModeBanner: false,
        theme: buildAlphaTheme(),
        localizationsDelegates: const [FlutterQuillLocalizations.delegate],
        scrollBehavior: const _QuietScroll(),
        builder: (context, child) {
          final media = MediaQuery.of(context);
          return MediaQuery(
            data: media.copyWith(
              textScaler: media.textScaler.clamp(
                minScaleFactor: 0.9,
                maxScaleFactor: 1.2,
              ),
            ),
            child: RefreshShortcuts(
              child: ConnectionBanner(
                child: _updateRequired
                    ? const ForceUpdateView()
                    : child ?? const SizedBox.shrink(),
              ),
            ),
          );
        },
        home: AnimatedSwitcher(
          duration: AlphaMotion.fade,
          child: !_splashDone || !_restoreDone
              ? SplashView(
                  key: ValueKey('splash-$_epoch'),
                  onFinished: () => setState(() => _splashDone = true),
                )
              : !_identified
              ? EmployeeIdView(
                  key: const ValueKey('employee-id'),
                  initialId: _session.savedEmployeeId,
                  onSubmit: (code) async {
                    final message = await _session.signIn(code);
                    if (message == null && mounted) {
                      setState(() {
                        _identified = true;
                        _welcomed = false;
                      });
                    }
                    return message;
                  },
                )
              : !_welcomed
              ? WelcomeView(
                  key: const ValueKey('welcome'),
                  firstName: _session.account?.firstName ?? '',
                  lastName: _session.account?.lastName ?? '',
                  onFinished: () => setState(() => _welcomed = true),
                )
              : _session.needsDepartment
              ? DepartmentView(
                  key: const ValueKey('department'),
                  onChosen: () => setState(() {}),
                )
              : AppShell(
                  key: const ValueKey('studio'),
                  onSignOut: () {
                    _session.signOut();
                    setState(() {
                      _splashDone = false;
                      _identified = false;
                      _welcomed = false;
                      _epoch += 1;
                    });
                  },
                ),
        ),
      ),
    );
  }
}

class _QuietScroll extends MaterialScrollBehavior {
  const _QuietScroll();

  @override
  Widget buildOverscrollIndicator(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) {
    return child;
  }
}

void prepareSystemChrome() {
  SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle.light);
}
