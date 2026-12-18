# Chehak ID — Performance Audit

Scope: static review of the Dart/Flutter hot paths (audio capture → resampling → BirdNET inference → persistence → WebDAV, plus the live/scheduled UI, settings persistence, and file analysis). Findings are from code inspection; no on-device profile was captured. Priorities reflect expected impact on jank, memory, battery/thermal load, and reliability during long unattended runs.

---

## TL;DR — top 6 things to fix

| # | Problem | Where | Impact |
|---|---------|-------|--------|
| 1 | Entire sessions/cycles (raw PCM, then float, then resampled float, then PCM again) are buffered in RAM | `lib/state/app_providers.dart:468,666-668,900-920`, `lib/services/scheduler_service.dart:158,217-228` | **OOM / GC thrash / multi-second freezes.** 48 kHz mono PCM16 = ~5.8 MB/min (~346 MB/hour). An overnight Live ID session can exceed 2 GB. |
| 2 | Every new detection triggers a full settings save + root rebuild + Geo-model inference + weather HTTP request | `lib/state/app_providers.dart:822-829,140-147`, `lib/services/settings_storage.dart:209-285`, `lib/state/app_providers.dart:170-193`, `lib/app.dart:19-20` | Jank spikes and needless network/TFLite work **every time a bird is detected**. |
| 3 | Scheduled cycles record the whole cycle in RAM, then convert/analyze/encode/upload it synchronously on the UI isolate after recording stops | `lib/services/scheduler_service.dart:158-369`, `lib/state/app_providers.dart:1155-1342` | UI frozen for tens of seconds after each cycle; next cycle is delayed; peak memory ~150 MB for a 5-min cycle, ~450 MB for 15-min. |
| 4 | Settings sliders/text fields write all SharedPreferences keys on every tick/keystroke and rebuild the 2,245-line Settings screen (also hidden at 20 Hz while Live is running) | `lib/ui/screens/settings_screen.dart:618,627,824,850,875,900`, `lib/ui/screens/scheduled_screen.dart:134-149,438`, `lib/services/settings_storage.dart:209-285,335-363` | Dragging a slider = dozens of platform-channel writes + full-screen rebuilds per frame. |
| 5 | Main-isolate post-processing loops over all ~12k labels per inference window with string allocations; spectrogram FFT + painting also run on UI isolate at 20 Hz | `lib/services/birdnet_service.dart:324-360,487-524`, `lib/services/spectrogram_service.dart:19-43`, `lib/ui/widgets/spectrogram_widget.dart:176-221` | Sustained CPU load on the UI thread during Live ID, visible jank and contention with the inference worker. |
| 6 | WebDAV reads whole files into memory, builds ZIPs on the UI isolate, and is awaited inside the scheduled cycle loop | `lib/services/webdav_service.dart:147-191,219-258,475-543`, `lib/services/scheduler_service.dart:342-360` | Memory spikes uploading long recordings; network stalls delay next cycle. |

---

## P0 — Critical

### P0-1. Unbounded in-memory audio accumulation (Live ID + Auto ID)

**Evidence**

- Live ID always allocates `_sessionPcm = BytesBuilder()` (`app_providers.dart:468`) and appends converted PCM16 every chunk (`app_providers.dart:666-668`). This happens regardless of `recordingMode`; for `clipsOnly` and `metadataOnly` the buffer is silently thrown away at stop (`app_providers.dart:900-920`). For `fullAndClips`, `_sessionPcm.takeBytes()` typically copies the whole buffer once more before writing.
- Per second of Live audio on the UI isolate: PCM16→Float32 conversion, 48→32 kHz linear resample, DC-removal copy, Float32→PCM16 conversion for the session buffer, plus spectrogram. That is several million interpreted per-sample operations per second, and allocations every chunk.
- Scheduled Auto ID buffers the **entire cycle** as PCM16 (`scheduler_service.dart:158,178`). At stop it materialises `rawPcmBytes`, then `rawFloats` at 48 kHz, then `floatSamples` at 32 kHz, then re-encodes `pcmBytes` (`scheduler_service.dart:217-228`). For a 5-minute cycle that is ~28.8 MB + ~57.6 MB + ~38.4 MB + ~19.2 MB live at once; a 15-minute cycle is ~5× that.
- `WavUtils.float32ToPcm16Bytes` / `pcm16BytesToFloat32` (`wav_utils.dart:319-338`) use per-sample `clamp`/`round`/`ByteData.getInt16`.

