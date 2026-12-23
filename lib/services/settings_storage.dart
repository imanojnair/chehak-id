import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/models/app_settings.dart';
import '../core/models/schedule_config.dart';
import '../core/models/webdav_config.dart';
import 'app_log_service.dart';

class SettingsStorage {
  static const _secureStorage = FlutterSecureStorage();
  static const _kModelId = 'selected_model_id';
  static const _kWindowDuration = 'window_duration_sec';
  static const _kConfidence = 'confidence_threshold';
  static const _kSensitivityBias = 'sensitivity_bias';
  static const _kInferenceRate = 'inference_rate_hz';
  static const _kGeoEnabled = 'geo_filter_enabled';
  static const _kLocationFilterMode = 'location_filter_mode';
  static const _kExcludeNonAvian = 'exclude_non_avian';
  static const _kExcludedCategories = 'excluded_categories';
  static const _kExcludedSpecies = 'excluded_species';
  static const _kOverlap = 'analysis_overlap';

  static const _kAudioSource = 'audio_source';
  static const _kPreferredDeviceId = 'preferred_input_device_id';
  static const _kPreferredDeviceLabel = 'preferred_input_device_label';
  static const _kRecordingMode = 'recording_mode';
  static const _kRecordingFormat = 'recording_format';
  static const _kClipDuration = 'clip_duration_sec';
  static const _kPreBuffer = 'pre_buffer_sec';
  static const _kPostBuffer = 'post_buffer_sec';
  static const _kShowSpectrogram = 'show_spectrogram';
  static const _kThemeMode = 'theme_mode';
  static const _kAppLanguage = 'app_language';

  static const _kSiteName = 'site_name';
  static const _kDefaultObserver = 'default_observer';
  static const _kLat = 'latitude';
  static const _kLon = 'longitude';
  static const _kGpsAcc = 'gps_accuracy_m';
  static const _kUseGps = 'use_gps_location';
  static const _kWeekOverride = 'week_override';
  static const _kWeatherEnabled = 'weather_enabled';
  static const _kUseMetric = 'use_metric_units';

  static const _kRetentionDays = 'retention_days';
  static const _kDeletionPolicy = 'deletion_policy';

  static const _kNotifySpecies = 'notify_new_species';
  static const _kNotifyMonitorFail = 'notify_monitoring_fail';
  static const _kNotifyUploadFail = 'notify_upload_fail';
  static const _kNotifyStorage = 'notify_storage_warning';
  static const _kNotifyOverheat = 'notify_overheating';
  static const _kNotifyLowBattery = 'notify_low_battery';

  static const _kLastIdAt = 'last_identified_at';
  static const _kLastIdSpecies = 'last_identified_species';

  // Schedule config keys
  static const _kSchedName = 'sched_session_name';
  static const _kSchedObserver = 'sched_observer_name';
  static const _kSchedType = 'sched_type';
  static const _kSchedCycleSec = 'sched_cycle_sec';
  static const _kSchedRestSec = 'sched_rest_sec';
  static const _kSchedStartSolar = 'sched_start_solar';
  static const _kSchedStartOffset = 'sched_start_offset_min';
  static const _kSchedEndSolar = 'sched_end_solar';
  static const _kSchedEndOffset = 'sched_end_offset_min';
  static const _kSchedFixedStart = 'sched_fixed_start';
  static const _kSchedFixedEnd = 'sched_fixed_end';
  static const _kSchedAutoUpload = 'sched_auto_upload';
  static const _kSchedLastRun = 'sched_last_run';
  static const _kSchedLastStatus = 'sched_last_status';

  // WebDAV keys
  static const _kDavEnabled = 'dav_enabled';
  static const _kDavUrl = 'dav_url';
  static const _kDavFolder = 'dav_folder';
  static const _kDavUser = 'dav_user';
  static const _kDavPass = 'dav_pass';
  static const _kDavWifiOnly = 'dav_wifi_only';
  static const _kDavUploadAudio = 'dav_upload_audio';
  static const _kDavUploadMeta = 'dav_upload_meta';
  static const _kDavUploadJson = 'dav_upload_json';
  static const _kDavUploadRaven = 'dav_upload_raven';
  static const _kDavZipBundle = 'dav_zip_bundle';
  static const _kDavMaxRetries = 'dav_max_retries';
  static const _kDavRetryDelay = 'dav_retry_delay_sec';
  static const _kDavLastSuccessAt = 'dav_last_success_at';
  static const _kDavLastSuccessMsg = 'dav_last_success_msg';

