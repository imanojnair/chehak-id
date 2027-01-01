class BirdSpeciesLabel {
  final int index;
  final String raw;
  final String scientificName;
  final String commonName;
  final String? birdnetId;
  final String? taxonGroup;
  final String? inatId;
  final String? ebirdCode;

  const BirdSpeciesLabel({
    required this.index,
    required this.raw,
    required this.scientificName,
    required this.commonName,
    this.birdnetId,
    this.taxonGroup,
    this.inatId,
    this.ebirdCode,
  });

  factory BirdSpeciesLabel.parse(int index, String line) {
    final trimmed = line.trim();
    final sep = trimmed.indexOf('_');
    if (sep < 0) {
      return BirdSpeciesLabel(
        index: index,
        raw: trimmed,
        scientificName: trimmed,
        commonName: trimmed,
      );
    }
    final sci = trimmed.substring(0, sep).trim();
    final common = trimmed.substring(sep + 1).trim();
    return BirdSpeciesLabel(
      index: index,
      raw: trimmed,
      scientificName: sci,
      commonName: common.isEmpty ? sci : common,
    );
  }

  /// Constructs a label from parsed BirdNET+ V3.0.1 CSV columns:
  /// `[ix, birdnet_id, scientific_name, common_name, taxon_group, inat_id, ebird_code, ...]`.
  factory BirdSpeciesLabel.fromCsvColumns(int index, List<String> cols) {
    final birdnetId = cols.length > 1 ? cols[1].trim() : '';
    final sci = cols.length > 2 ? cols[2].trim() : '';
    final common = cols.length > 3 ? cols[3].trim() : '';
    final taxon = cols.length > 4 ? cols[4].trim() : '';
    final inatId = cols.length > 5 ? cols[5].trim() : '';
    final ebirdCode = cols.length > 6 ? cols[6].trim() : '';
    final resolvedSci = sci.isNotEmpty ? sci : birdnetId;
    final resolvedCommon = common.isNotEmpty ? common : resolvedSci;
    return BirdSpeciesLabel(
      index: index,
      raw: '${resolvedSci}_$resolvedCommon',
      scientificName: resolvedSci,
      commonName: resolvedCommon,
      birdnetId: birdnetId.isEmpty ? null : birdnetId,
      taxonGroup: taxon.isEmpty ? null : taxon,
      inatId: inatId.isEmpty ? null : inatId,
      ebirdCode: ebirdCode.isEmpty ? null : ebirdCode,
    );
  }
}

class BirdDetection {
  final String id;
  final String sessionId;
  final String? cycleId;
  final int labelIndex;
  final String scientificName;
  final String commonName;
  final double confidence;
  final double rawConfidence;
  final double? geoScore;
  final DateTime timestamp;
  final double offsetSeconds;
  final double? latitude;
  final double? longitude;
  final double? gpsAccuracyMeters;
  final String? clipPath;

  const BirdDetection({
    required this.id,
    required this.sessionId,
    this.cycleId,
    required this.labelIndex,
    required this.scientificName,
    required this.commonName,
    required this.confidence,
    required this.rawConfidence,
    this.geoScore,
    required this.timestamp,
    required this.offsetSeconds,
    this.latitude,
    this.longitude,
    this.gpsAccuracyMeters,
    this.clipPath,
  });

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'session_id': sessionId,
      'cycle_id': cycleId,
      'label_index': labelIndex,
      'scientific_name': scientificName,
      'common_name': commonName,
      'confidence': confidence,
      'raw_confidence': rawConfidence,
      'geo_score': geoScore,
      'timestamp': timestamp.millisecondsSinceEpoch,
      'offset_seconds': offsetSeconds,
      'latitude': latitude,
      'longitude': longitude,
      'gps_accuracy_meters': gpsAccuracyMeters,
      'clip_path': clipPath,
    };
  }

  factory BirdDetection.fromMap(Map<String, dynamic> map) {
    return BirdDetection(
      id: map['id'] as String,
      sessionId: map['session_id'] as String,
      cycleId: map['cycle_id'] as String?,
      labelIndex: (map['label_index'] as num).toInt(),
      scientificName: map['scientific_name'] as String,
      commonName: map['common_name'] as String,
      confidence: (map['confidence'] as num).toDouble(),
      rawConfidence: (map['raw_confidence'] as num?)?.toDouble() ??
          (map['confidence'] as num).toDouble(),
      geoScore: (map['geo_score'] as num?)?.toDouble(),
      timestamp: DateTime.fromMillisecondsSinceEpoch(
        (map['timestamp'] as num).toInt(),
      ),
      offsetSeconds: (map['offset_seconds'] as num).toDouble(),
      latitude: (map['latitude'] as num?)?.toDouble(),
      longitude: (map['longitude'] as num?)?.toDouble(),
      gpsAccuracyMeters: (map['gps_accuracy_meters'] as num?)?.toDouble(),
      clipPath: map['clip_path'] as String?,
    );
  }

  Map<String, dynamic> toJsonExport() {
    return {
      'id': id,
      if (cycleId != null) 'cycleId': cycleId,
      'scientificName': scientificName,
      'commonName': commonName,
      'confidence': double.parse(confidence.toStringAsFixed(4)),
      'rawConfidence': double.parse(rawConfidence.toStringAsFixed(4)),
      'geoScore':
          geoScore == null ? null : double.parse(geoScore!.toStringAsFixed(4)),
      'timestampIso': timestamp.toUtc().toIso8601String(),
      'offsetSeconds': double.parse(offsetSeconds.toStringAsFixed(2)),
      'latitude': latitude,
      'longitude': longitude,
      'gpsAccuracyMeters': gpsAccuracyMeters,
    };
  }
}