**Consequences**

- Memory grows linearly with session/cycle length; overnight runs are at high risk of OOM or Android LMK kill (and an interrupted session loses everything not persisted).
- GC pressure and UI-isolate CPU cause dropped audio chunks and input latency.
- Wasted CPU/memory in `clipsOnly` and `metadataOnly` modes (notably the mode whose whole purpose is "No Audio Saved").
- For FLAC, `writePcm16AsFlac` encodes synchronously on the UI isolate (`wav_utils.dart:77-87,130-195`), freezing the app at stop. The FLAC encoder only writes VERBATIM subframes (no compression) and computes CRCs bit-by-bit (`wav_utils.dart:177-185,231-253`), so FLAC is slower and no smaller than WAV.

**Fixes**

1. **Stop buffering the full recording.** Open a `RandomAccessFile`/`IOSink` at session/cycle start and stream PCM chunks to disk as they arrive (WAV header written up front, patched at close, or temp `.pcm` + finalize on close in a background isolate).
2. In Live ID, only keep `_sessionPcm` for `recordingMode == fullAndClips`; never allocate it in `clipsOnly`/`metadataOnly`.
3. In Auto ID, analyze **incrementally while recording** (rolling ring buffer + the same window pipeline as Live ID). Keep only:
   - a ring buffer of ~10–15 s of 32 kHz float samples for pre/post clip context,
   - incremental detection rows in SQLite (or a small list flushed per window),
   - a disk stream for the full recording.
   This removes the whole-cycle conversion/analysis burst and reduces peak memory to a few MB.
4. Do format conversion/resampling/FLAC encoding in a background isolate (or native). For FLAC, either integrate a real native encoder or drop the custom verbatim encoder; default to WAV.
5. If 48 kHz capture is kept (compatibility), resample in streaming fashion in an isolate. If the device supports 32 kHz capture, request 32 kHz and skip resampling entirely.

**Expected gain:** constant memory per session, no multi-second stop/cycle-end freeze, much lower GC and battery use, reliable overnight runs.

---

### P0-2. Detection-driven settings update cascades into prefs writes, app rebuild, Geo inference and weather fetch

**Evidence**

- On every inference window with new detections, `_runWindowInference` calls `appSettingsProvider.notifier.updateSettings(...)` to store `lastIdentificationAt`/`lastIdentifiedSpecies` (`app_providers.dart:822-829`).
- `updateSettings` immediately replaces provider state (`app_providers.dart:140-147`), then `SettingsStorage.saveAppSettings` rewrites **~40 SharedPreferences keys sequentially with an `await` per key** (`settings_storage.dart:209-285`). That is dozens of platform-channel round trips per detection batch.
- `ChehakApp` watches the whole `appSettingsProvider` (`app.dart:19-20`) → every update rebuilds `MaterialApp` and theme wiring.
- `geoScoresProvider` watches the whole `appSettingsProvider.future` (`app_providers.dart:179-193`). Any settings change (including `lastIdentificationAt`) invalidates it and re-runs the **Geo TFLite model** on the shared BirdNET worker isolate, competing with acoustic inference.
- `weatherSnapshotProvider` also watches the whole settings (`app_providers.dart:170-177`). Every detection-triggered settings update invalidates it and fires an **Open-Meteo HTTP request**, sets loading state, and rebuilds watchers (`live_screen.dart:120`).
- `LiveScreen` and `SettingsScreen` watch the whole settings and whole live state (`live_screen.dart:118,124`, `settings_screen.dart:606,618`).

