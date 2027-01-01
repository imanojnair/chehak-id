<p align="center">
  <img src="docs/chehak_logo.png" alt="Chehak ID logo" width="84" />
</p>

<h1 align="center">Chehak <em>ID</em></h1>

<p align="center">
  <strong>Offline-first acoustic bird identification for Android.</strong><br/>
  Know every bird singing around you &mdash; on-device AI, no account, no ads, no tracking.
</p>

<p align="center">
  <a href="https://theluminair.github.io/chehak-id/">Landing Page</a> &middot;
  <a href="https://theluminair.github.io/chehak-id/privacy-policy.html">Privacy Policy</a> &middot;
  <a href="https://github.com/theluminair/chehak-id/issues">Feedback</a>
</p>

---

## Inside Chehak ID

| Identify | Live Spectrogram | Explore & Life List | Session Summary |
| :---: | :---: | :---: | :---: |
| <img src="docs/screenshots/identify.png" alt="Identify screen" width="210" /> | <img src="docs/screenshots/live.png" alt="Live spectrogram screen" width="210" /> | <img src="docs/screenshots/explore.png" alt="Explore screen" width="210" /> | <img src="docs/screenshots/session-summary.png" alt="Session summary screen" width="210" /> |

---

## Features

- **Live ID** — Real-time on-device bird recognition with a dark-botanical 0–16 kHz spectrogram, live detection markers, and persistent background monitoring.
- **Auto ID Scheduling** — Run unattended listening windows anchored to local sunrise and sunset, custom clock times, or continuous capture with battery-saver duty cycles.
- **File ID Import** — Analyze saved `WAV`, `MP3`, `M4A`, `AAC`, `OGG`, and `FLAC` recordings offline with selectable window overlap, custom dates, and GPS overrides.
- **Explore & Persistent Life List** — Browse birds expected right now, this month, or all year, grouped by rarity tiers. Discovered species, counts, peak confidence, and last-seen GPS persist even if original sessions are deleted.
- **Field Log & Playback** — Switch between *Species* and *Timeline* views, play back boosted audio clips, view session weather snapshots, and open direct **eBird**, **Wikipedia**, or **iNaturalist** links.
- **Optional WebDAV Backup** — Keep everything strictly on-device, or automatically sync sessions and audio clips to your own self-hosted WebDAV server with encrypted credential storage.

## Themes

Three calm, botanical palettes built for bright daylight and quiet nights:

- **Chehak** — Light sage paper & forest emerald *(default)*
- **Iris** — Warm parchment & golden amber
- **Dark Forest** — Deep pine night mode

## Private by Design

- **On-device AI**: All audio analysis runs locally on your phone with bundled BirdNET+ models (`V3.0.1 Global 12K` & `Geomodel V4.0 Global 17K`).
- **No account, no ads, no tracking SDKs**: Recordings never leave your device unless you explicitly export a clip or configure your own WebDAV server.
- **Optional online lookups**: Weather snapshots (Open-Meteo) and open-license bird photos (Wikimedia Commons / Wikipedia) are fetched only when online and cached locally.

Read the full details in the [Privacy Policy](https://theluminair.github.io/chehak-id/privacy-policy.html).

---

## Build & Development

**Requirements:** Flutter SDK (Dart `^3.14`), Android SDK (API 36+), JDK 17.

```bash
# Install dependencies
flutter pub get

# Static analysis & tests
flutter analyze
flutter test

# Run on a connected Android device or emulator
flutter run

# Build signed release Android App Bundle (requires android/key.properties)
flutter build appbundle --release
```

> Release signing expects `android/key.properties` and `android/app/upload-keystore.jks` (both gitignored). Without them, release builds fall back to debug signing.

---

<p align="center">
  Created with ❤️ for bird lovers everywhere &middot; <strong>Manoj Nair</strong>
</p>
