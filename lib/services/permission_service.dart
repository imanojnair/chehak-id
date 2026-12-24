import 'dart:async';

import 'package:permission_handler/permission_handler.dart';

/// Snapshot of the permissions requested when the app launches.
class LaunchPermissionResult {
  final PermissionStatus microphone;
  final PermissionStatus location;
  final PermissionStatus notifications;
  final PermissionStatus batteryOptimization;

  const LaunchPermissionResult({
    required this.microphone,
    required this.location,
    required this.notifications,
    required this.batteryOptimization,
  });

  bool get microphoneGranted => _isGranted(microphone);
  bool get locationGranted => _isGranted(location);
  bool get notificationsGranted =>
      notifications.isGranted ||
      notifications.isLimited ||
      notifications.isProvisional;
  bool get batteryOptimizationIgnored => batteryOptimization.isGranted;

  static bool _isGranted(PermissionStatus status) =>
      status.isGranted || status.isLimited;
}

class _PermissionOutcome {
  final PermissionStatus status;
  final bool prompted;

  const _PermissionOutcome(this.status, this.prompted);
}

/// Centralizes runtime permission handling so the app asks for every
/// permission it needs up front at launch instead of staggering prompts
/// through later session flows.
class PermissionService {
  PermissionService._();

  static final PermissionService instance = PermissionService._();

  // Give the OS a moment to finish dismissing one permission dialog/activity
  // before presenting the next one; back-to-back requests can otherwise be
  // dropped by some Android versions.
  static const Duration _betweenPrompts = Duration(milliseconds: 350);

  Future<LaunchPermissionResult>? _launchRequest;
  LaunchPermissionResult? _launchResult;

  LaunchPermissionResult? get launchResult => _launchResult;
  bool get hasRequestedLaunchPermissions => _launchRequest != null;

  Future<LaunchPermissionResult> requestOnLaunch() {
    return _launchRequest ??= _requestLaunchPermissions();
  }

  Future<LaunchPermissionResult> _requestLaunchPermissions() async {
    final microphone = await _requestIfDenied(Permission.microphone);
    if (microphone.prompted) await _settleBetweenPrompts();

    final location = await _requestIfDenied(Permission.locationWhenInUse);
    if (location.prompted) await _settleBetweenPrompts();

    final notifications = await _requestIfDenied(Permission.notification);
    if (notifications.prompted) await _settleBetweenPrompts();

    final batteryOptimization = await _requestIfDenied(
      Permission.ignoreBatteryOptimizations,
    );

    final result = LaunchPermissionResult(
      microphone: microphone.status,
      location: location.status,
      notifications: notifications.status,
      batteryOptimization: batteryOptimization.status,
    );
    _launchResult = result;
    return result;
  }

  Future<_PermissionOutcome> _requestIfDenied(Permission permission) async {
    try {
      final status = await permission.status;
      if (!status.isDenied) {
        return _PermissionOutcome(status, false);
      }
      final result = await permission.request();
      return _PermissionOutcome(result, true);
    } catch (_) {
      // Unsupported on non-Android platforms or headless tests.
      return const _PermissionOutcome(PermissionStatus.denied, false);
    }
  }

  Future<void> _settleBetweenPrompts() =>
      Future<void>.delayed(_betweenPrompts);

  /// Returns the current permission status, only prompting if the launch
  /// permission pass has not already run in this process.
  Future<PermissionStatus> ensurePermission(Permission permission) async {
    try {
      final current = await permission.status;
      if (!current.isDenied) return current;
      if (_launchRequest != null) return current;
      return await permission.request();
    } catch (_) {
      return PermissionStatus.denied;
    }
  }

  Future<PermissionStatus> ensureMicrophone() =>
      ensurePermission(Permission.microphone);

  Future<PermissionStatus> ensureNotification() =>
      ensurePermission(Permission.notification);
}