**Consequences**

- Detection cadence itself becomes the trigger for network + Geo inference + ~40 disk writes + full-app rebuild. Under good connectivity this can produce a request per detection window.
- Worst on mid-range devices where channel round trips and rebuilds are visible as recurring hitches during Live ID.

**Fixes**

1. **Remove `lastIdentificationAt` / `lastIdentifiedSpecies` from `AppSettings` persistence on the hot path.** Keep it in a separate in-memory/lightweight provider (e.g. `lastIdentificationProvider`), or persist it debounced (e.g. every 30 s) and not as part of `AppSettings`.
2. Split settings state: expose derived providers with `select`, e.g. `geoInputsProvider` (lat/lon/week/filter mode/weight only), `weatherInputsProvider` (lat/lon/enabled), `themeSettingsProvider` (theme/locale), `audioCaptureSettingsProvider`. Only recompute Geo scores/weather when those inputs actually change.
3. `ChehakApp` should `ref.watch(appSettingsProvider.select((s) => (s.value?.themeMode, s.value?.appLanguage)))`.
4. In `SettingsStorage.saveAppSettings`, only write keys that changed (`updated` vs `current`, or track dirty fields) and batch/queue writes in the background. Avoid rewriting all 40 keys per change.
5. Avoid `prefs.reload()` in every load (`settings_storage.dart:91,289,367`); `SharedPreferences` cache is already up to date in-process. Reload only when needed.

**Expected gain:** eliminates a per-detection chain of disk, network, model and rebuild work; smoother Live ID and less battery/network use.

---

### P0-3. Scheduled Auto ID runs recording, whole-cycle conversion, analysis, clip writing and upload synchronously on the UI isolate

**Evidence**

- `_runScheduleLoop` awaits `SchedulerService.runSingleCycle(...)` before returning to the rest countdown (`app_providers.dart:1208-1224`). Inside `runSingleCycle`:
  - Recorder stream is collected into `pcmBuffer` for the whole cycle (`scheduler_service.dart:158,177-184`).
  - After stopping: full-cycle PCM→float, resample, float→PCM (`scheduler_service.dart:217-228`).
  - Sequential inference loop over every window (`scheduler_service.dart:266-325`); main-isolate label post-processing runs for each window (see P1-1).
  - Clip encoding (`WavUtils.writeFloat32Audio` → synchronous conversion / FLAC encode) on the UI isolate for every window with detections (`scheduler_service.dart:281-301`).
  - Synchronous DB batch insert at the very end (`scheduler_service.dart:327-329`).
  - `WebDavService().enqueueCyclePackage(...)` (ZIP creation + compression + export building on the UI isolate) and `await dav.syncPendingQueue(...)` (all network uploads) before returning (`scheduler_service.dart:342-360`).
- Only after all of that does the loop start the rest countdown (`app_providers.dart:1259-1272`), so the real cycle-to-cycle period is `cycle + analysis + clip encode + upload + rest`, and the UI is blocked during the non-await portions.
- If the user stops mid-analysis or the process is killed after recording but before insert, the collected detections/cycle are lost or marked failed/interrupted even though audio was captured.

**Fixes**

1. Use the same **streaming Live pipeline** per cycle: capture → rolling buffer → periodic window inference while recording; persist detections per window; stream full audio to disk.
2. Move the per-cycle work (if any post-processing remains) into a background isolate (`Isolate.run` / long-lived worker), not the UI isolate.
3. **Decouple upload from the cycle loop:** after a cycle completes, enqueue its package (preferably built in a background isolate) and kick `syncPendingQueue` unawaited; the next cycle/rest timer should never wait on network.
4. Stop capturing with bounded buffers; write audio via `IOSink` so memory stays flat.
5. This also improves the feature itself (detections visible/recorded during the cycle, survive interruption).

**Expected gain:** UI stays responsive; schedule timing matches configuration; memory stays constant; uploads no longer shift the schedule.

---

## P1 — High