  static Future<AppSettings> loadAppSettings() async {
    final prefs = await SharedPreferences.getInstance();

    final themeStr = prefs.getString(_kThemeMode) ?? 'light';
    final themeMode = themeStr == ThemeMode.dark.name
        ? ThemeMode.dark
        : ThemeMode.light;

    final langStr = prefs.getString(_kAppLanguage) ?? 'system';
    final appLanguage = AppLanguageOption.values.firstWhere(
      (l) => l.name == langStr,
      orElse: () => AppLanguageOption.system,
    );

    final audioSourceStr = prefs.getString(_kAudioSource) ?? 'unprocessed';
    final audioSource = AudioSourceOption.values.firstWhere(
      (a) => a.name == audioSourceStr,
      orElse: () => AudioSourceOption.unprocessed,
    );

    final recModeStr = prefs.getString(_kRecordingMode) ?? 'clipsOnly';
    final recordingMode = RecordingModeOption.values.firstWhere(
      (r) => r.name == recModeStr,
      orElse: () => RecordingModeOption.clipsOnly,
    );

    final recFormatStr = prefs.getString(_kRecordingFormat) ?? 'flac';
    final recordingFormat = RecordingFormatOption.values.firstWhere(
      (f) => f.name == recFormatStr,
      orElse: () => RecordingFormatOption.flac,
    );

    final delPolicyStr = prefs.getString(_kDeletionPolicy) ?? 'keepAll';
    final deletionPolicy = LocalDeletionPolicy.values.firstWhere(
      (d) => d.name == delPolicyStr,
      orElse: () => LocalDeletionPolicy.keepAll,
    );

    final lastIdMs = prefs.getInt(_kLastIdAt);
    final savedCats = prefs.getStringList(_kExcludedCategories);
    final Set<ExclusionCategory> excludedCategories;
    if (savedCats != null) {
      excludedCategories = savedCats
          .map(
            (name) => ExclusionCategory.values
                .where((c) => c.name == name)
                .firstOrNull,
          )
          .whereType<ExclusionCategory>()
          .toSet();
    } else {
      final legacyExcludeNonAvian = prefs.getBool(_kExcludeNonAvian) ?? true;
      excludedCategories = legacyExcludeNonAvian
          ? defaultExcludedCategories
          : const <ExclusionCategory>{};
    }

    final savedLocModeStr = prefs.getString(_kLocationFilterMode);
    final legacyGeoEnabled = prefs.getBool(_kGeoEnabled);
    final LocationFilterMode locationFilterMode;
    if (savedLocModeStr != null) {
      locationFilterMode = LocationFilterMode.values.firstWhere(
        (m) => m.name == savedLocModeStr,
        orElse: () => LocationFilterMode.adaptive,
      );
    } else if (legacyGeoEnabled == false) {
      locationFilterMode = LocationFilterMode.off;
    } else {
      locationFilterMode = LocationFilterMode.adaptive;
    }

    return AppSettings(
      selectedModelId:
          prefs.getString(_kModelId) ?? 'birdnet_v3_0_1_global_12k_pruned_fp16',
      windowDurationSeconds: (prefs.getDouble(_kWindowDuration) ?? 3.0).clamp(
        1.0,
        6.0,
      ),
      confidenceThreshold: prefs.getDouble(_kConfidence) ?? 0.50,
      sensitivity: (prefs.getDouble(_kSensitivityBias) ?? 0.0).clamp(-2.0, 2.0),
      inferenceRateHz: (prefs.getDouble(_kInferenceRate) ?? 0.33).clamp(
        0.33,
        4.0,
      ),
      locationFilterMode: locationFilterMode,
      excludedCategories: excludedCategories,
      excludedSpecies: prefs.getStringList(_kExcludedSpecies) ?? const [],
      analysisOverlapSeconds: prefs.getDouble(_kOverlap) ?? 0.0,
      audioSource: audioSource,
      preferredInputDeviceId: prefs.getString(_kPreferredDeviceId),
      preferredInputDeviceLabel:
          prefs.getString(_kPreferredDeviceLabel) ?? 'Default Microphone',
      recordingMode: recordingMode,
      recordingFormat: recordingFormat,
      clipDurationSeconds: prefs.getInt(_kClipDuration) ?? 3,
      preDetectionBufferSeconds: prefs.getInt(_kPreBuffer) ?? 1,
      postDetectionBufferSeconds: prefs.getInt(_kPostBuffer) ?? 1,
      showSpectrogram: prefs.getBool(_kShowSpectrogram) ?? true,
      themeMode: themeMode,
      appLanguage: appLanguage,
      siteName: prefs.getString(_kSiteName) ?? 'Field Site',
      defaultObserver: prefs.getString(_kDefaultObserver) ?? 'Field Observer',
      latitude: prefs.getDouble(_kLat),
      longitude: prefs.getDouble(_kLon),
      gpsAccuracyMeters: prefs.getDouble(_kGpsAcc),
      useGpsLocation: prefs.getBool(_kUseGps) ?? true,
      weekOverride: prefs.getInt(_kWeekOverride),
      weatherEnabled: prefs.getBool(_kWeatherEnabled) ?? true,
      useMetricUnits: prefs.getBool(_kUseMetric) ?? true,
      retentionDays: prefs.getInt(_kRetentionDays) ?? 30,
      deletionPolicy: deletionPolicy,
      notifyNewSpecies: prefs.getBool(_kNotifySpecies) ?? false,
      notifyMonitoringFailure: prefs.getBool(_kNotifyMonitorFail) ?? true,
      notifyUploadFailure: prefs.getBool(_kNotifyUploadFail) ?? false,
      notifyStorageWarning: prefs.getBool(_kNotifyStorage) ?? true,
      notifyOverheating: prefs.getBool(_kNotifyOverheat) ?? true,
      notifyLowBattery: prefs.getBool(_kNotifyLowBattery) ?? true,
      lastIdentificationAt: lastIdMs == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(lastIdMs),
      lastIdentifiedSpecies: prefs.getString(_kLastIdSpecies),
    );
  }

