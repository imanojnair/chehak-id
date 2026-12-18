import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../core/models/app_settings.dart';
import '../../core/models/upload_queue_item.dart';
import '../../core/models/webdav_config.dart';
import '../../core/theme/app_theme.dart';
import '../../services/database_service.dart';
import '../../services/device_health_service.dart';
import '../../services/webdav_service.dart';
import '../../state/app_providers.dart';
import '../widgets/chehak_masthead.dart';
import '../widgets/glass_surface.dart';
import 'explore_screen.dart';
import 'file_analysis_screen.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  final _generalSectionKey = GlobalKey<_CollapsibleSectionState>();
  final _weatherSettingKey = GlobalKey();
  int _lastHandledJumpSeq = 0;

  final _davUrlController = TextEditingController();
  final _davFolderController = TextEditingController();
  final _davUserController = TextEditingController();
  final _davPassController = TextEditingController();

  bool _seededDav = false;
  bool _obscurePassword = true;
  bool _testingDav = false;
  bool _syncingQueue = false;
  String? _davTestStatus;
  String _appVersion = '1.0.0';
  PermissionStatus? _micPerm;
  List<AudioInputDeviceInfo> _audioInputs = const [];

  @override
  void initState() {
    super.initState();
    _loadPlatformMeta();
  }

  Future<void> _loadPlatformMeta() async {
    try {
      final info = await PackageInfo.fromPlatform();
      final mic = await Permission.microphone.status;
      final inputs = await DeviceHealthService().getAudioInputs();
      if (!mounted) return;
      setState(() {
        _appVersion = '${info.version}+${info.buildNumber}';
        _micPerm = mic;
        _audioInputs = inputs;
      });
    } catch (_) {}
  }

  @override
  void dispose() {
    _davUrlController.dispose();
    _davFolderController.dispose();
    _davUserController.dispose();
    _davPassController.dispose();
    super.dispose();
  }

  void _seedDav(WebDavConfig d) {
    if (_seededDav) return;
    _davUrlController.text = d.serverUrl;
    _davFolderController.text = d.remoteFolder;
    _davUserController.text = d.username;
    _davPassController.text = d.password;
    _seededDav = true;
  }

  WebDavConfig _buildDavFromForm(WebDavConfig base) {
    return base.copyWith(
      serverUrl: _davUrlController.text.trim(),
      remoteFolder: _davFolderController.text.trim().isEmpty
          ? '/Chehak/incoming'
          : _davFolderController.text.trim(),
      username: _davUserController.text.trim(),
      password: _davPassController.text,
    );
  }

  Future<void> _testDav(WebDavConfig base) async {
    setState(() {
      _testingDav = true;
      _davTestStatus = null;
    });
    final res = await WebDavService().testConnection(_buildDavFromForm(base));
    if (!mounted) return;
    setState(() {
      _testingDav = false;
      _davTestStatus = res.message;
    });
  }

  Future<void> _saveDav(WebDavConfig base) async {
    final updated = _buildDavFromForm(base);
    await ref.read(webDavConfigProvider.notifier).updateConfig((_) => updated);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('WebDAV server settings saved.')),
    );
  }

  Future<void> _syncQueue(WebDavConfig base) async {
    setState(() => _syncingQueue = true);
    try {
      await ref
          .read(webDavConfigProvider.notifier)
          .updateConfig((_) => _buildDavFromForm(base));
      final summary = await ref.read(uploadQueueProvider.notifier).syncNow();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Synced: ${summary.uploaded} uploaded, ${summary.failed} failed'
            '${summary.lastError != null ? " (${summary.lastError})" : ""}',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _syncingQueue = false);
    }
  }

  void _handleJumpRequest(SettingsJumpRequest? req) {
    if (req == null || req.seq <= _lastHandledJumpSeq) return;
    _lastHandledJumpSeq = req.seq;
    if (req.target == SettingsJumpTarget.weatherLookup) {
      _generalSectionKey.currentState?.expand();
      Future<void>.delayed(const Duration(milliseconds: 220), () {
        final ctx = _weatherSettingKey.currentContext;
        if (mounted && ctx != null && ctx.mounted) {
          Scrollable.ensureVisible(
            ctx,
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            alignment: 0.35,
          );
        }
      });
    }
  }

  static String _exclusionsSummary(AppSettings s) {
    final labels = [
      for (final c in ExclusionCategory.values)
        if (s.excludedCategories.contains(c)) c.label,
    ];
    return labels.isEmpty ? 'None excluded' : labels.join(', ');
  }

  Future<void> _showExclusionsDialog(
    BuildContext context,
    ChehakTokens tokens,
  ) {
    return showDialog<void>(
      context: context,
      builder: (dialogContext) => Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        backgroundColor: Colors.transparent,
        elevation: 0,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: GlassContainer(
            blur: 24,
            borderRadius: BorderRadius.circular(22),
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 10),
            child: Consumer(
              builder: (context, ref, _) {
                final s =
                    ref.watch(appSettingsProvider).value ?? const AppSettings();
                final notifier = ref.read(appSettingsProvider.notifier);
                return SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Exclusions',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                                color: tokens.text,
                              ),
                            ),
                          ),
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            onPressed: () => Navigator.of(dialogContext).pop(),
                            icon: Icon(Icons.close_rounded, color: tokens.muted),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      for (final category in ExclusionCategory.values)
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(category.label),
                          subtitle: category == ExclusionCategory.nonAnimal
                              ? const Text(
                                  'Also report sounds such as engines, sirens, chain saws & music',
                                )
                              : null,
                          value: s.excludedCategories.contains(category),
                          onChanged: (exclude) {
                            notifier.updateSettings((cur) {
                              final next = {...cur.excludedCategories};
                              if (exclude) {
                                next.add(category);
                              } else {
                                next.remove(category);
                              }
                              return cur.copyWith(excludedCategories: next);
                            });
                          },
                        ),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  static String _alertsSummary(AppSettings s) {
    final count = [
      s.notifyNewSpecies,
      s.notifyMonitoringFailure,
      s.notifyUploadFailure,
      s.notifyStorageWarning,
      s.notifyOverheating,
    ].where((enabled) => enabled).length;
    if (count == 0) return 'All disabled';
    if (count == 5) return 'All 5 enabled';
    return '$count of 5 enabled';
  }

  Future<void> _showAlertsDialog(
    BuildContext context,
    ChehakTokens tokens,
  ) {
    return showDialog<void>(
      context: context,
      builder: (dialogContext) => Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        backgroundColor: Colors.transparent,
        elevation: 0,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: GlassContainer(
            blur: 24,
            borderRadius: BorderRadius.circular(22),
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 10),
            child: Consumer(
              builder: (context, ref, _) {
                final s =
                    ref.watch(appSettingsProvider).value ?? const AppSettings();
                final notifier = ref.read(appSettingsProvider.notifier);
                return SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Alerts & Notifications',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                                color: tokens.text,
                              ),
                            ),
                          ),
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            onPressed: () => Navigator.of(dialogContext).pop(),
                            icon: Icon(Icons.close_rounded, color: tokens.muted),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('New Species Detected'),
                        value: s.notifyNewSpecies,
                        onChanged: (v) => notifier.updateSettings(
                          (cur) => cur.copyWith(notifyNewSpecies: v),
                        ),
                      ),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Monitoring Failures'),
                        value: s.notifyMonitoringFailure,
                        onChanged: (v) => notifier.updateSettings(
                          (cur) => cur.copyWith(notifyMonitoringFailure: v),
                        ),
                      ),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('WebDAV Upload Failures'),
                        value: s.notifyUploadFailure,
                        onChanged: (v) => notifier.updateSettings(
                          (cur) => cur.copyWith(notifyUploadFailure: v),
                        ),
                      ),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Low Storage Warnings'),
                        value: s.notifyStorageWarning,
                        onChanged: (v) => notifier.updateSettings(
                          (cur) => cur.copyWith(notifyStorageWarning: v),
                        ),
                      ),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Device Overheating Alerts (≥42°C)'),
                        value: s.notifyOverheating,
                        onChanged: (v) => notifier.updateSettings(
                          (cur) => cur.copyWith(notifyOverheating: v),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  static String _locationFilterOptionSummary(LocationFilterMode mode) {
    return switch (mode) {
      LocationFilterMode.adaptive =>
        'Requires higher confidence for less common species.',
      LocationFilterMode.off => 'No geographic filtering applied.',
      LocationFilterMode.locationFilter =>
        'Hides species above the location model threshold.',
      LocationFilterMode.locationWeighting =>
        'Multiplies detection scores by the location prior.',
    };
  }

  static String _audioSourceLabel(AudioSourceOption source) {
    return switch (source) {
      AudioSourceOption.unprocessed =>
        'Unprocessed (Recommended for Bioacoustics)',
      AudioSourceOption.mic => 'Standard Mic',
      AudioSourceOption.camcorder => 'Camcorder Mic',
      AudioSourceOption.voiceRecognition => 'Voice Recognition',
    };
  }

  static String _recordingModeLabel(RecordingModeOption mode) {
    return switch (mode) {
      RecordingModeOption.fullAndClips =>
        'Full Session Audio + Detection Clips',
      RecordingModeOption.clipsOnly => 'Detection Audio Clips Only',
      RecordingModeOption.metadataOnly =>
        'Detections Metadata Only (No Audio Saved)',
    };
  }

  static String _retentionLabel(int days) {
    return switch (days) {
      7 => '7 days',
      30 => '30 days',
      90 => '90 days',
      365 => '1 year',
      0 => 'Keep Forever',
      _ => '$days days',
    };
  }

  static String _deletionPolicyLabel(LocalDeletionPolicy policy) {
    return switch (policy) {
      LocalDeletionPolicy.keepAll => 'Keep All Local Audio & Records',
      LocalDeletionPolicy.deleteAfterUpload =>
        'Delete Local Audio After WebDAV Upload',
      LocalDeletionPolicy.autoPruneExpired =>
        'Auto-Prune Sessions Past Retention',
    };
  }

  @override
  Widget build(BuildContext context) {
    final tokens = Theme.of(context).extension<ChehakTokens>() ?? ChehakTokens.light;
    final settings =
        ref.watch(appSettingsProvider).value ?? const AppSettings();
    final notifier = ref.read(appSettingsProvider.notifier);
    final jumpReq = ref.watch(settingsJumpProvider);
    if (jumpReq != null && jumpReq.seq > _lastHandledJumpSeq) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _handleJumpRequest(jumpReq);
      });
    }
    final dav = ref.watch(webDavConfigProvider).value ?? const WebDavConfig();
    final queue = ref.watch(uploadQueueProvider).value ?? const <UploadQueueItem>[];
    final storageStats = ref.watch(storageStatsProvider).value;
    final health = ref.watch(deviceHealthProvider).value;
    final live = ref.watch(liveControllerProvider);

    final isOverheating = health != null && health.temperatureC >= 42;

    _seedDav(dav);

    return Scaffold(
      appBar: const ChehakMasthead(),
      body: ChehakGlassBackdrop(
        child: ListView(
          padding: EdgeInsets.fromLTRB(
            16,
            16,
            16,
            104 + MediaQuery.paddingOf(context).bottom,
          ),
          children: [
          Text(
            'Settings',
            style: TextStyle(
              fontFamily: AppTheme.serifFont,
              fontSize: 30,
              fontWeight: FontWeight.w700,
              color: tokens.text,
              letterSpacing: -0.6,
              height: 1.15,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Configure bird identification, server sync & device monitoring',
            style: TextStyle(
              fontSize: 13.5,
              color: tokens.muted,
              height: 1.35,
            ),
          ),
          const SizedBox(height: 18),

          // General
          _CollapsibleSection(
            key: _generalSectionKey,
            title: 'General',
            tokens: tokens,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Appearance',
                              style: TextStyle(fontSize: 15),
                            ),
                            Text(
                              settings.themeMode == ThemeMode.dark
                                  ? 'Dark Forest Field'
                                  : 'Chehak',
                              style: TextStyle(
                                fontSize: 12,
                                color: tokens.mutedSoft,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      _SegmentedPillToggle<ThemeMode>(
                        value: settings.themeMode == ThemeMode.dark
                            ? ThemeMode.dark
                            : ThemeMode.light,
                        tokens: tokens,
                        onChanged: (m) => notifier.updateSettings(
                          (s) => s.copyWith(themeMode: m),
                        ),
                        options: const [
                          _SegmentedOption(
                            value: ThemeMode.light,
                            tooltip: 'Chehak (Day)',
                            child: Icon(Icons.light_mode_rounded),
                          ),
                          _SegmentedOption(
                            value: ThemeMode.dark,
                            tooltip: 'Dark Forest Field (Night)',
                            child: Icon(Icons.dark_mode_rounded),
                          ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      const Text(
                        'Units',
                        style: TextStyle(fontSize: 15),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: _SegmentedPillToggle<bool>(
                              value: settings.useMetricUnits,
                              tokens: tokens,
                              onChanged: (v) => notifier.updateSettings(
                                (s) => s.copyWith(useMetricUnits: v),
                              ),
                              options: const [
                                _SegmentedOption(
                                  value: true,
                                  child: Text('Metric (°C, km/h, mm)'),
                                ),
                                _SegmentedOption(
                                  value: false,
                                  child: Text('Imperial (°F, mph, in)'),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  _GlassSelectField<AppLanguageOption>(
                    label: 'App Language',
                    dialogTitle: 'App Language',
                    value: settings.appLanguage,
                    valueLabel: settings.appLanguage.label,
                    tokens: tokens,
                    options: [
                      for (final lang in AppLanguageOption.values)
                        _GlassPickerOption(value: lang, title: lang.label),
                    ],
                    onSelected: (lang) => notifier.updateSettings(
                      (s) => s.copyWith(appLanguage: lang),
                    ),
                  ),
                  const SizedBox(height: 6),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Real Time Spectrogram'),
                    value: settings.showSpectrogram,
                    onChanged: (v) => notifier.updateSettings(
                      (s) => s.copyWith(showSpectrogram: v),
                    ),
                  ),
                  _TooltipSwitchTile(
                    key: _weatherSettingKey,
                    title: 'Allow Weather Lookup',
                    tooltip:
                        'When enabled, the app sends your recording coordinates to Open-Meteo once per session to fetch weather conditions (temperature, precipitation, wind & cloud cover).',
                    value: settings.weatherEnabled,
                    onChanged: (v) => notifier.updateSettings(
                      (s) => s.copyWith(weatherEnabled: v),
                    ),
                  ),
                  const SizedBox(height: 6),
                  _GlassSelectButton(
                    label: 'Alerts & Notifications',
                    valueLabel: _alertsSummary(settings),
                    tokens: tokens,
                    onTap: () => _showAlertsDialog(context, tokens),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),

          // Detection
          _CollapsibleSection(
            title: 'Detection',
            tokens: tokens,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _SettingTooltipHeader(
                    label:
                        'Window Duration: ${settings.windowDurationSeconds.toStringAsFixed(1)}s',
                    tooltip:
                        'How many seconds of audio BirdNET analyzes at once. Shorter windows react faster and give finer time resolution; longer windows average more context per pass for steadier scores at the cost of slower reaction time.',
                  ),
                  Slider(
                    min: 1.0,
                    max: 6.0,
                    divisions: 10,
                    value: settings.windowDurationSeconds.clamp(1.0, 6.0),
                    onChanged: (v) => notifier.updateSettings(
                      (s) => s.copyWith(windowDurationSeconds: v),
                    ),
                  ),
                  _SettingTooltipHeader(
                    label:
                        'Confidence Threshold: ${(settings.confidenceThreshold * 100).round()}%',
                    tooltip:
                        'Detections below this score are hidden. Lower values surface more uncertain detections; higher values reduce false positives but may miss faint or distant calls.',
                  ),
                  Slider(
                    min: 0.10,
                    max: 0.90,
                    divisions: 16,
                    value: settings.confidenceThreshold.clamp(0.10, 0.90),
                    onChanged: (v) => notifier.updateSettings(
                      (s) => s.copyWith(confidenceThreshold: v),
                    ),
                  ),
                  _SettingTooltipHeader(
                    label:
                        'Sensitivity: ${settings.sensitivity >= 0 ? '+' : ''}${settings.sensitivity.toStringAsFixed(2)}',
                    tooltip:
                        'X-axis offset applied to raw model probabilities before filtering. The app converts probabilities back to logit space, adds the sensitivity bias, then converts them back. Higher values catch fainter calls but can increase false positives.',
                  ),
                  Slider(
                    min: -2.0,
                    max: 2.0,
                    divisions: 16,
                    value: settings.sensitivity.clamp(-2.0, 2.0),
                    onChanged: (v) => notifier.updateSettings(
                      (s) => s.copyWith(sensitivity: v),
                    ),
                  ),
                  _SettingTooltipHeader(
                    label:
                        'Inference Rate: ${settings.inferenceRateHz.toStringAsFixed(1)}/s',
                    tooltip:
                        'How often BirdNET runs inference per second. Higher rates catch brief calls but use more battery and CPU. Lower rates are gentler on device but may miss short vocalizations.',
                  ),
                  Slider(
                    min: 0.5,
                    max: 4.0,
                    divisions: 7,
                    value: settings.inferenceRateHz.clamp(0.5, 4.0),
                    onChanged: (v) => notifier.updateSettings(
                      (s) => s.copyWith(inferenceRateHz: v),
                    ),
                  ),
                  _SettingTooltipHeader(
                    label: 'Location & Species Filter',
                    tooltip:
                        'Restrict detections by geographic likelihood using the on-device location model. '
                        '"Location filter" hides species above the threshold. '
                        '"Adaptive location filter" asks for more confidence the less common a species is here — abundant species are never filtered, uncommon ones need a score. '
                        '"Location weighting" multiplies detection scores by the location prior.',
                  ),
                  const SizedBox(height: 8),
                  _GlassSelectField<LocationFilterMode>(
                    dialogTitle: 'Location & Species Filter',
                    value: settings.locationFilterMode,
                    valueLabel: settings.locationFilterMode.label,
                    tokens: tokens,
                    options: [
                      for (final mode in LocationFilterMode.values)
                        _GlassPickerOption(
                          value: mode,
                          title: mode.label,
                          subtitle: _locationFilterOptionSummary(mode),
                        ),
                    ],
                    onSelected: (mode) => notifier.updateSettings(
                      (s) => s.copyWith(locationFilterMode: mode),
                    ),
                  ),
                  if (settings.locationFilterMode ==
                      LocationFilterMode.locationWeighting) ...[
                    const SizedBox(height: 10),
                    _SettingTooltipHeader(
                      label:
                          'Location Weight: ${(settings.geoWeight * 100).round()}%',
                      tooltip:
                          'Strength of the location prior multiplier. Controls how strongly the on-device location prior multiplies detection scores.',
                    ),
                    Slider(
                      min: 0.1,
                      max: 1.0,
                      divisions: 9,
                      value: settings.geoWeight.clamp(0.1, 1.0),
                      onChanged: (v) => notifier.updateSettings(
                        (s) => s.copyWith(geoWeight: v),
                      ),
                    ),
                  ],
                  const SizedBox(height: 6),
                  _SettingTooltipHeader(
                    label: 'Exclusions',
                    tooltip:
                        'Exclude sound categories from detections. Selected categories are filtered out.',
                  ),
                  const SizedBox(height: 8),
                  _GlassSelectButton(
                    valueLabel: _exclusionsSummary(settings),
                    tokens: tokens,
                    onTap: () => _showExclusionsDialog(context, tokens),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),

          // Audio & Recording
          _CollapsibleSection(
            title: 'Audio & Recording',
            tokens: tokens,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _GlassSelectField<AudioSourceOption>(
                    label: 'Android Microphone Source',
                    dialogTitle: 'Android Microphone Source',
                    value: settings.audioSource,
                    valueLabel: _audioSourceLabel(settings.audioSource),
                    tokens: tokens,
                    options: [
                      for (final src in AudioSourceOption.values)
                        _GlassPickerOption(
                          value: src,
                          title: _audioSourceLabel(src),
                        ),
                    ],
                    onSelected: (v) =>
                        notifier.updateSettings((s) => s.copyWith(audioSource: v)),
                  ),
                  if (_audioInputs.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    _GlassSelectField<String>(
                      label: 'Detected Input Hardware',
                      dialogTitle: 'Detected Input Hardware',
                      value: _audioInputs.any(
                              (d) => d.id == settings.preferredInputDeviceId)
                          ? settings.preferredInputDeviceId!
                          : '',
                      valueLabel: _audioInputs
                              .where(
                                (d) => d.id == settings.preferredInputDeviceId,
                              )
                              .firstOrNull
                              ?.name ??
                          'System Default Input',
                      tokens: tokens,
                      options: [
                        const _GlassPickerOption(
                          value: '',
                          title: 'System Default Input',
                        ),
                        for (final d in _audioInputs)
                          _GlassPickerOption(value: d.id, title: d.name),
                      ],
                      onSelected: (id) {
                        if (id.isEmpty) {
                          notifier.updateSettings(
                            (s) => s.copyWith(clearPreferredDevice: true),
                          );
                        } else {
                          final match =
                              _audioInputs.firstWhere((d) => d.id == id);
                          notifier.updateSettings(
                            (s) => s.copyWith(
                              preferredInputDeviceId: match.id,
                              preferredInputDeviceLabel: match.name,
                            ),
                          );
                        }
                      },
                    ),
                  ],
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      const Text(
                        'Recording Format',
                        style: TextStyle(fontSize: 15),
                      ),
                      const SizedBox(width: 4),
                      _InfoTooltipIcon(
                        tooltip: settings.recordingFormat ==
                                RecordingFormatOption.flac
                            ? 'Active format: FLAC 16-bit Lossless • 48,000 Hz Mono. Switch between FLAC compressed lossless and uncompressed WAV PCM.'
                            : 'Active format: WAV PCM 16-bit • 48,000 Hz Mono. Switch between FLAC compressed lossless and uncompressed WAV PCM.',
                      ),
                      const Spacer(),
                      _SegmentedPillToggle<RecordingFormatOption>(
                        value: settings.recordingFormat,
                        tokens: tokens,
                        onChanged: (v) => notifier.updateSettings(
                          (s) => s.copyWith(recordingFormat: v),
                        ),
                        options: const [
                          _SegmentedOption(
                            value: RecordingFormatOption.flac,
                            child: Text('FLAC'),
                          ),
                          _SegmentedOption(
                            value: RecordingFormatOption.wav,
                            child: Text('WAV'),
                          ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  _GlassSelectField<RecordingModeOption>(
                    label: 'Recording Mode',
                    dialogTitle: 'Recording Mode',
                    value: settings.recordingMode,
                    valueLabel: _recordingModeLabel(settings.recordingMode),
                    tokens: tokens,
                    options: [
                      for (final mode in RecordingModeOption.values)
                        _GlassPickerOption(
                          value: mode,
                          title: _recordingModeLabel(mode),
                        ),
                    ],
                    onSelected: (v) => notifier.updateSettings(
                      (s) => s.copyWith(recordingMode: v),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<int>(
                          initialValue: settings.clipDurationSeconds,
                          decoration: const InputDecoration(
                            labelText: 'Clip Length',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                          items: const [
                            DropdownMenuItem(value: 3, child: Text('3 sec')),
                            DropdownMenuItem(value: 5, child: Text('5 sec')),
                            DropdownMenuItem(value: 10, child: Text('10 sec')),
                          ],
                          onChanged: (v) {
                            if (v != null) {
                              notifier.updateSettings(
                                (s) => s.copyWith(clipDurationSeconds: v),
                              );
                            }
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: DropdownButtonFormField<int>(
                          initialValue: settings.preDetectionBufferSeconds,
                          decoration: const InputDecoration(
                            labelText: 'Pre-Buffer',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                          items: const [
                            DropdownMenuItem(value: 0, child: Text('0s')),
                            DropdownMenuItem(value: 1, child: Text('1s')),
                            DropdownMenuItem(value: 2, child: Text('2s')),
                            DropdownMenuItem(value: 3, child: Text('3s')),
                          ],
                          onChanged: (v) {
                            if (v != null) {
                              notifier.updateSettings(
                                (s) => s.copyWith(preDetectionBufferSeconds: v),
                              );
                            }
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: DropdownButtonFormField<int>(
                          initialValue: settings.postDetectionBufferSeconds,
                          decoration: const InputDecoration(
                            labelText: 'Post-Buffer',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                          items: const [
                            DropdownMenuItem(value: 0, child: Text('0s')),
                            DropdownMenuItem(value: 1, child: Text('1s')),
                            DropdownMenuItem(value: 2, child: Text('2s')),
                            DropdownMenuItem(value: 3, child: Text('3s')),
                          ],
                          onChanged: (v) {
                            if (v != null) {
                              notifier.updateSettings(
                                (s) => s.copyWith(postDetectionBufferSeconds: v),
                              );
                            }
                          },
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),

          // WebDAV Server Config
          _CollapsibleSection(
            title: 'WebDAV Server Config',
            tokens: tokens,
            trailingBadge: Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: (dav.enabled && dav.isConfigured)
                    ? tokens.accent
                    : tokens.mutedSoft.withValues(alpha: 0.4),
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Enable WebDav Uploads'),
                    value: dav.enabled,
                    onChanged: (v) => ref
                        .read(webDavConfigProvider.notifier)
                        .updateConfig(
                          (c) => _buildDavFromForm(c).copyWith(enabled: v),
                        ),
                  ),
                  TextField(
                    controller: _davUrlController,
                    keyboardType: TextInputType.url,
                    decoration: const InputDecoration(
                      labelText: 'Server URL',
                      hintText: 'https://cloud.example.com/remote.php/dav/files/user',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _davFolderController,
                    decoration: const InputDecoration(
                      labelText: 'Remote Directory',
                      hintText: '/Chehak/incoming',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _davUserController,
                          decoration: const InputDecoration(
                            labelText: 'Username',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextField(
                          controller: _davPassController,
                          obscureText: _obscurePassword,
                          decoration: InputDecoration(
                            labelText: 'Password',
                            border: const OutlineInputBorder(),
                            isDense: true,
                            suffixIcon: IconButton(
                              icon: Icon(
                                _obscurePassword
                                    ? Icons.visibility_off_outlined
                                    : Icons.visibility_outlined,
                              ),
                              onPressed: () => setState(
                                () => _obscurePassword = !_obscurePassword,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  _TooltipSwitchTile(
                    title: 'Package Exports as Zip Files',
                    tooltip: 'Includes JSON + Raven selections + audio.',
                    value: dav.packageAsChehakZip,
                    onChanged: (v) => ref
                        .read(webDavConfigProvider.notifier)
                        .updateConfig((c) => c.copyWith(packageAsChehakZip: v)),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Include Audio in Exports'),
                    value: dav.uploadAudio,
                    onChanged: (v) => ref
                        .read(webDavConfigProvider.notifier)
                        .updateConfig((c) => c.copyWith(uploadAudio: v)),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Wi-Fi Only Background Sync'),
                    value: dav.wifiOnly,
                    onChanged: (v) => ref
                        .read(webDavConfigProvider.notifier)
                        .updateConfig((c) => c.copyWith(wifiOnly: v)),
                  ),
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<int>(
                          initialValue: dav.maxRetries,
                          decoration: const InputDecoration(
                            labelText: 'Max Retries',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                          items: const [
                            DropdownMenuItem(value: 1, child: Text('1 retry')),
                            DropdownMenuItem(value: 3, child: Text('3 retries')),
                            DropdownMenuItem(value: 5, child: Text('5 retries')),
                            DropdownMenuItem(value: 10, child: Text('10 retries')),
                          ],
                          onChanged: (v) {
                            if (v != null) {
                              ref
                                  .read(webDavConfigProvider.notifier)
                                  .updateConfig((c) => c.copyWith(maxRetries: v));
                            }
                          },
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: DropdownButtonFormField<int>(
                          initialValue: dav.retryDelaySeconds,
                          decoration: const InputDecoration(
                            labelText: 'Retry Delay',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                          items: const [
                            DropdownMenuItem(value: 5, child: Text('5 sec')),
                            DropdownMenuItem(value: 10, child: Text('10 sec')),
                            DropdownMenuItem(value: 30, child: Text('30 sec')),
                            DropdownMenuItem(value: 60, child: Text('60 sec')),
                          ],
                          onChanged: (v) {
                            if (v != null) {
                              ref
                                  .read(webDavConfigProvider.notifier)
                                  .updateConfig(
                                    (c) => c.copyWith(retryDelaySeconds: v),
                                  );
                            }
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  if (dav.lastSuccessAt != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(
                        'Last upload: ${DateFormat('MMM d, HH:mm').format(dav.lastSuccessAt!)} • ${dav.lastSuccessMessage ?? "OK"}',
                        style: TextStyle(fontSize: 12, color: tokens.accentText),
                      ),
                    ),
                  if (_davTestStatus != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(
                        _davTestStatus!,
                        style: TextStyle(fontSize: 12.5, color: tokens.muted),
                      ),
                    ),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: _testingDav ? null : () => _testDav(dav),
                          child: Text(
                            _testingDav ? 'Testing...' : 'Test Connection',
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: FilledButton(
                          onPressed: () => _saveDav(dav),
                          child: const Text('Save WebDAV'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  FilledButton.tonalIcon(
                    onPressed: _syncingQueue ? null : () => _syncQueue(dav),
                    icon: const Icon(Icons.sync_rounded),
                    label: Text(
                      _syncingQueue
                          ? 'Syncing...'
                          : 'Sync Upload Queue (${queue.where((q) => q.status != UploadStatus.uploaded).length} pending)',
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),

          // Storage & Data Retention
          _CollapsibleSection(
            title: 'Storage & Data Retention',
            tokens: tokens,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _TelemetryLine(
                    'Available Device Storage',
                    health != null
                        ? '${(health.availableStorageBytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB free'
                        : 'Checking...',
                  ),
                  _TelemetryLine(
                    'Locally Stored Audio',
                    storageStats != null
                        ? '${(storageStats.audioBytes / (1024 * 1024)).toStringAsFixed(1)} MB (${storageStats.audioFileCount} files)'
                        : 'Calculating...',
                  ),
                  const SizedBox(height: 10),
                  _GlassSelectField<int>(
                    label: 'Data Retention Period',
                    dialogTitle: 'Data Retention Period',
                    value: settings.retentionDays,
                    valueLabel: _retentionLabel(settings.retentionDays),
                    tokens: tokens,
                    options: [
                      for (final d in const [7, 30, 90, 365, 0])
                        _GlassPickerOption(
                          value: d,
                          title: _retentionLabel(d),
                        ),
                    ],
                    onSelected: (v) => notifier.updateSettings(
                      (s) => s.copyWith(retentionDays: v),
                    ),
                  ),
                  const SizedBox(height: 10),
                  _GlassSelectField<LocalDeletionPolicy>(
                    label: 'Local Deletion Policy',
                    dialogTitle: 'Local Deletion Policy',
                    value: settings.deletionPolicy,
                    valueLabel: _deletionPolicyLabel(settings.deletionPolicy),
                    tokens: tokens,
                    options: [
                      for (final p in LocalDeletionPolicy.values)
                        _GlassPickerOption(
                          value: p,
                          title: _deletionPolicyLabel(p),
                        ),
                    ],
                    onSelected: (v) => notifier.updateSettings(
                      (s) => s.copyWith(deletionPolicy: v),
                    ),
                  ),
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    onPressed: () async {
                      final pruned = settings.retentionDays > 0
                          ? await DatabaseService.instance
                              .pruneSessionsOlderThan(settings.retentionDays)
                          : 0;
                      await ref
                          .read(uploadQueueProvider.notifier)
                          .clearCompleted();
                      ref.invalidate(storageStatsProvider);
                      await ref.read(sessionsProvider.notifier).refresh();
                      if (!context.mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            'Cleanup done ($pruned expired session(s) removed).',
                          ),
                        ),
                      );
                    },
                    icon: const Icon(Icons.cleaning_services_outlined),
                    label: const Text('Run Storage Cleanup Now'),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),

          // Device & System Health
          _CollapsibleSection(
            title: 'Device & System Health',
            tokens: tokens,
            trailingBadge: _StatusPill(
              label: isOverheating ? 'Warm' : 'Healthy',
              backgroundColor: isOverheating
                  ? Theme.of(context).colorScheme.errorContainer
                  : tokens.accentSoft,
              textColor: isOverheating
                  ? Theme.of(context).colorScheme.onErrorContainer
                  : tokens.accentText,
            ),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _TelemetryLine(
                    'Microphone Status',
                    '${_micPerm?.name ?? "unknown"} • ${live.isListening ? "Active" : "Standby"}',
                  ),
                  _TelemetryLine(
                    'CPU Utilisation',
                    health != null
                        ? '${health.cpuLoadPercent.toStringAsFixed(1)}% (${health.cpuCores} cores)'
                        : 'Unavailable',
                  ),
                  _TelemetryLine(
                    'Memory Usage',
                    health != null
                        ? '${health.appMemoryMb.toStringAsFixed(1)} MB (JVM + Native)'
                        : 'Unavailable',
                  ),
                  _TelemetryLine(
                    'Device Temperature',
                    health != null
                        ? '${health.temperatureC.toStringAsFixed(1)} °C'
                        : 'Unavailable',
                  ),
                  _TelemetryLine(
                    'Battery Level',
                    health != null && health.batteryLevel >= 0
                        ? '${health.batteryLevel}% ${health.isCharging ? "(Charging)" : "(Discharging)"}'
                        : 'Unavailable',
                  ),
                  _TelemetryLine('App Version', _appVersion),
                  _TelemetryLine('BirdNET Model', 'Global 6K V2.4 FP16 (6,522 sp.)'),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: () {
                      ref.invalidate(deviceHealthProvider);
                      ref.invalidate(storageStatsProvider);
                      _loadPlatformMeta();
                    },
                    icon: const Icon(Icons.refresh_rounded),
                    label: const Text('Refresh Telemetry'),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),

          // Tools
          _CollapsibleSection(
            title: 'Tools',
            tokens: tokens,
            child: Column(
              children: [
                ListTile(
                  leading: Icon(Icons.audio_file_outlined, color: tokens.accent),
                  title: const Text(
                    'Analyze Audio File',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  trailing: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _InfoTooltipIcon(
                        tooltip:
                            'Identify birds in .wav, .mp3, .m4a, .ogg, or .flac recordings.',
                      ),
                      Icon(Icons.chevron_right_rounded),
                    ],
                  ),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => const FileAnalysisScreen(),
                    ),
                  ),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: Icon(Icons.explore_outlined, color: tokens.accent),
                  title: const Text(
                    'Expected Local Birds',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  trailing: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _InfoTooltipIcon(
                        tooltip:
                            'Browse species predicted by BirdNET geo-model for your location.',
                      ),
                      Icon(Icons.chevron_right_rounded),
                    ],
                  ),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => const ExploreScreen(),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
        ],
      ),
      ),
    );
  }
}

class _CollapsibleSection extends StatefulWidget {
  final String title;
  final ChehakTokens tokens;
  final Widget? trailingBadge;
  final Widget child;

  const _CollapsibleSection({
    super.key,
    required this.title,
    required this.tokens,
    this.trailingBadge,
    required this.child,
  });

  @override
  State<_CollapsibleSection> createState() => _CollapsibleSectionState();
}

class _CollapsibleSectionState extends State<_CollapsibleSection> {
  bool _expanded = false;

  void expand() {
    if (!_expanded) {
      setState(() => _expanded = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final headerBg = widget.tokens.surfaceTint.withValues(alpha: 0.42);

    return GlassContainer(
      blur: 14,
      borderRadius: BorderRadius.circular(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Material(
            color: headerBg,
            child: InkWell(
              onTap: () => setState(() => _expanded = !_expanded),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 14, 10),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        widget.title.toUpperCase(),
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.9,
                          color: widget.tokens.muted,
                        ),
                      ),
                    ),
                    if (widget.trailingBadge != null) ...[
                      const SizedBox(width: 8),
                      widget.trailingBadge!,
                      const SizedBox(width: 6),
                    ],
                    AnimatedRotation(
                      turns: _expanded ? 0.5 : 0.0,
                      duration: const Duration(milliseconds: 180),
                      child: Icon(
                        Icons.keyboard_arrow_down_rounded,
                        size: 20,
                        color: widget.tokens.muted,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: _expanded
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Divider(height: 1),
                      widget.child,
                    ],
                  )
                : const SizedBox(width: double.infinity, height: 0),
          ),
        ],
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  final String label;
  final Color backgroundColor;
  final Color textColor;

  const _StatusPill({
    required this.label,
    required this.backgroundColor,
    required this.textColor,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w600,
          color: textColor,
        ),
      ),
    );
  }
}

class _TelemetryLine extends StatelessWidget {
  final String label;
  final String value;

  const _TelemetryLine(this.label, this.value);

  @override
  Widget build(BuildContext context) {
    final tokens = Theme.of(context).extension<ChehakTokens>() ?? ChehakTokens.light;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: TextStyle(fontSize: 13, color: tokens.mutedSoft),
            ),
          ),
          Text(
            value,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: tokens.text,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

class _InfoTooltipIcon extends StatelessWidget {
  final String tooltip;

  const _InfoTooltipIcon({required this.tooltip});

  @override
  Widget build(BuildContext context) {
    final tokens = Theme.of(context).extension<ChehakTokens>() ?? ChehakTokens.light;
    return Tooltip(
      message: tooltip,
      triggerMode: TooltipTriggerMode.tap,
      preferBelow: false,
      showDuration: const Duration(seconds: 8),
      margin: const EdgeInsets.symmetric(horizontal: 20),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xFF1F2B24),
        borderRadius: BorderRadius.circular(10),
      ),
      textStyle: const TextStyle(
        color: Colors.white,
        fontSize: 12.5,
        height: 1.35,
      ),
      child: Padding(
        padding: const EdgeInsets.all(6),
        child: Icon(
          Icons.info_outline_rounded,
          size: 18,
          color: tokens.mutedSoft,
        ),
      ),
    );
  }
}

class _TooltipSwitchTile extends StatelessWidget {
  final String title;
  final String tooltip;
  final bool value;
  final ValueChanged<bool> onChanged;

  const _TooltipSwitchTile({
    super.key,
    required this.title,
    required this.tooltip,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return SwitchListTile(
      contentPadding: EdgeInsets.zero,
      title: Row(
        children: [
          Flexible(child: Text(title)),
          const SizedBox(width: 4),
          _InfoTooltipIcon(tooltip: tooltip),
        ],
      ),
      value: value,
      onChanged: onChanged,
    );
  }
}

class _SettingTooltipHeader extends StatelessWidget {
  final String label;
  final String tooltip;

  const _SettingTooltipHeader({
    required this.label,
    required this.tooltip,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Text(
            label,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
        ),
        _InfoTooltipIcon(tooltip: tooltip),
      ],
    );
  }
}

class _SegmentedOption<T> {
  final T value;
  final Widget child;
  final String? tooltip;

  const _SegmentedOption({
    required this.value,
    required this.child,
    this.tooltip,
  });
}

class _SegmentedPillToggle<T> extends StatelessWidget {
  final T value;
  final List<_SegmentedOption<T>> options;
  final ValueChanged<T> onChanged;
  final ChehakTokens tokens;

  const _SegmentedPillToggle({
    required this.value,
    required this.options,
    required this.onChanged,
    required this.tokens,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: tokens.glassFill,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: tokens.glassBorder),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final opt in options) _buildOption(opt, opt.value == value),
        ],
      ),
    );
  }

  Widget _buildOption(_SegmentedOption<T> opt, bool selected) {
    final pill = InkWell(
      onTap: () => onChanged(opt.value),
      borderRadius: BorderRadius.circular(7),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? tokens.accentSoft : Colors.transparent,
          borderRadius: BorderRadius.circular(7),
        ),
        child: DefaultTextStyle.merge(
          style: TextStyle(
            fontSize: 12,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            color: selected ? tokens.accentText : tokens.mutedSoft,
          ),
          child: IconTheme.merge(
            data: IconThemeData(
              size: 18,
              color: selected ? tokens.accentText : tokens.mutedSoft,
            ),
            child: opt.child,
          ),
        ),
      ),
    );
    if (opt.tooltip != null) {
      return Tooltip(message: opt.tooltip!, child: pill);
    }
    return pill;
  }
}

class _GlassPickerOption<T> {
  final T value;
  final String title;
  final String? subtitle;

  const _GlassPickerOption({
    required this.value,
    required this.title,
    this.subtitle,
  });
}

class _GlassSelectField<T> extends StatelessWidget {
  final String? label;
  final String dialogTitle;
  final T value;
  final String valueLabel;
  final List<_GlassPickerOption<T>> options;
  final ValueChanged<T> onSelected;
  final ChehakTokens tokens;

  const _GlassSelectField({
    this.label,
    required this.dialogTitle,
    required this.value,
    required this.valueLabel,
    required this.options,
    required this.onSelected,
    required this.tokens,
  });

  @override
  Widget build(BuildContext context) {
    return _GlassSelectButton(
      label: label,
      valueLabel: valueLabel,
      tokens: tokens,
      onTap: () async {
        final chosen = await _showGlassPickerDialog<T>(
          context: context,
          title: dialogTitle,
          options: options,
          selectedValue: value,
          tokens: tokens,
        );
        if (chosen != null) {
          onSelected(chosen);
        }
      },
    );
  }
}

class _GlassSelectButton extends StatelessWidget {
  final String? label;
  final String valueLabel;
  final ChehakTokens tokens;
  final VoidCallback onTap;

  const _GlassSelectButton({
    this.label,
    required this.valueLabel,
    required this.tokens,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (label != null) ...[
          Text(
            label!,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: tokens.muted,
            ),
          ),
          const SizedBox(height: 6),
        ],
        Material(
          color: tokens.glassFill,
          borderRadius: BorderRadius.circular(12),
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: onTap,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: tokens.glassBorder),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      valueLabel,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                        color: tokens.text,
                      ),
                    ),
                  ),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 20,
                    color: tokens.muted,
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

Future<T?> _showGlassPickerDialog<T>({
  required BuildContext context,
  required String title,
  required List<_GlassPickerOption<T>> options,
  required T selectedValue,
  required ChehakTokens tokens,
}) {
  return showDialog<T>(
    context: context,
    builder: (dialogContext) => Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      backgroundColor: Colors.transparent,
      elevation: 0,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380),
        child: GlassContainer(
          blur: 24,
          borderRadius: BorderRadius.circular(22),
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 14),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        title,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: tokens.text,
                        ),
                      ),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      onPressed: () => Navigator.of(dialogContext).pop(),
                      icon: Icon(Icons.close_rounded, color: tokens.muted),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                for (final opt in options)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Material(
                      color: opt.value == selectedValue
                          ? tokens.accentSoft.withValues(alpha: 0.72)
                          : tokens.glassFill,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                        side: BorderSide(
                          color: opt.value == selectedValue
                              ? tokens.accent.withValues(alpha: 0.35)
                              : tokens.glassBorder,
                        ),
                      ),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: () => Navigator.of(dialogContext).pop(opt.value),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      opt.title,
                                      style: TextStyle(
                                        fontWeight: FontWeight.w600,
                                        color: opt.value == selectedValue
                                            ? tokens.accentText
                                            : tokens.text,
                                      ),
                                    ),
                                    if (opt.subtitle != null) ...[
                                      const SizedBox(height: 2),
                                      Text(
                                        opt.subtitle!,
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: tokens.muted,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              Icon(
                                opt.value == selectedValue
                                    ? Icons.check_circle_rounded
                                    : Icons.radio_button_unchecked_rounded,
                                size: 20,
                                color: opt.value == selectedValue
                                    ? tokens.accent
                                    : tokens.mutedSoft,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