### P1-1. Per-window label post-processing on the UI isolate

**Evidence** (`lib/services/birdnet_service.dart`)

- `predictSegment` loops over all ~12,000 labels every call (`:324-360`).
- For every label it calls `classifyLabelCategory(label)` (`:487-524`): trims strings, does `Set.any` prefix scans, and `sci.split(' ').first` (allocates a list) for labels without taxon group. This classification is static per label but recomputed on every window.
- `excludedSpecies.map((e) => e.trim().toLowerCase()).toSet()` is rebuilt every call (`:319-322`), and `label.commonName.toLowerCase()` / `label.scientificName.toLowerCase()` allocate per label when exclusions exist (`:329-332`).
- With `sensitivity != 0`, `applySensitivityBias` computes `log` + `exp` for every label above threshold (`:337`, `:414-425`).
- `_runAcousticInterpreter` allocates a 12k-float sanitized copy and a `Uint8List.fromList(scoreTensor.data)` copy per inference (`:681-689`); the worker path also materialises and copies the Float32List (`:377-381`, `:741-755`).
- Additionally, each window copies the 3–6 s analysis window out of the ring buffer (`app_providers.dart:719-724`) and sends 96k+ floats to the worker.

**Fixes**

- Precompute on `BirdSpeciesLabel` at label parse time: `ExclusionCategory category`, lowercase common/scientific names, and genus. Store as parallel typed/precomputed lists for fast indexing.
- Precompute the excluded-species set once per settings change (or fold exclusions into category/boolean masks); avoid `toLowerCase()` per label per window.
- Apply cheap threshold rejection in raw probability space before computing sensitivity logit shift (or precompute a lookup/table); clamp once.
- Remove unnecessary copies: view the output tensor bytes directly, reuse a preallocated scores buffer in the worker, avoid resanitising values already sanitised in the interpreter step, and return sanitised scores directly.
- Consider running the label filtering/post-processing inside the worker isolate and returning only the top-N predictions (`[{labelIndex, confidence, rawConfidence, geoScore}]`) to the UI isolate. That removes the 12k-label loop from the UI isolate entirely.
- Preallocate the 3–6 s window buffer instead of allocating per inference; use a double-buffer or contiguous copy method.

**Expected gain:** large reduction in per-window CPU and GC on the UI isolate, allowing higher inference rates and lower jank.

---

### P1-2. Live UI rebuilds at 20 Hz + heavy spectrogram + hidden-screen rebuilds

**Evidence**

- `_onAudioChunk` publishes state every 50 ms (`app_providers.dart:687-695`) and the 1 Hz clock publishes elapsed time (`:588-595`). `LiveScreen` watches the entire `LiveListeningState` (`live_screen.dart:124`), so the whole screen (masthead, weather pill, buttons, list, glass containers) rebuilds 20 times per second while listening.
- The spectrogram is recomputed on the UI isolate:
  - `SpectrogramProcessor.addSamples` boxes samples into a growable `List<double>` one by one and shifts it with `removeRange(0, 512)` (`spectrogram_service.dart:19,31-42`); runs a 1024-point FFT per 512 samples (~62.5 FFTs/s at 32 kHz).
  - `columns` getter copies the queue into a new `List` every call (`:22`).
  - `_SpectrogramPainter.paint` iterates all 240 columns × 64 bin pairs and calls `Path.addRect` up to ~7,500 times per paint (`spectrogram_widget.dart:188-221`). Because the `columns` list identity changes each emit, `shouldRepaint` is always true (`:283-285`). That is roughly 150k `addRect` calls/second at 20 fps.
- `SettingsScreen` watches `liveControllerProvider` (`settings_screen.dart:618`) only to show a mic standby/active label (`:1581`). Because tabs live in an `IndexedStack` (`app.dart:71-79`), once Settings has been visited it rebuilds its entire 2,245-line screen (eager `ListView(children: [...])`, `settings_screen.dart:627`) at 20 Hz while hidden whenever Live ID is running.
- `GlassContainer` uses `BackdropFilter` blur (`glass_surface.dart:151-155`); repeatedly rebuilding blurred containers adds GPU compositing cost.
- `LiveScreen`'s `AnimationController` repeats forever even when idle, and `Tween.animate` is recreated on every rebuild (`live_screen.dart:58-61,180-190,213-222`).

