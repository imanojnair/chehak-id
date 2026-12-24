import 'package:geolocator/geolocator.dart';

class LocationResult {
  final double latitude;
  final double longitude;
  final double? accuracyMeters;
  final String source;

  const LocationResult({
    required this.latitude,
    required this.longitude,
    this.accuracyMeters,
    required this.source,
  });
}

class LocationService {
  Future<LocationPermission> checkPermission() => Geolocator.checkPermission();

  Future<LocationPermission> requestPermission() =>
      Geolocator.requestPermission();

  Future<LocationResult?> getCurrentLocation() async {
    final serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) return null;

    // Permissions are requested up front at app launch; only check here so
    // later GPS/weather refreshes never trigger staggered prompts.
    final permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied ||
        permission == LocationPermission.deniedForever) {
      return null;
    }

    try {
      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 8),
        ),
      );
      return LocationResult(
        latitude: pos.latitude,
        longitude: pos.longitude,
        accuracyMeters: pos.accuracy,
        source: 'GPS',
      );
    } catch (_) {
      final last = await Geolocator.getLastKnownPosition();
      if (last == null) return null;
      return LocationResult(
        latitude: last.latitude,
        longitude: last.longitude,
        accuracyMeters: last.accuracy,
        source: 'Last Known',
      );
    }
  }
}
