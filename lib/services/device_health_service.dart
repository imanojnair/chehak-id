import 'package:flutter/services.dart';

class DeviceHealthSnapshot {
  final int batteryLevel;
  final bool isCharging;
  final double temperatureC;
  final int availableStorageBytes;
  final int totalStorageBytes;
  final double appMemoryMb;
  final int cpuCores;
  final double cpuLoadPercent;

  const DeviceHealthSnapshot({
    required this.batteryLevel,
    required this.isCharging,
    required this.temperatureC,
    required this.availableStorageBytes,
    required this.totalStorageBytes,
    required this.appMemoryMb,
    required this.cpuCores,
    required this.cpuLoadPercent,
  });

  bool get isOverheating => temperatureC >= 42.0;
  bool get isLowStorage => availableStorageBytes < 500 * 1024 * 1024;
}

class AudioInputDeviceInfo {
  final String id;
  final String name;
  final String type;

  const AudioInputDeviceInfo({
    required this.id,
    required this.name,
    required this.type,
  });
}

class DeviceHealthService {
  static const _channel = MethodChannel('com.chehak.chehak_app/device_health');

  Future<DeviceHealthSnapshot?> getDeviceHealth() async {
    try {
      final raw = await _channel.invokeMethod<Map<dynamic, dynamic>>(
        'getDeviceHealth',
      );
      if (raw == null) return null;
      return DeviceHealthSnapshot(
        batteryLevel: (raw['batteryLevel'] as num?)?.toInt() ?? -1,
        isCharging: raw['isCharging'] as bool? ?? false,
        temperatureC: (raw['temperatureC'] as num?)?.toDouble() ?? 0.0,
        availableStorageBytes:
            (raw['availableStorageBytes'] as num?)?.toInt() ?? 0,
        totalStorageBytes: (raw['totalStorageBytes'] as num?)?.toInt() ?? 0,
        appMemoryMb: (raw['appMemoryMb'] as num?)?.toDouble() ?? 0.0,
        cpuCores: (raw['cpuCores'] as num?)?.toInt() ?? 1,
        cpuLoadPercent: (raw['cpuLoadPercent'] as num?)?.toDouble() ?? 0.0,
      );
    } catch (_) {
      return null;
    }
  }

  Future<List<AudioInputDeviceInfo>> getAudioInputs() async {
    try {
      final raw = await _channel.invokeMethod<List<dynamic>>('getAudioInputs');
      if (raw == null) return const [];
      return raw
          .whereType<Map<dynamic, dynamic>>()
          .map(
            (m) => AudioInputDeviceInfo(
              id: m['id']?.toString() ?? '',
              name: m['name']?.toString() ?? 'Microphone',
              type: m['type']?.toString() ?? 'Input',
            ),
          )
          .toList();
    } catch (_) {
      return const [];
    }
  }
}