**Fixes**

1. Use Riverpod `select` or split small `ConsumerWidget`s so that:
   - elapsed text and level/spectrogram only rebuild their own widgets,
   - the detection list only rebuilds when detections change,
   - `SettingsScreen` watches `liveControllerProvider.select((s) => s.isListening)` (or a dedicated mic-status provider) instead of the whole state.
2. Render the spectrogram efficiently:
   - compute FFT bins in the worker isolate (or a separate isolate) and pass compact columns via `TransferableTypedData`,
   - store columns in a fixed ring buffer, avoid per-emit list copies,
   - paint via `Canvas.drawRawPoints` / `drawVertices` / `drawAtlas` / a `ui.Image` texture instead of thousands of `addRect` calls, or only paint the new column(s) incrementally with a translated layer,
   - cap display frame rate (e.g. 10–15 fps) and consider only recomputing FFT for the visible history.
3. Replace `List<double>` pending buffer with a `Float32List` ring buffer and no `removeRange`.
4. Keep `Tween` animations in `initState`; pause the blink controller when not listening.
5. Wrap frequently changing sections in `RepaintBoundary` and avoid rebuilding blurred containers per state change.

**Expected gain:** removes the biggest sustained frame-time cost during Live ID and wasted hidden-tab work.

---

### P1-3. Clip encoding runs inline in the inference loop on the UI isolate

**Evidence** (`app_providers.dart:749-779`, `scheduler_service.dart:281-301`)

- When a window yields a new detection, `_runWindowInference` copies the clip and awaits `WavUtils.writeFloat32Audio(...)`. Conversion is per-sample Dart code; for FLAC the CRC/encode loops are synchronous and block the UI isolate. `getApplicationDocumentsDirectory()` is also awaited per clip event.
- Because this happens while `_inferencing = true`, clip encoding directly stretches the effective inference interval and delays updating detections in the UI.
- The same FLAC encoder is used for full session saves at stop (`app_providers.dart:915-919`), which can freeze the UI for a long time on long sessions.

**Fixes**

- Move clip/buffer conversion and encoding to a background isolate or native encoder; write files off the critical inference path (fire-and-forget with a bounded queue, or encode after the detection state is published).
- Reuse the cached documents directory path instead of calling `getApplicationDocumentsDirectory()` per clip.
- Fix/replace the FLAC encoder (real compression via a native library, or document FLAC as not supported / use WAV). If kept, run in an isolate.
- For long sessions, write audio incrementally instead of encoding the whole file at stop (see P0-1).

---

### P1-4. WebDAV sync memory, UI-thread ZIP, redundant network calls, schedule coupling

**Evidence** (`lib/services/webdav_service.dart`)

- `uploadFile` does `localFile.readAsBytes()` and sets `req.bodyBytes = bytes` (`:176-186`). For large WAV/ZIP files this holds at least the whole file in RAM (plus request/internal copies) → memory spike or OOM on long sessions.
- Every upload calls `ensureRemoteDirectory` for every path segment, issuing MKCOL requests each time without caching whether the directory exists (`:147-159,168-173`). Many files in one sync repeat the same MKCOL calls.
- Packages (JSON/TSV/ZIP with deflate compression, plus reading audio into the archive) are built synchronously on the UI isolate in `enqueueCyclePackage` / `enqueueSessionExports` (`:197-287,291-394`).
- `syncPendingQueue` uploads strictly sequentially and ignores `config.retryDelaySeconds`; retries only happen on the next sync invocation and count attempts toward `maxRetries` immediately (`:492-543`).
- A fresh `WebDavService()` is created for each sync (`app_providers.dart:1593`, `scheduler_service.dart:345`, `session_summary_screen.dart:104`) and its `http.Client` is never closed → connection/socket resources not reused or released.
- `syncPendingQueue` ends by loading the entire queue and filtering per touched session (`:545-575`).
- In the scheduled loop, upload is awaited inside the cycle (`scheduler_service.dart:352`), delaying the rest countdown/next cycle.

