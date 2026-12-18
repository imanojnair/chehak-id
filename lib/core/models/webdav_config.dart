class WebDavConfig {
  static const String defaultRemoteFolder = '/chehak/exports';

  final bool enabled;
  final String serverUrl;
  final String remoteFolder;
  final String username;
  final String password;
  final bool wifiOnly;
  final bool uploadAudio;
  final bool uploadJson;
  final bool uploadRavenSelections;
  final bool packageAsChehakZip;
  final int maxRetries;
  final int retryDelaySeconds;
  final DateTime? lastSuccessAt;
  final String? lastSuccessMessage;

  const WebDavConfig({
    this.enabled = false,
    this.serverUrl = '',
    this.remoteFolder = defaultRemoteFolder,
    this.username = '',
    this.password = '',
    this.wifiOnly = false,
    this.uploadAudio = true,
    this.uploadJson = true,
    this.uploadRavenSelections = true,
    this.packageAsChehakZip = true,
    this.maxRetries = 3,
    this.retryDelaySeconds = 10,
    this.lastSuccessAt,
    this.lastSuccessMessage,
  });

  bool get uploadMetadata => uploadJson || uploadRavenSelections;

  bool get isConfigured =>
      serverUrl.trim().isNotEmpty &&
      (serverUrl.startsWith('http://') || serverUrl.startsWith('https://'));

  WebDavConfig copyWith({
    bool? enabled,
    String? serverUrl,
    String? remoteFolder,
    String? username,
    String? password,
    bool? wifiOnly,
    bool? uploadAudio,
    bool? uploadJson,
    bool? uploadRavenSelections,
    bool? packageAsChehakZip,
    int? maxRetries,
    int? retryDelaySeconds,
    DateTime? lastSuccessAt,
    String? lastSuccessMessage,
  }) {
    return WebDavConfig(
      enabled: enabled ?? this.enabled,
      serverUrl: serverUrl ?? this.serverUrl,
      remoteFolder: remoteFolder ?? this.remoteFolder,
      username: username ?? this.username,
      password: password ?? this.password,
      wifiOnly: wifiOnly ?? this.wifiOnly,
      uploadAudio: uploadAudio ?? this.uploadAudio,
      uploadJson: uploadJson ?? this.uploadJson,
      uploadRavenSelections:
          uploadRavenSelections ?? this.uploadRavenSelections,
      packageAsChehakZip: packageAsChehakZip ?? this.packageAsChehakZip,
      maxRetries: maxRetries ?? this.maxRetries,
      retryDelaySeconds: retryDelaySeconds ?? this.retryDelaySeconds,
      lastSuccessAt: lastSuccessAt ?? this.lastSuccessAt,
      lastSuccessMessage: lastSuccessMessage ?? this.lastSuccessMessage,
    );
  }
}