  static Future<void> saveAppSettings(AppSettings s) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kModelId, s.selectedModelId);
    await prefs.setDouble(_kWindowDuration, s.windowDurationSeconds);
    await prefs.setDouble(_kConfidence, s.confidenceThreshold);
    await prefs.setDouble(_kSensitivityBias, s.sensitivity);
    await prefs.setDouble(_kInferenceRate, s.inferenceRateHz);
    await prefs.setString(_kLocationFilterMode, s.locationFilterMode.name);
    await prefs.setBool(_kGeoEnabled, s.geoFilterEnabled);
    await prefs.setBool(_kExcludeNonAvian, s.excludeNonAvianClasses);
    await prefs.setStringList(
      _kExcludedCategories,
      s.excludedCategories.map((c) => c.name).toList(),
    );
    await prefs.setStringList(_kExcludedSpecies, s.excludedSpecies);
    await prefs.setDouble(_kOverlap, s.analysisOverlapSeconds);

    await prefs.setString(_kAudioSource, s.audioSource.name);
    if (s.preferredInputDeviceId != null) {
      await prefs.setString(_kPreferredDeviceId, s.preferredInputDeviceId!);
    } else {
      await prefs.remove(_kPreferredDeviceId);
    }
    await prefs.setString(_kPreferredDeviceLabel, s.preferredInputDeviceLabel);
    await prefs.setString(_kRecordingMode, s.recordingMode.name);
    await prefs.setString(_kRecordingFormat, s.recordingFormat.name);
    await prefs.setInt(_kClipDuration, s.clipDurationSeconds);
    await prefs.setInt(_kPreBuffer, s.preDetectionBufferSeconds);
    await prefs.setInt(_kPostBuffer, s.postDetectionBufferSeconds);
    await prefs.setBool(_kShowSpectrogram, s.showSpectrogram);
    await prefs.setString(_kThemeMode, s.themeMode.name);
    await prefs.setString(_kAppLanguage, s.appLanguage.name);

    await prefs.setString(_kSiteName, s.siteName);
    await prefs.setString(_kDefaultObserver, s.defaultObserver);
    if (s.latitude != null && s.longitude != null) {
      await prefs.setDouble(_kLat, s.latitude!);
      await prefs.setDouble(_kLon, s.longitude!);
    } else {
      await prefs.remove(_kLat);
      await prefs.remove(_kLon);
    }
    if (s.gpsAccuracyMeters != null) {
      await prefs.setDouble(_kGpsAcc, s.gpsAccuracyMeters!);
    } else {
      await prefs.remove(_kGpsAcc);
    }
    await prefs.setBool(_kUseGps, s.useGpsLocation);
    if (s.weekOverride != null) {
      await prefs.setInt(_kWeekOverride, s.weekOverride!);
    } else {
      await prefs.remove(_kWeekOverride);
    }
    await prefs.setBool(_kWeatherEnabled, s.weatherEnabled);
    await prefs.setBool(_kUseMetric, s.useMetricUnits);

    await prefs.setInt(_kRetentionDays, s.retentionDays);
    await prefs.setString(_kDeletionPolicy, s.deletionPolicy.name);

    await prefs.setBool(_kNotifySpecies, s.notifyNewSpecies);
    await prefs.setBool(_kNotifyMonitorFail, s.notifyMonitoringFailure);
    await prefs.setBool(_kNotifyUploadFail, s.notifyUploadFailure);
    await prefs.setBool(_kNotifyStorage, s.notifyStorageWarning);
    await prefs.setBool(_kNotifyOverheat, s.notifyOverheating);
    await prefs.setBool(_kNotifyLowBattery, s.notifyLowBattery);
  }

  static Future<ScheduleConfig> loadScheduleConfig() async {
    final prefs = await SharedPreferences.getInstance();
    final lastRunMs = prefs.getInt(_kSchedLastRun);
    final fixedStartMs = prefs.getInt(_kSchedFixedStart);
    final fixedEndMs = prefs.getInt(_kSchedFixedEnd);

    final typeStr = prefs.getString(_kSchedType) ?? 'untilStopped';
    final schedType = ScheduleType.values.firstWhere(
      (t) => t.name == typeStr,
      orElse: () => ScheduleType.untilStopped,
    );

    final startSolarStr = prefs.getString(_kSchedStartSolar) ?? 'sunrise';
    final endSolarStr = prefs.getString(_kSchedEndSolar) ?? 'sunset';

    return ScheduleConfig(
      sessionName: prefs.getString(_kSchedName) ?? 'Scheduled Monitoring',
      observerName:
          prefs.getString(_kSchedObserver) ??
          prefs.getString(_kDefaultObserver) ??
          'Field Observer',
      scheduleType: schedType,
      cycleDurationSeconds: prefs.getInt(_kSchedCycleSec) ?? 300,
      restDurationSeconds: prefs.getInt(_kSchedRestSec) ?? 300,
      startSolarEvent: SolarEvent.values.firstWhere(
        (e) => e.name == startSolarStr,
        orElse: () => SolarEvent.sunrise,
      ),
      startOffsetMinutes: prefs.getInt(_kSchedStartOffset) ?? -30,
      endSolarEvent: SolarEvent.values.firstWhere(
        (e) => e.name == endSolarStr,
        orElse: () => SolarEvent.sunset,
      ),
      endOffsetMinutes: prefs.getInt(_kSchedEndOffset) ?? 30,
      fixedStart: fixedStartMs == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(fixedStartMs),
      fixedEnd: fixedEndMs == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(fixedEndMs),
      autoUploadWebdav: prefs.getBool(_kSchedAutoUpload) ?? true,
      lastRunAt: lastRunMs == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(lastRunMs),
      lastStatus: prefs.getString(_kSchedLastStatus),
    );
  }

  static Future<void> saveScheduleConfig(ScheduleConfig c) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kSchedName, c.sessionName);
    await prefs.setString(_kSchedObserver, c.observerName);
    await prefs.setString(_kSchedType, c.scheduleType.name);
    await prefs.setInt(_kSchedCycleSec, c.cycleDurationSeconds);
    await prefs.setInt(_kSchedRestSec, c.restDurationSeconds);
    await prefs.setString(_kSchedStartSolar, c.startSolarEvent.name);
    await prefs.setInt(_kSchedStartOffset, c.startOffsetMinutes);
    await prefs.setString(_kSchedEndSolar, c.endSolarEvent.name);
    await prefs.setInt(_kSchedEndOffset, c.endOffsetMinutes);
    if (c.fixedStart != null) {
      await prefs.setInt(
        _kSchedFixedStart,
        c.fixedStart!.millisecondsSinceEpoch,
      );
    } else {
      await prefs.remove(_kSchedFixedStart);
    }
    if (c.fixedEnd != null) {
      await prefs.setInt(_kSchedFixedEnd, c.fixedEnd!.millisecondsSinceEpoch);
    } else {
      await prefs.remove(_kSchedFixedEnd);
    }
    await prefs.setBool(_kSchedAutoUpload, c.autoUploadWebdav);
    if (c.lastRunAt != null) {
      await prefs.setInt(_kSchedLastRun, c.lastRunAt!.millisecondsSinceEpoch);
    }
    if (c.lastStatus != null) {
      await prefs.setString(_kSchedLastStatus, c.lastStatus!);
    }
  }

  static Future<String> _readSecurePassword(SharedPreferences prefs) async {
    try {
      final secure = await _secureStorage.read(key: _kDavPass);
      if (secure != null && secure.isNotEmpty) {
        if (prefs.containsKey(_kDavPass)) {
          await prefs.remove(_kDavPass);
        }
        return secure;
      }
      final legacy = prefs.getString(_kDavPass) ?? '';
      if (legacy.isNotEmpty) {
        await _secureStorage.write(key: _kDavPass, value: legacy);
        await prefs.remove(_kDavPass);
        AppLogService.instance.info(
          'Security',
          'Migrated WebDAV password to encrypted storage.',
        );
      }
      return legacy;
    } catch (e) {
      AppLogService.instance.warn(
        'Security',
        'Secure storage unavailable; using fallback read ($e).',
      );
      return prefs.getString(_kDavPass) ?? '';
    }
  }

  static Future<void> _writeSecurePassword(
    SharedPreferences prefs,
    String password,
  ) async {
    try {
      if (password.isEmpty) {
        await _secureStorage.delete(key: _kDavPass);
      } else {
        await _secureStorage.write(key: _kDavPass, value: password);
      }
      await prefs.remove(_kDavPass);
    } catch (e) {
      AppLogService.instance.warn(
        'Security',
        'Secure storage unavailable; password write skipped ($e).',
      );
    }
  }

  static Future<WebDavConfig> loadWebDavConfig() async {
    final prefs = await SharedPreferences.getInstance();
    final lastOkMs = prefs.getInt(_kDavLastSuccessAt);
    final password = await _readSecurePassword(prefs);
    return WebDavConfig(
      enabled: prefs.getBool(_kDavEnabled) ?? false,
      serverUrl: prefs.getString(_kDavUrl) ?? '',
      remoteFolder:
          prefs.getString(_kDavFolder) ?? WebDavConfig.defaultRemoteFolder,
      username: prefs.getString(_kDavUser) ?? '',
      password: password,
      wifiOnly: prefs.getBool(_kDavWifiOnly) ?? true,
      uploadAudio: prefs.getBool(_kDavUploadAudio) ?? true,
      uploadJson:
          prefs.getBool(_kDavUploadJson) ??
          prefs.getBool(_kDavUploadMeta) ??
          true,
      uploadRavenSelections:
          prefs.getBool(_kDavUploadRaven) ??
          prefs.getBool(_kDavUploadMeta) ??
          true,
      packageAsChehakZip: prefs.getBool(_kDavZipBundle) ?? true,
      maxRetries: prefs.getInt(_kDavMaxRetries) ?? 3,
      retryDelaySeconds: prefs.getInt(_kDavRetryDelay) ?? 30,
      lastSuccessAt: lastOkMs == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(lastOkMs),
      lastSuccessMessage: prefs.getString(_kDavLastSuccessMsg),
    );
  }

  static Future<void> saveWebDavConfig(WebDavConfig c) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kDavEnabled, c.enabled);
    await prefs.setString(_kDavUrl, c.serverUrl);
    await prefs.setString(_kDavFolder, c.remoteFolder);
    await prefs.setString(_kDavUser, c.username);
    await _writeSecurePassword(prefs, c.password);
    await prefs.setBool(_kDavWifiOnly, c.wifiOnly);
    await prefs.setBool(_kDavUploadAudio, c.uploadAudio);
    await prefs.setBool(_kDavUploadJson, c.uploadJson);
    await prefs.setBool(_kDavUploadRaven, c.uploadRavenSelections);
    await prefs.setBool(_kDavUploadMeta, c.uploadMetadata);
    await prefs.setBool(_kDavZipBundle, c.packageAsChehakZip);
    await prefs.setInt(_kDavMaxRetries, c.maxRetries);
    await prefs.setInt(_kDavRetryDelay, c.retryDelaySeconds);
    if (c.lastSuccessAt != null) {
      await prefs.setInt(
        _kDavLastSuccessAt,
        c.lastSuccessAt!.millisecondsSinceEpoch,
      );
    }
    if (c.lastSuccessMessage != null) {
      await prefs.setString(_kDavLastSuccessMsg, c.lastSuccessMessage!);
    }
  }
}