**Fixes**

- Stream uploads: use `http.StreamedRequest` with `file.openRead()` (or `MultipartRequest` streaming), set content length from file length, avoid holding the file in memory.
- Cache created remote directories per config/session/sync run, or skip MKCOL for known-existing directories and accept 405 as success.
- Build zip/JSON/TSV in a background isolate; for very large audio, stream it into the zip or upload audio separately rather than archiving via in-memory archive APIs.
- Reuse a single long-lived `WebDavService`/`http.Client` (and close on dispose); implement retry backoff honoring `retryDelaySeconds`.
- Debounce/queue syncs: enqueue work and let a background worker (Workmanager or an app-level queue) drain it. Never await network in the recording cycle.
- Make session/queue refresh event-driven after sync instead of reloading everything repeatedly.

---

### P1-5. SQLite hot-path write amplification

**Evidence** (`lib/services/database_service.dart`)

- `insertDetection` opens a transaction per single detection and calls `_recomputeSessionCountsTxn` (`:202-212`). The recompute runs `COUNT(*)` and `COUNT(DISTINCT scientific_name)` subqueries over all detections of that session (`:231-244`).
- Live inference loop calls `insertDetection` once per prediction (`app_providers.dart:818`), so a window with 5 discoveries performs 5 transactions and 5 full-session aggregate scans. This is O(n²) over a long session.
- Only index is `detections(session_id)` (`:127-129`); `COUNT(DISTINCT scientific_name)` requires a scan/temp sort. `sessions` has no index on `started_at` used by `ORDER BY started_at DESC` (`:246-253`); `upload_queue` has no index for status/created_at queries.
- `sessionsProvider.build` calls `recoverInterruptedSessions()` on every build (`app_providers.dart:202-204`), issuing UPDATE statements even when nothing needs recovery.
- Every cycle and session stop reloads all sessions and the whole upload queue (`app_providers.dart:1244,1332-1334,1596`).

**Fixes**

- Batch all detections from one window/cycle into one transaction (`insertDetectionsBatch`), and update counts incrementally (pass new detections, or update with a single aggregate once per batch). Better: store per-session counters and `INSERT ... ON CONFLICT` / incremental `unique_species_count` tracking, or compute counts only when finalizing/needed.
- Add indexes: `detections(session_id, scientific_name)`, `sessions(started_at)`, `upload_queue(status, created_at)`.
- Make `recoverInterruptedSessions` skip updates when no rows match (or run once at startup only).
- Refresh sessions/queue lazily or with targeted updates instead of full reloads each cycle.

---

### P1-6. Per-chunk audio conversion overhead on the UI isolate

**Evidence** (`app_providers.dart:625-696`, `wav_utils.dart:319-338,451-468`)

- Every chunk: `pcm16BytesToFloat32` (per-sample `ByteData.getInt16` + division), `resampleLinear` (floor/min/lerp per output sample), mean removal with a second full allocation, then RMS, then `float32ToPcm16Bytes` for the session buffer.
- On top of that, `_spectrogram.addSamples(cleanFloats)` does the FFT work synchronously.
- For a 48 kHz stream that is roughly 48k conversions + 32k resamples + DC ops + 32k boxed doubles every second, all on the UI isolate.

**Fixes**

- Use typed-data views instead of `ByteData` calls: `Int16List.view(bytes.buffer, ...)` and simple loops; convert directly from `Uint8List` chunks if possible. Preallocate scratch buffers reused across chunks.
- Capture at 32 kHz if supported (skip resampling entirely), or move resampling to a native/isolate step.
- Fuse DC removal into the conversion loop and reuse buffers; compute RMS in the same pass.
- Drop the redundant session PCM conversion when recording mode doesn't need a full recording (see P0-1).
- Move conversion + spectrogram + (optional) recording sink writes to the worker isolate so the UI isolate only receives display data and detection events.

