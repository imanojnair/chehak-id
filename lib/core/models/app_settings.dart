import 'package:material_ui/material_ui.dart';

enum AudioSourceOption { unprocessed, mic, camcorder, voiceRecognition }

enum RecordingModeOption { fullAndClips, clipsOnly, metadataOnly }

enum RecordingFormatOption {
  wav('WAV', '.wav', 'audio/wav'),
  flac('FLAC', '.flac', 'audio/flac');

  final String label;
  final String fileExtension;
  final String mimeType;
  const RecordingFormatOption(this.label, this.fileExtension, this.mimeType);
}

enum AppLanguageOption {
  system('System', null),
  english('English', 'en'),
  hindi('Hindi', 'hi'),
  spanish('Spanish', 'es'),
  french('French', 'fr'),
  german('German', 'de');

  final String label;
  final String? languageCode;
  const AppLanguageOption(this.label, this.languageCode);

  Locale? get locale => languageCode == null ? null : Locale(languageCode!);
}

enum LocalDeletionPolicy { keepAll, deleteAfterUpload, autoPruneExpired }

enum LocationFilterMode {
  off('Off'),
  adaptive('Adaptive location filter'),
  locationFilter('Location filter'),
  locationWeighting('Location weighting');

  final String label;
  const LocationFilterMode(this.label);
}

enum ExclusionCategory {
  birds('Birds'),
  mammals('Mammals'),
  amphibians('Amphibians'),
  insects('Insects'),
  nonAnimal('Non-animal sounds');

  final String label;
  const ExclusionCategory(this.label);
}

const Set<ExclusionCategory> defaultExcludedCategories = {
  ExclusionCategory.mammals,
  ExclusionCategory.amphibians,
  ExclusionCategory.insects,
  ExclusionCategory.nonAnimal,
};

class AppSettings {
  // 1. Detection Configuration
  final String selectedModelId;
  final double windowDurationSeconds;
  final double confidenceThreshold;
  final double sensitivity;
  final double inferenceRateHz;
  final LocationFilterMode locationFilterMode;
  final double geoWeight;
  final Set<ExclusionCategory> excludedCategories;
  final List<String> excludedSpecies;
  final double analysisOverlapSeconds;

  // 2. Audio & Recording
  final AudioSourceOption audioSource;
  final String? preferredInputDeviceId;
  final String preferredInputDeviceLabel;
  final RecordingModeOption recordingMode;
  final RecordingFormatOption recordingFormat;
  final int clipDurationSeconds;
  final int preDetectionBufferSeconds;
  final int postDetectionBufferSeconds;
  final bool showSpectrogram;
  final ThemeMode themeMode;
  final AppLanguageOption appLanguage;

  // 3. Location & Weather
  final String siteName;
  final String defaultObserver;
  final double? latitude;
  final double? longitude;
  final double? gpsAccuracyMeters;
  final bool useGpsLocation;
  final int? weekOverride;
  final bool weatherEnabled;
  final bool useMetricUnits;

  // 4. Storage & Data Retention
  final int retentionDays; // 0 = forever
  final LocalDeletionPolicy deletionPolicy;

  // 5. Notifications
  final bool notifyNewSpecies;
  final bool notifyMonitoringFailure;
  final bool notifyUploadFailure;
  final bool notifyStorageWarning;
  final bool notifyOverheating;

  // 6. Health telemetry snapshot
  final DateTime? lastIdentificationAt;
  final String? lastIdentifiedSpecies;

  const AppSettings({
    this.selectedModelId = 'birdnet_v3_0_1_global_12k_pruned_fp16',
    this.windowDurationSeconds = 3.0,
    this.confidenceThreshold = 0.25,
    this.sensitivity = 0.0,
    this.inferenceRateHz = 0.5,
    this.locationFilterMode = LocationFilterMode.adaptive,
    this.geoWeight = 0.70,
    this.excludedCategories = defaultExcludedCategories,
    this.excludedSpecies = const [],
    this.analysisOverlapSeconds = 0.0,
    this.audioSource = AudioSourceOption.mic,
    this.preferredInputDeviceId,
    this.preferredInputDeviceLabel = 'Default Microphone',
    this.recordingMode = RecordingModeOption.fullAndClips,
    this.recordingFormat = RecordingFormatOption.wav,
    this.clipDurationSeconds = 5,
    this.preDetectionBufferSeconds = 1,
    this.postDetectionBufferSeconds = 1,
    this.showSpectrogram = true,
    this.themeMode = ThemeMode.light,
    this.appLanguage = AppLanguageOption.system,
    this.siteName = 'Field Site',
    this.defaultObserver = 'Field Observer',
    this.latitude,
    this.longitude,
    this.gpsAccuracyMeters,
    this.useGpsLocation = true,
    this.weekOverride,
    this.weatherEnabled = true,
    this.useMetricUnits = true,
    this.retentionDays = 90,
    this.deletionPolicy = LocalDeletionPolicy.keepAll,
    this.notifyNewSpecies = true,
    this.notifyMonitoringFailure = true,
    this.notifyUploadFailure = true,
    this.notifyStorageWarning = true,
    this.notifyOverheating = true,
    this.lastIdentificationAt,
    this.lastIdentifiedSpecies,
  });

  int get clipContextSeconds => preDetectionBufferSeconds.clamp(0, 5);

  bool get geoFilterEnabled => locationFilterMode != LocationFilterMode.off;

