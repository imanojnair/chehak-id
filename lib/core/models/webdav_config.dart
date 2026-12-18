class WebDavConfig {
  final bool enabled;
  final String serverUrl;
  final String remoteFolder;
  final String username;
  final String password;
  final bool wifiOnly;
  final bool uploadAudio;
  final bool uploadMetadata;
  final bool packageAsChehakZip;
  final int maxRetries;
  final int retryDelaySeconds;
  final DateTime? lastSuccessAt;
  final String? lastSuccessMessage;

  const WebDavConfig({
    this.enabled = false,
    this.serverUrl = '',
    this.remoteFolder = '/Chehak/incoming',
    this.username = '',
    this.password = '',
    this.wifiOnly = false,
    this.uploadAudio = true,
    this.uploadMetadata = true,
    this.packageAsChehakZip = true,
    this.maxRetries = 3,
    this.retryDelaySeconds = 10,
    this.lastSuccessAt,
    this.lastSuccessMessage,
  });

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
    bool? uploadMetadata,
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
      uploadMetadata: uploadMetadata ?? this.uploadMetadata,
      packageAsChehakZip: packageAsChehakZip ?? this.packageAsChehakZip,
      maxRetries: maxRetries ?? this.maxRetries,
      retryDelaySeconds: retryDelaySeconds ?? this.retryDelaySeconds,
      lastSuccessAt: lastSuccessAt ?? this.lastSuccessAt,
      lastSuccessMessage: lastSuccessMessage ?? this.lastSuccessMessage,
    );
  }
}