---

## P2 — Moderate / polish

### P2-1. Settings and schedule forms persist on every interaction

- Settings sliders call `notifier.updateSettings` in `onChanged` (`settings_screen.dart:824,850,875,900,960`, etc.). Each drag tick updates provider state (rebuilding the whole app/screen) and rewrites ~40 prefs sequentially.
- `SettingsScreen` rebuilds the whole 2,245-line widget tree on every settings/queue/storage/health/live change and builds every section's widget subtree even when collapsed (`:606-627`).
- WebDAV sliders call `davNotifier.updateConfig` per tick (`:319-340`), which rewrites 14 prefs and re-registers the Workmanager sync task (`app_providers.dart:1563-1569`) on every drag event.
- Scheduled screen text fields call `updateConfig` (writes ~16 prefs sequentially) on every keystroke (`scheduled_screen.dart:134-149`); dropdown/sliders similar (`:223-268,399-438`). `resolveWindow` and `SolarCalculator.computeSunriseSunset` are recomputed on every build (`:87-95`), including 1 Hz monitor ticks.

**Fixes**

- Use local draft state for sliders/text fields; persist on `onChangeEnd` / debounce (~300–500 ms) for text. Update preview labels locally.
- Make `updateSettings`/`updateConfig` debounced and write only changed keys; coalesce persistence.
- Keep Workmanager re-registration out of slider callbacks (only when connection-relevant settings like URL/user/password/wifiOnly/enabled change).
- Split Settings into per-section `ConsumerWidget`s with `select`; lazy-build collapsed sections; move telemetry widgets into their own consumers.
- Memoize solar calculation per day/coordinates; avoid recomputing on unrelated rebuilds.

### P2-2. History and Session Summary scalability

- `SessionSummaryScreen` loads all detections and cycles (`session_summary_screen.dart:48-59`) and builds every detection card eagerly via `..._detections.map(...)` in a `ListView(children: [...])` (`:543-549`), plus a `DateFormat` per item. Long sessions with thousands of detections will be slow to open and memory-heavy.
- `HistoryScreen` loads all sessions with weather JSON decode (`database_service.dart:246-253`), filters client-side, and constructs `DateFormat` per row (`history_screen.dart:615`). Fine for now, but grows linearly.
- `buildSelectionsTsv` creates a `DateFormat` per detection row (`database_service.dart:529`).

**Fixes**

- Convert summary detections to a `ListView.builder` / slivers with pagination or lazy loading; cache one `DateFormat` per screen/static final; consider incremental "load more" for very long sessions.
- Select only needed columns for session list (e.g., skip weather in list query or lazy decode); add index on `started_at`.
- Reuse static `DateFormat` instances (thread-safe enough per isolate if not mutated) or format manually.

### P2-3. File analysis memory and O(n²) progress updates

- `FileAnalysisController.analyzeFile` decodes the entire file (`app_providers.dart:1405`) and holds all samples plus all detections. `AudioDecoderService` reads the whole WAV/temp WAV into memory (`audio_decoder_service.dart:18,33`) and sends the `Uint8List` to `compute` (likely copied to the isolate), then returns a large `Float32List` (copied back).
- Every window step creates a new state with `List.unmodifiable(detections)` (`app_providers.dart:1471-1478`), copying a growing list O(n²) across a long file.
- Inference runs sequentially over every window; clips aren't generated, fine, but the whole loop keeps large buffers alive.

**Fixes**

- For long files, decode/stream in chunks (native decoder streaming to isolate or file-backed chunks) rather than all samples in RAM; at minimum pass bytes via `TransferableTypedData` to avoid copies.
- Keep detections in a mutable list and publish progress without copying the whole list each tick (update at a throttled rate, and only expose an immutable snapshot at completion).
- Add cancellation support and yield/isolate processing so analysis doesn't starve the UI.

