import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/app_settings.dart';
import '../../core/theme/app_theme.dart';
import '../../services/birdnet_service.dart';
import '../../state/app_providers.dart';
import '../widgets/chehak_masthead.dart';
import '../widgets/glass_surface.dart';

class ExploreScreen extends ConsumerStatefulWidget {
  const ExploreScreen({super.key});

  @override
  ConsumerState<ExploreScreen> createState() => _ExploreScreenState();
}

class _ExploreScreenState extends ConsumerState<ExploreScreen> {
  String _searchLower = '';
  int? _previewWeek;
  List<GeoSpeciesScore>? _species;
  bool _loading = false;
  String? _error;

  List<GeoSpeciesScore>? _lastSpeciesSource;
  String _lastSearchQuery = '';
  List<GeoSpeciesScore> _cachedFiltered = const [];

  List<GeoSpeciesScore> _filteredSpecies(
    List<GeoSpeciesScore>? species,
    String query,
  ) {
    final source = species ?? const <GeoSpeciesScore>[];
    if (identical(source, _lastSpeciesSource) && query == _lastSearchQuery) {
      return _cachedFiltered;
    }
    _lastSpeciesSource = source;
    _lastSearchQuery = query;
    _cachedFiltered = query.isEmpty
        ? source
        : source
              .where(
                (s) =>
                    s.label.commonName.toLowerCase().contains(query) ||
                    s.label.scientificName.toLowerCase().contains(query),
              )
              .toList(growable: false);
    return _cachedFiltered;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadSpecies());
  }

  Future<void> _loadSpecies() async {
    final settings = ref.read(appSettingsProvider).value ?? const AppSettings();
    final lat = settings.latitude;
    final lon = settings.longitude;
    if (lat == null || lon == null) return;

    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await ref.read(birdNetInitProvider.future);
      final birdNet = ref.read(birdNetServiceProvider);
      final week =
          _previewWeek ??
          settings.weekOverride ??
          BirdNetService.currentBirdNetWeek();
      final list = await birdNet.getExpectedSpecies(
        latitude: lat,
        longitude: lon,
        week: week,
        minOccurrence: 0.02,
      );
      if (!mounted) return;
      setState(() {
        _species = list;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens =
        Theme.of(context).extension<ChehakTokens>() ?? ChehakTokens.light;
    final settings = ref.watch(
      appSettingsProvider.select((a) {
        final s = a.value ?? const AppSettings();
        return (
          siteName: s.siteName,
          latitude: s.latitude,
          longitude: s.longitude,
          weekOverride: s.weekOverride,
        );
      }),
    );
    final hasCoords = settings.latitude != null && settings.longitude != null;
    final week =
        _previewWeek ??
        settings.weekOverride ??
        BirdNetService.currentBirdNetWeek();
    final scoreColors =
        Theme.of(context).extension<ScoreColors>() ?? ScoreColors.light;

    final filtered = _filteredSpecies(_species, _searchLower);

    return Scaffold(
      appBar: ChehakMasthead(
        showBackButton: true,
        extraActions: [
          IconButton(
            tooltip: 'Fetch GPS & reload',
            icon: Icon(Icons.my_location_rounded, color: tokens.muted),
            onPressed: () async {
              await ref.read(appSettingsProvider.notifier).refreshLocation();
              if (!mounted) return;
              await _loadSpecies();
            },
          ),
        ],
      ),
      body: ChehakGlassBackdrop(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: !hasCoords
              ? Card(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.location_off_rounded,
                          size: 42,
                          color: tokens.muted,
                        ),
                        const SizedBox(height: 12),
                        const Text(
                          'No GPS or saved coordinates set.\nFetch GPS or set site coordinates in Settings to browse local expected birds.',
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 14),
                        FilledButton.icon(
                          onPressed: () async {
                            await ref
                                .read(appSettingsProvider.notifier)
                                .refreshLocation();
                            if (!mounted) return;
                            await _loadSpecies();
                          },
                          icon: const Icon(Icons.my_location_rounded),
                          label: const Text('Use Current GPS Location'),
                        ),
                      ],
                    ),
                  ),
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${settings.siteName} (${settings.latitude!.toStringAsFixed(3)}, ${settings.longitude!.toStringAsFixed(3)}) • Week $week / 48',
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Slider(
                              min: 1,
                              max: 48,
                              divisions: 47,
                              value: week.toDouble(),
                              label: 'Week $week',
                              onChanged: (v) =>
                                  setState(() => _previewWeek = v.round()),
                              onChangeEnd: (_) => _loadSpecies(),
                            ),
                            TextField(
                              decoration: const InputDecoration(
                                hintText: 'Filter expected species...',
                                prefixIcon: Icon(Icons.search_rounded),
                                isDense: true,
                                border: OutlineInputBorder(),
                              ),
                              onChanged: (v) => setState(
                                () => _searchLower = v.toLowerCase(),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Expanded(
                      child: _loading
                          ? const Center(child: CircularProgressIndicator())
                          : _error != null
                          ? Center(child: Text('Error: $_error'))
                          : ListView.builder(
                              itemCount: filtered.length,
                              itemBuilder: (context, idx) {
                                final item = filtered[idx];
                                final color = scoreColors.forScore(
                                  item.occurrence,
                                );
                                return Card(
                                  margin: const EdgeInsets.only(bottom: 8),
                                  child: ListTile(
                                    title: Text(
                                      item.label.commonName,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    subtitle: Text(
                                      item.label.scientificName,
                                      style: const TextStyle(
                                        fontStyle: FontStyle.italic,
                                      ),
                                    ),
                                    trailing: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 5,
                                      ),
                                      decoration: BoxDecoration(
                                        color: color.withValues(alpha: 0.16),
                                        borderRadius: BorderRadius.circular(
                                          999,
                                        ),
                                      ),
                                      child: Text(
                                        '${(item.occurrence * 100).toStringAsFixed(0)}%',
                                        style: TextStyle(
                                          color: color,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}