  bool get saveAudioClips => recordingMode != RecordingModeOption.metadataOnly;

  bool get excludeNonAvianClasses =>
      excludedCategories.contains(ExclusionCategory.mammals) ||
      excludedCategories.contains(ExclusionCategory.amphibians) ||
      excludedCategories.contains(ExclusionCategory.insects) ||
      excludedCategories.contains(ExclusionCategory.nonAnimal);

  AppSettings copyWith({
    String? selectedModelId,
    double? windowDurationSeconds,
    double? confidenceThreshold,
    double? sensitivity,
    double? inferenceRateHz,
    LocationFilterMode? locationFilterMode,
    double? geoWeight,
    Set<ExclusionCategory>? excludedCategories,
    List<String>? excludedSpecies,
    double? analysisOverlapSeconds,
    AudioSourceOption? audioSource,
    String? preferredInputDeviceId,
    String? preferredInputDeviceLabel,
    bool clearPreferredDevice = false,
    RecordingModeOption? recordingMode,
    RecordingFormatOption? recordingFormat,
    int? clipDurationSeconds,
    int? preDetectionBufferSeconds,
    int? postDetectionBufferSeconds,
    bool? showSpectrogram,
    ThemeMode? themeMode,
    AppLanguageOption? appLanguage,
    String? siteName,
    String? defaultObserver,
    double? latitude,
    double? longitude,
    double? gpsAccuracyMeters,
    bool clearCoordinates = false,
    bool? useGpsLocation,
    int? weekOverride,
    bool clearWeekOverride = false,
    bool? weatherEnabled,
    bool? useMetricUnits,
    int? retentionDays,
    LocalDeletionPolicy? deletionPolicy,
    bool? notifyNewSpecies,
    bool? notifyMonitoringFailure,
    bool? notifyUploadFailure,
    bool? notifyStorageWarning,
    bool? notifyOverheating,
    DateTime? lastIdentificationAt,
    String? lastIdentifiedSpecies,
  }) {
    return AppSettings(
      selectedModelId: selectedModelId ?? this.selectedModelId,
      windowDurationSeconds:
          windowDurationSeconds ?? this.windowDurationSeconds,
      confidenceThreshold: confidenceThreshold ?? this.confidenceThreshold,
      sensitivity: sensitivity ?? this.sensitivity,
      inferenceRateHz: inferenceRateHz ?? this.inferenceRateHz,
      locationFilterMode: locationFilterMode ?? this.locationFilterMode,
      geoWeight: geoWeight ?? this.geoWeight,
      excludedCategories: excludedCategories ?? this.excludedCategories,
      excludedSpecies: excludedSpecies ?? this.excludedSpecies,
      analysisOverlapSeconds:
          analysisOverlapSeconds ?? this.analysisOverlapSeconds,
      audioSource: audioSource ?? this.audioSource,
      preferredInputDeviceId: clearPreferredDevice
          ? null
          : (preferredInputDeviceId ?? this.preferredInputDeviceId),
      preferredInputDeviceLabel: clearPreferredDevice
          ? 'Default Microphone'
          : (preferredInputDeviceLabel ?? this.preferredInputDeviceLabel),
      recordingMode: recordingMode ?? this.recordingMode,
      recordingFormat: recordingFormat ?? this.recordingFormat,
      clipDurationSeconds: clipDurationSeconds ?? this.clipDurationSeconds,
      preDetectionBufferSeconds:
          preDetectionBufferSeconds ?? this.preDetectionBufferSeconds,
      postDetectionBufferSeconds:
          postDetectionBufferSeconds ?? this.postDetectionBufferSeconds,
      showSpectrogram: showSpectrogram ?? this.showSpectrogram,
      themeMode: themeMode ?? this.themeMode,
      appLanguage: appLanguage ?? this.appLanguage,
      siteName: siteName ?? this.siteName,
      defaultObserver: defaultObserver ?? this.defaultObserver,
      latitude: clearCoordinates ? null : (latitude ?? this.latitude),
      longitude: clearCoordinates ? null : (longitude ?? this.longitude),
      gpsAccuracyMeters: clearCoordinates
          ? null
          : (gpsAccuracyMeters ?? this.gpsAccuracyMeters),
      useGpsLocation: useGpsLocation ?? this.useGpsLocation,
      weekOverride: clearWeekOverride
          ? null
          : (weekOverride ?? this.weekOverride),
      weatherEnabled: weatherEnabled ?? this.weatherEnabled,
      useMetricUnits: useMetricUnits ?? this.useMetricUnits,
      retentionDays: retentionDays ?? this.retentionDays,
      deletionPolicy: deletionPolicy ?? this.deletionPolicy,
      notifyNewSpecies: notifyNewSpecies ?? this.notifyNewSpecies,
      notifyMonitoringFailure:
          notifyMonitoringFailure ?? this.notifyMonitoringFailure,
      notifyUploadFailure: notifyUploadFailure ?? this.notifyUploadFailure,
      notifyStorageWarning: notifyStorageWarning ?? this.notifyStorageWarning,
      notifyOverheating: notifyOverheating ?? this.notifyOverheating,
      lastIdentificationAt: lastIdentificationAt ?? this.lastIdentificationAt,
      lastIdentifiedSpecies:
          lastIdentifiedSpecies ?? this.lastIdentifiedSpecies,
    );
  }
}