### P2-4. Playback listener leak

- `_togglePlayClip` adds `_player.playerStateStream.listen(...)` every time a clip is played and never cancels it (`live_screen.dart:103-107`). Repeated playback accumulates listeners and repeated `setState` calls.
- `SessionSummaryScreen` may have similar usage; review.

**Fix:** store/cancel the subscription or subscribe once in `initState`.

### P2-5. Startup and asset handling

- First-run `_materializeAssetToFile` loads a ~71 MB + ~19 MB TFLite asset fully into memory (`birdnet_service.dart:160`) to copy to disk, then evicts. One-time cost but causes a startup spike; consider extracting from the APK asset stream or using `rootBundle.loadBuffer` carefully. Subsequent runs check file length and skip (good).
- Label loading loads the CSV text into the main isolate and sends it to `Isolate.run` (`birdnet_service.dart:78-88`); minor, but can pass bytes via `TransferableTypedData`.
- `LiveController.startListening` awaits `WeatherService.fetchCurrentWeather` (network timeout up to 5 s) only for the initial weather; `fetchCurrentWeather` awaits `loadCachedWeather` on failure, so start latency can include a network attempt if coords exist. It is unawaited in the code (`app_providers.dart:499`), good; keep network strictly off the start critical path.

### P2-6. Background/foreground resource use

- Both Live ID and Auto ID capture at 48 kHz even though the model needs 32 kHz, increasing mic power and conversion work.
- `inferenceRateHz` up to 4.0 runs overlapping 3 s windows (each inference analyzes 3 s of audio, 4×/s = 12 s of audio per second); on most phones TFLite inference will not keep up and ticks are dropped by `_inferencing`. Consider adaptive scheduling (start next inference after previous completes, with minimum interval) rather than a fixed `Timer.periodic` that bursts/queues polls, and clamp/surface realistic rates. This also avoids skipped-tick bursts after a slow inference.
- `deviceHealthProvider` is manual-refresh only; not a performance bug, but avoid polling `/proc`/channel frequently if turned into live telemetry.

---

## Suggested implementation order

1. **Stream audio to disk + remove full-session/cycle buffers** (P0-1) — biggest memory/reliability win; also enables P0-3 and P1-3.
2. **Decouple `lastIdentification*` and split settings selectors; stop per-detection prefs writes/Geo/weather invalidations** (P0-2) — quick, high impact, low risk.
3. **Make Auto ID analyze incrementally and upload asynchronously** (P0-3/P1-4) — large UX and schedule reliability win.
4. **Precompute label metadata / move post-processing** (P1-1) — high CPU win per window.
5. **Granular UI selectors + efficient spectrogram rendering/compute** (P1-2) — biggest frame-time win.
6. **DB batching + indexes** (P1-5), **streaming WebDAV uploads + isolate ZIP** (P1-4), **settings form persistence debounce** (P2-1), **clip encoding in isolate** (P1-3).

## How to verify (profiling plan)

- **Flutter DevTools Performance/Timeline** during 5 minutes of Live ID: expect long UI-thread frames from `_onAudioChunk`, `predictSegment`, `_SpectrogramPainter.paint`, and settings writes. Record before/after frame times and CPU.
- **DevTools Memory**: watch RSS/heap growth during a 5–10 minute Live ID and one Auto ID cycle; current code should show linear growth tied to audio buffer size (~5.8 MB/min in Live; cycle size for Auto ID).
- **Android Studio Profiler / Perfetto**: CPU and thermal during unattended Auto ID; check sustained CPU in UI thread vs. BirdNET worker isolate.
- **Network inspector / proxy**: count Open-Meteo and WebDAV requests during a detection-heavy Live session (current settings-triggered weather refetch should be visible).
- **SQLite `EXPLAIN QUERY PLAN`** for session count updates and session/detection queries to confirm index use.
- **Frame timing around stop/cycle-end** to quantify the encode/analysis/upload freeze.
