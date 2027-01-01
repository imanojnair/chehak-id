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

http.Response _wikiLeadResponse(String title, String? pageImage) {
  return http.Response(
    jsonEncode({
      'query': {
        'pages': [
          {
            'title': title,
            'pageimage': ?pageImage,
          },
        ],
      },
    }),
    200,
  );
}

http.Response _commonsFileResponse({
  required String title,
  required String thumbUrl,
  required String license,
  String artist = '<a href="//commons.wikimedia.org/wiki/User:Drashokk">Drashokk</a>',
  String mime = 'image/jpeg',
  String restrictions = '',
}) {
  return http.Response(
    jsonEncode({
      'query': {
        'pages': [
          {
            'title': title,
            'imageinfo': [
              {
                'mime': mime,
                'thumburl': thumbUrl,
                'url': thumbUrl,
                'extmetadata': {
                  'LicenseShortName': {'value': license},
                  'Artist': {'value': artist},
                  'Restrictions': {'value': restrictions},
                },
              },
            ],
          },
        ],
      },
    }),
    200,
  );
}

void main() {
  test('isLicenseAllowed accepts open licenses and rejects NC/ARR/null', () {
    expect(BirdThumbnailService.isLicenseAllowed('CC BY 4.0'), isTrue);
    expect(BirdThumbnailService.isLicenseAllowed('CC BY-SA 4.0'), isTrue);
    expect(BirdThumbnailService.isLicenseAllowed('cc-by'), isTrue);
    expect(BirdThumbnailService.isLicenseAllowed('CC0'), isTrue);
    expect(BirdThumbnailService.isLicenseAllowed('Public domain'), isTrue);

    expect(BirdThumbnailService.isLicenseAllowed(null), isFalse);
    expect(BirdThumbnailService.isLicenseAllowed(''), isFalse);
    expect(BirdThumbnailService.isLicenseAllowed('CC BY-NC 4.0'), isFalse);
    expect(BirdThumbnailService.isLicenseAllowed('cc-by-nc-sa'), isFalse);
    expect(BirdThumbnailService.isLicenseAllowed('Non-commercial'), isFalse);
    expect(BirdThumbnailService.isLicenseAllowed('All Rights Reserved'), isFalse);
    expect(BirdThumbnailService.isLicenseAllowed('fair use'), isFalse);
    expect(BirdThumbnailService.isLicenseAllowed('arr'), isFalse);
  });

  test('isLikelyPhotoFileName filters maps, diagrams, and vectors', () {
    expect(
      BirdThumbnailService.isLikelyPhotoFileName(
        'Indian_paradise_flycatcher_(2018).jpg',
      ),
      isTrue,
    );
    expect(
      BirdThumbnailService.isLikelyPhotoFileName('Turdus_migratorius.png'),
      isTrue,
    );
    expect(
      BirdThumbnailService.isLikelyPhotoFileName('Turdus_range_map.jpg'),
      isFalse,
    );
    expect(
      BirdThumbnailService.isLikelyPhotoFileName('Species_distribution.png'),
      isFalse,
    );
    expect(
      BirdThumbnailService.isLikelyPhotoFileName('Bird_icon.svg'),
      isFalse,
    );
  });

  test('stripHtml removes anchor tags and decodes entities', () {
    expect(
      BirdThumbnailService.stripHtml(
        '<a href="//commons.wikimedia.org/wiki/User:Drashokk">Drashokk</a> &amp; Co.',
      ),
      'Drashokk & Co.',
    );
  });

  test('resolves Wikipedia lead image + Wikimedia Commons metadata', () async {
    final tempDir = await Directory.systemTemp.createTemp('chehak-thumb-');
    addTearDown(() => tempDir.delete(recursive: true));
    final connectivity = StreamController<List<ConnectivityResult>>.broadcast();
    addTearDown(connectivity.close);

    var apiCalls = 0;
    var imageCalls = 0;
    String? downloadedUrl;
    final client = MockClient((request) async {
      if (request.url.host == 'en.wikipedia.org') {
        apiCalls++;
        expect(request.url.queryParameters['titles'], 'Terpsiphone paradisi');
        return _wikiLeadResponse(
          'Indian paradise flycatcher',
          'Indian_paradise_flycatcher_(2018).jpg',
        );
      }
      if (request.url.host == 'commons.wikimedia.org') {
        apiCalls++;
        expect(
          request.url.queryParameters['titles'],
          'File:Indian_paradise_flycatcher_(2018).jpg',
        );
        return _commonsFileResponse(
          title: 'File:Indian paradise flycatcher (2018).jpg',
          thumbUrl: 'https://thumb.wikimedia.org/wikipedia/commons/flycatcher.jpg',
          license: 'CC BY-SA 4.0',
        );
      }
      imageCalls++;
      downloadedUrl = request.url.toString();
      return http.Response.bytes([1, 2, 3, 4], 200);
    });

    final service = BirdThumbnailService(
      client: client,
      directoryProvider: () async => tempDir,
      connectivityCheck: () async => [ConnectivityResult.wifi],
      connectivityChanges: connectivity.stream,
    );
    addTearDown(service.dispose);

    service.requestThumbnail('Terpsiphone paradisi');
    await _waitFor(() => service.cachedFileFor('Terpsiphone paradisi') != null);
    expect(
      downloadedUrl,
      'https://thumb.wikimedia.org/wikipedia/commons/flycatcher.jpg',
    );
    final attr = service.attributionFor('Terpsiphone paradisi');
    expect(attr, isNotNull);
    expect(attr!.licenseCode, 'CC BY-SA 4.0');
    expect(attr.displayText, 'Drashokk (CC BY-SA 4.0) · Wikimedia Commons');

    // Repeated requests do not download again.
    service.requestThumbnail('Terpsiphone paradisi');
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(apiCalls, 2);
    expect(imageCalls, 1);
  });

  test('falls back to Commons search and skips maps/NC photos', () async {
    final tempDir = await Directory.systemTemp.createTemp('chehak-thumb-');
    addTearDown(() => tempDir.delete(recursive: true));
    final connectivity = StreamController<List<ConnectivityResult>>.broadcast();
    addTearDown(connectivity.close);

    final client = MockClient((request) async {
      if (request.url.host == 'en.wikipedia.org') {
        return _wikiLeadResponse('Corvus corax', null);
      }
      if (request.url.host == 'commons.wikimedia.org') {
        return http.Response(
          jsonEncode({
            'query': {
              'pages': [
                {
                  'title': 'File:Corvus_corax_map.jpg',
                  'imageinfo': [
                    {
                      'mime': 'image/jpeg',
                      'thumburl': 'https://thumb.wikimedia.org/map.jpg',
                      'extmetadata': {
                        'LicenseShortName': {'value': 'CC BY 4.0'},
                        'Artist': {'value': 'Mapper'},
                      },
                    },
                  ],
                },
                {
                  'title': 'File:Corvus_corax_nc.jpg',
                  'imageinfo': [
                    {
                      'mime': 'image/jpeg',
                      'thumburl': 'https://thumb.wikimedia.org/nc.jpg',
                      'extmetadata': {
                        'LicenseShortName': {'value': 'CC BY-NC 4.0'},
                        'Artist': {'value': 'NonComm'},
                      },
                    },
                  ],
                },
                {
                  'title': 'File:Corvus_corax_photo.jpg',
                  'imageinfo': [
                    {
                      'mime': 'image/jpeg',
                      'thumburl': 'https://thumb.wikimedia.org/raven.jpg',
                      'extmetadata': {
                        'LicenseShortName': {'value': 'CC BY 4.0'},
                        'Artist': {'value': 'Jane Birder'},
                      },
                    },
                  ],
                },
              ],
            },
          }),
          200,
        );
      }
      expect(request.url.toString(), 'https://thumb.wikimedia.org/raven.jpg');
      return http.Response.bytes([9, 8, 7], 200);
    });

    final service = BirdThumbnailService(
      client: client,
      directoryProvider: () async => tempDir,
      connectivityCheck: () async => [ConnectivityResult.mobile],
      connectivityChanges: connectivity.stream,
    );
    addTearDown(service.dispose);

    service.requestThumbnail('Corvus corax');
    await _waitFor(() => service.cachedFileFor('Corvus corax') != null);
    expect(
      service.attributionFor('Corvus corax')!.displayText,
      'Jane Birder (CC BY 4.0) · Wikimedia Commons',
    );
  });

  test('evicts legacy non-Wikimedia cached images and refetches cleanly', () async {
    final tempDir = await Directory.systemTemp.createTemp('chehak-thumb-');
    addTearDown(() => tempDir.delete(recursive: true));
    final legacyImg = File('${tempDir.path}/passer_domesticus.jpg');
    await legacyImg.writeAsBytes([1, 1, 1]);
    await File('${tempDir.path}/attributions.json').writeAsString(
      jsonEncode({
        'passer_domesticus': {
          'license_code': 'cc-by-nc',
          'attribution': '(c) Old User (CC BY-NC)',
        },
      }),
    );

    final connectivity = StreamController<List<ConnectivityResult>>.broadcast();
    addTearDown(connectivity.close);

    final client = MockClient((request) async {
      if (request.url.host == 'en.wikipedia.org') {
        return _wikiLeadResponse('House sparrow', 'House_sparrow.jpg');
      }
      if (request.url.host == 'commons.wikimedia.org') {
        return _commonsFileResponse(
          title: 'File:House sparrow.jpg',
          thumbUrl: 'https://thumb.wikimedia.org/sparrow.jpg',
          license: 'CC0',
          artist: 'Alex Commons',
        );
      }
      return http.Response.bytes([5, 6, 7], 200);
    });

    final service = BirdThumbnailService(
      client: client,
      directoryProvider: () async => tempDir,
      connectivityCheck: () async => [ConnectivityResult.wifi],
      connectivityChanges: connectivity.stream,
    );
    addTearDown(service.dispose);

    service.requestThumbnail('Passer domesticus');
    await _waitFor(
      () => service.attributionFor('Passer domesticus')?.source == 'wikimedia',
    );
    expect(
      await service.cachedFileFor('Passer domesticus')!.readAsBytes(),
      [5, 6, 7],
    );
    expect(
      service.attributionFor('Passer domesticus')!.licenseCode,
      'CC0',
    );
  });

  test('persists and reloads Wikimedia attribution metadata offline', () async {
    final tempDir = await Directory.systemTemp.createTemp('chehak-thumb-');
    addTearDown(() => tempDir.delete(recursive: true));
    final connectivity1 = StreamController<List<ConnectivityResult>>.broadcast();
    addTearDown(connectivity1.close);

    final firstService = BirdThumbnailService(
      client: MockClient((request) async {
        if (request.url.host == 'en.wikipedia.org') {
          return _wikiLeadResponse('House sparrow', 'House_sparrow.jpg');
        }
        if (request.url.host == 'commons.wikimedia.org') {
          return _commonsFileResponse(
            title: 'File:House sparrow.jpg',
            thumbUrl: 'https://thumb.wikimedia.org/sparrow.jpg',
            license: 'CC BY 4.0',
            artist: 'Alex Commons',
          );
        }
        return http.Response.bytes([5, 6, 7], 200);
      }),
      directoryProvider: () async => tempDir,
      connectivityCheck: () async => [ConnectivityResult.wifi],
      connectivityChanges: connectivity1.stream,
    );
    firstService.requestThumbnail('Passer domesticus');
    await _waitFor(() => firstService.cachedFileFor('Passer domesticus') != null);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    firstService.dispose();

    final connectivity2 = StreamController<List<ConnectivityResult>>.broadcast();
    addTearDown(connectivity2.close);
    var apiCalls = 0;
    final secondService = BirdThumbnailService(
      client: MockClient((_) async {
        apiCalls++;
        return http.Response('', 500);
      }),
      directoryProvider: () async => tempDir,
      connectivityCheck: () async => [ConnectivityResult.none],
      connectivityChanges: connectivity2.stream,
    );
    addTearDown(secondService.dispose);

    secondService.requestThumbnail('Passer domesticus');
    await _waitFor(
      () => secondService.cachedFileFor('Passer domesticus') != null,
    );
    expect(apiCalls, 0);
    expect(
      secondService.attributionFor('Passer domesticus')!.displayText,
      'Alex Commons (CC BY 4.0) · Wikimedia Commons',
    );
  });

  test('BirdPhotoAttribution formats without duplicating license', () {
    expect(
      const BirdPhotoAttribution(
        licenseCode: 'CC BY-SA 4.0',
        attribution: 'Alice (CC BY-SA 4.0)',
      ).displayText,
      'Alice (CC BY-SA 4.0) · Wikimedia Commons',
    );
    expect(
      const BirdPhotoAttribution(
        licenseCode: 'CC0',
        attribution: 'Bob (public domain)',
      ).displayText,
      'Bob (public domain) · Wikimedia Commons',
    );
    expect(
      const BirdPhotoAttribution(
        licenseCode: 'CC BY 4.0',
        attribution: '',
      ).displayText,
      'Photo (CC BY 4.0) via Wikimedia Commons',
    );
  });
}
