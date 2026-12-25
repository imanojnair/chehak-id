import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:chehak_app/services/bird_thumbnail_service.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

Future<void> _waitFor(bool Function() predicate) async {
  for (var i = 0; i < 200 && !predicate(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  expect(predicate(), isTrue);
}

void main() {
  test('pickThumbnailUrl chooses a small thumbnail instead of medium', () {
    expect(
      BirdThumbnailService.pickThumbnailUrl({
        'square_url': 'https://inaturalist-open-data.s3.amazonaws.com/photos/1/square.jpg',
        'medium_url': 'https://inaturalist-open-data.s3.amazonaws.com/photos/1/medium.jpg',
      }),
      'https://inaturalist-open-data.s3.amazonaws.com/photos/1/small.jpg',
    );
    expect(
      BirdThumbnailService.pickThumbnailUrl({
        'small_url': 'https://static.inaturalist.org/photos/2/small.jpg',
      }),
      'https://static.inaturalist.org/photos/2/small.jpg',
    );
    expect(
      BirdThumbnailService.pickThumbnailUrl({
        'thumb_url': 'https://static.inaturalist.org/photos/3/thumb.jpg',
      }),
      'https://static.inaturalist.org/photos/3/thumb.jpg',
    );
    expect(
      BirdThumbnailService.pickThumbnailUrl({
        'medium_url': 'https://static.inaturalist.org/photos/4/medium.jpg',
      }),
      'https://static.inaturalist.org/photos/4/small.jpg',
    );
    expect(BirdThumbnailService.pickThumbnailUrl(null), isNull);
  });

  test(
    'resizePhotoUrl preserves query string and only resizes known sizes',
    () {
      expect(
        BirdThumbnailService.resizePhotoUrl(
          'https://static.inaturalist.org/photos/9/square.jpg?1234',
          'small',
        ),
        'https://static.inaturalist.org/photos/9/small.jpg?1234',
      );
      expect(
        BirdThumbnailService.resizePhotoUrl(
          'https://example.com/photo/unknown.jpg',
          'small',
        ),
        isNull,
      );
    },
  );

  test('fetches once on Wi-Fi and saves the thumbnail locally', () async {
    final tempDir = await Directory.systemTemp.createTemp('chehak-thumb-');
    addTearDown(() => tempDir.delete(recursive: true));
    final connectivity = StreamController<List<ConnectivityResult>>.broadcast();
    addTearDown(connectivity.close);

    var apiCalls = 0;
    var imageCalls = 0;
    String? imageUrl;
    final client = MockClient((request) async {
      if (request.url.host == 'api.inaturalist.org') {
        apiCalls++;
        expect(request.url.queryParameters['q'], 'Turdus migratorius');
        return http.Response(
          jsonEncode({
            'results': [
              {
                'name': 'Turdus migratorius',
                'default_photo': {
                  'square_url':
                      'https://static.inaturalist.org/photos/1/square.jpg',
                  'medium_url':
                      'https://static.inaturalist.org/photos/1/medium.jpg',
                },
              },
            ],
          }),
          200,
        );
      }
      imageCalls++;
      imageUrl = request.url.toString();
      return http.Response.bytes([1, 2, 3, 4], 200);
    });

    final service = BirdThumbnailService(
      client: client,
      directoryProvider: () async => tempDir,
      connectivityCheck: () async => [ConnectivityResult.wifi],
      connectivityChanges: connectivity.stream,
    );
    addTearDown(service.dispose);

    service.requestThumbnail('Turdus migratorius');
    await _waitFor(() => service.cachedFileFor('Turdus migratorius') != null);
    final file = service.cachedFileFor('Turdus migratorius')!;
    expect(await file.readAsBytes(), [1, 2, 3, 4]);
    expect(file.path, endsWith('turdus_migratorius.jpg'));
    expect(imageUrl, 'https://static.inaturalist.org/photos/1/small.jpg');

    // Repeated requests and cards do not download the species again.
    service.requestThumbnail('Turdus migratorius');
    service.requestThumbnail('Turdus migratorius');
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(apiCalls, 1);
    expect(imageCalls, 1);
  });

  test('fetches pending species when connectivity returns on Wi-Fi or mobile', () async {
    final tempDir = await Directory.systemTemp.createTemp('chehak-thumb-');
    addTearDown(() => tempDir.delete(recursive: true));
    final connectivity = StreamController<List<ConnectivityResult>>.broadcast();
    addTearDown(connectivity.close);

    var apiCalls = 0;
    var imageCalls = 0;
    final client = MockClient((request) async {
      if (request.url.host == 'api.inaturalist.org') {
        apiCalls++;
        return http.Response(
          jsonEncode({
            'results': [
              {
                'name': 'Corvus corax',
                'default_photo': {
                  'square_url':
                      'https://static.inaturalist.org/photos/5/square.jpg',
                },
              },
            ],
          }),
          200,
        );
      }
      imageCalls++;
      return http.Response.bytes([9, 8, 7], 200);
    });

    final service = BirdThumbnailService(
      client: client,
      directoryProvider: () async => tempDir,
      connectivityCheck: () async => [ConnectivityResult.none],
      connectivityChanges: connectivity.stream,
    );
    addTearDown(service.dispose);

    service.requestThumbnail('Corvus corax');
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(apiCalls, 0);
    expect(imageCalls, 0);
    expect(service.cachedFileFor('Corvus corax'), isNull);

    connectivity.add([ConnectivityResult.mobile]);
    await _waitFor(() => service.cachedFileFor('Corvus corax') != null);
    expect(apiCalls, 1);
    expect(imageCalls, 1);
    expect(
      service.cachedFileFor('Corvus corax')!.path,
      endsWith('corvus_corax.jpg'),
    );
  });

  test('fetches over mobile data and uses disk cache offline', () async {
    final tempDir = await Directory.systemTemp.createTemp('chehak-thumb-');
    addTearDown(() => tempDir.delete(recursive: true));
    final cached = File('${tempDir.path}/turdus_migratorius.jpg');
    await cached.writeAsBytes([4, 3, 2, 1]);
    final connectivity = StreamController<List<ConnectivityResult>>.broadcast();
    addTearDown(connectivity.close);

    var apiCalls = 0;
    var imageCalls = 0;
    final client = MockClient((request) async {
      if (request.url.host == 'api.inaturalist.org') {
        apiCalls++;
        return http.Response(
          jsonEncode({
            'results': [
              {
                'name': 'Corvus corax',
                'default_photo': {
                  'square_url':
                      'https://static.inaturalist.org/photos/5/square.jpg',
                },
              },
            ],
          }),
          200,
        );
      }
      imageCalls++;
      return http.Response.bytes([7, 8, 9], 200);
    });

    final service = BirdThumbnailService(
      client: client,
      directoryProvider: () async => tempDir,
      connectivityCheck: () async => [ConnectivityResult.mobile],
      connectivityChanges: connectivity.stream,
    );
    addTearDown(service.dispose);

    service.requestThumbnail('Turdus migratorius');
    await _waitFor(() => service.cachedFileFor('Turdus migratorius') != null);
    expect(await cached.readAsBytes(), [4, 3, 2, 1]);
    expect(apiCalls, 0);
    expect(imageCalls, 0);

    service.requestThumbnail('Corvus corax');
    await _waitFor(() => service.cachedFileFor('Corvus corax') != null);
    expect(apiCalls, 1);
    expect(imageCalls, 1);
    expect(
      await service.cachedFileFor('Corvus corax')!.readAsBytes(),
      [7, 8, 9],
    );
  });

  test('leaves species without an iNaturalist photo as unavailable', () async {
    final tempDir = await Directory.systemTemp.createTemp('chehak-thumb-');
    addTearDown(() => tempDir.delete(recursive: true));
    final connectivity = StreamController<List<ConnectivityResult>>.broadcast();
    addTearDown(connectivity.close);

    var apiCalls = 0;
    final client = MockClient((request) async {
      apiCalls++;
      return http.Response(jsonEncode({'results': []}), 200);
    });

    final service = BirdThumbnailService(
      client: client,
      directoryProvider: () async => tempDir,
      connectivityCheck: () async => [ConnectivityResult.wifi],
      connectivityChanges: connectivity.stream,
    );
    addTearDown(service.dispose);

    service.requestThumbnail('Imaginary birdus');
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(apiCalls, 1);
    expect(service.cachedFileFor('Imaginary birdus'), isNull);

    service.requestThumbnail('Imaginary birdus');
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(apiCalls, 1);
  });
}
