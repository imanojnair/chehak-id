import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/models/app_settings.dart';
import '../../core/models/bird_detection.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/session_format.dart';
import '../../services/birdnet_service.dart';
import '../../services/database_service.dart';
import '../../services/wav_utils.dart';
import '../../state/app_providers.dart';
import '../widgets/chehak_bottom_sheet_frame.dart';
import '../widgets/chehak_masthead.dart';
import '../widgets/rare_discovery_overlay.dart';
import '../widgets/species_external_links.dart';

enum _ExplorePeriod { now, thisMonth, allYear }

enum _RarityTier { common, uncommon, rare }

/// Theme-aware visual tokens for Explore rarity cards, pills, and headers.
/// Keeps the 3-star antique-gold look intact while giving 2-star and 1-star
/// cards clear contrast against Light, Iris, and Dark Forest backgrounds.
class _ExploreRarityPalette {
  final bool isDark;
  final bool isIris;

  const _ExploreRarityPalette._({required this.isDark, required this.isIris});

  factory _ExploreRarityPalette.of(BuildContext context, ChehakTokens tokens) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isIris = !isDark && tokens.bg == ChehakTokens.iris.bg;
    return _ExploreRarityPalette._(isDark: isDark, isIris: isIris);
  }

  // 3-star (Rare) — kept identical to existing antique-gold design.
  Color get rareOuterBorder =>
      isDark ? const Color(0xFFC59F47) : const Color(0xFFB99648);
  Color get rareInnerBorder =>
      isDark ? const Color(0xFF8C6E2E) : const Color(0xFFE2CA84);
  Color get rareStar =>
      isDark ? const Color(0xFFE8C872) : const Color(0xFF9B7A3B);

  // 2-star (Uncommon) — crisp botanical sage-emerald gradient & border.
  List<Color> get uncommonGradient => isDark
      ? const [Color(0xFF213D2C), Color(0xFF182E21)]
      : isIris
      ? const [Color(0xFFF1F6F0), Color(0xFFD8E7DA), Color(0xFFC7DBC9)]
      : const [Color(0xFFF2F8F3), Color(0xFFDCECE0), Color(0xFFCFE3D4)];
  Color get uncommonBorder => isDark
      ? const Color(0xFF5E9472)
      : isIris
      ? const Color(0xFF4E7B5E)
      : const Color(0xFF5E8C6C);
  Color get uncommonStar => isDark
      ? const Color(0xFF8FD1A6)
      : isIris
      ? const Color(0xFF2B5A3C)
      : const Color(0xFF2E5E40);

  // 1-star (Common) — elevated neutral stone-sage card with crisp border.
  List<Color> get commonGradient => isDark
      ? const [Color(0xFF1F2E26), Color(0xFF18241D)]
      : isIris
      ? const [Color(0xFFFFFEFB), Color(0xFFF8F2E7), Color(0xFFF1E8D8)]
      : const [Color(0xFFFFFFFF), Color(0xFFF4F6F3), Color(0xFFE8EDE8)];
  Color get commonBorder => isDark
      ? const Color(0xFF526A5B)
      : isIris
      ? const Color(0xFF8D8069)
      : const Color(0xFF8FA096);
  Color get commonStar => isDark
      ? const Color(0xFFA0B5A8)
      : isIris
      ? const Color(0xFF5F5544)
      : const Color(0xFF4E6357);

  List<BoxShadow>? cardShadow({required bool isUncommon}) {
    if (isDark) return null;
    final tint = isIris
        ? const Color(0xFF4A3818)
        : const Color(0xFF13261B);
    return [
      BoxShadow(
        color: tint.withValues(alpha: isIris ? 0.10 : (isUncommon ? 0.08 : 0.07)),
        blurRadius: isUncommon ? 6 : 5,
        offset: const Offset(0, 2),
      ),
    ];
  }
}

typedef _SpeciesStat = ({
  int count,
  double maxConfidence,
  DateTime firstSeen,
  DateTime lastSeen,
  double? lastLatitude,
  double? lastLongitude,
});

class _ExploreSectionsNotifier
    extends Notifier<({bool foundExpanded, bool unfoundExpanded})> {
  @override
  ({bool foundExpanded, bool unfoundExpanded}) build() =>
      (foundExpanded: true, unfoundExpanded: true);

  void toggleFound() => state = (
    foundExpanded: !state.foundExpanded,
    unfoundExpanded: state.unfoundExpanded,
  );

  void toggleUnfound() => state = (
    foundExpanded: state.foundExpanded,
    unfoundExpanded: !state.unfoundExpanded,
  );
}

final _exploreSectionsProvider =
    NotifierProvider<
      _ExploreSectionsNotifier,
      ({bool foundExpanded, bool unfoundExpanded})
    >(_ExploreSectionsNotifier.new);

class ExploreScreen extends ConsumerStatefulWidget {
  const ExploreScreen({super.key});

  @override
  ConsumerState<ExploreScreen> createState() => _ExploreScreenState();
}

class _ExploreScreenState extends ConsumerState<ExploreScreen> {
  static const _kWatchlistKey = 'explore_watchlist_species';

  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();

  _ExplorePeriod _period = _ExplorePeriod.now;
  _RarityTier? _rarityFilter;
  bool _searchOpen = false;
  String _searchLower = '';
  List<GeoSpeciesScore>? _species;
  Map<String, _SpeciesStat> _collectionStats = const {};
  Set<String> _watchlist = <String>{};
  bool _loading = false;
  String? _error;

  List<GeoSpeciesScore>? _lastSpeciesSource;
  String _lastSearchQuery = '';
  _RarityTier? _lastRarityFilter;
  Map<String, _SpeciesStat>? _lastStatsSource;
  List<GeoSpeciesScore> _cachedFiltered = const [];

  @override
  void initState() {
    super.initState();
    unawaited(_loadWatchlist());
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadData());
  }

  @override
  void dispose() {
    _searchController.dispose();
    _searchFocusNode.dispose();
    super.dispose();
  }

  static _RarityTier _rarityFor(double occurrence) {
    if (occurrence >= 0.35) return _RarityTier.common;
    if (occurrence >= 0.12) return _RarityTier.uncommon;
    return _RarityTier.rare;
  }

  static List<int> _weeksForPeriod(_ExplorePeriod period) {
    final currentWeek = BirdNetService.currentBirdNetWeek();
    switch (period) {
      case _ExplorePeriod.now:
        return [currentWeek];
      case _ExplorePeriod.thisMonth:
        final month = DateTime.now().month;
        final start = ((month - 1) * 4) + 1;
        return [
          start.clamp(1, 48),
          (start + 1).clamp(1, 48),
          (start + 2).clamp(1, 48),
          (start + 3).clamp(1, 48),
        ];
      case _ExplorePeriod.allYear:
        return const [1, 5, 9, 13, 17, 21, 25, 29, 33, 37, 41, 45];
    }
  }

  void _openSearch() {
    setState(() => _searchOpen = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _searchFocusNode.requestFocus();
    });
  }

  void _closeSearch() {
    _searchController.clear();
    _searchFocusNode.unfocus();
    setState(() {
      _searchOpen = false;
      _searchLower = '';
    });
  }

  Future<void> _loadWatchlist() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getStringList(_kWatchlistKey) ?? const <String>[];
      if (!mounted) return;
      setState(() => _watchlist = saved.toSet());
    } catch (_) {}
  }

  Future<void> _toggleWatch(String scientificName, String commonName) async {
    final key = scientificName.trim().toLowerCase();
    final next = <String>{..._watchlist};
    final added = next.add(key);
    if (!added) next.remove(key);
    setState(() => _watchlist = next);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_kWatchlistKey, next.toList());
    } catch (_) {}
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 2),
          content: Text(
            added
                ? 'Alert set for $commonName'
                : 'Alert removed for $commonName',
          ),
        ),
      );
  }

  Future<void> _loadData() async {
    final settings = ref.read(appSettingsProvider).value ?? const AppSettings();
    final lat = settings.latitude;
    final lon = settings.longitude;
    if (lat == null || lon == null) return;

    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final statsFuture = DatabaseService.instance.getSpeciesCollectionStats();
      await ref.read(birdNetInitProvider.future);
      final birdNet = ref.read(birdNetServiceProvider);
      final weeks = _weeksForPeriod(_period);

      final merged = <String, GeoSpeciesScore>{};
      for (final week in weeks) {
        final list = await birdNet.getExpectedSpecies(
          latitude: lat,
          longitude: lon,
          week: week,
          minOccurrence: 0.03,
        );
        for (final item in list) {
          final key = item.label.scientificName.toLowerCase();
          final prev = merged[key];
          if (prev == null || item.occurrence > prev.occurrence) {
            merged[key] = item;
          }
        }
      }

      final stats = await statsFuture;
      final speciesList = merged.values.toList();
      if (!mounted) return;
      setState(() {
        _species = speciesList;
        _collectionStats = stats;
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

  List<GeoSpeciesScore> _filteredAndSorted(
    List<GeoSpeciesScore>? species,
    Map<String, _SpeciesStat> stats,
    String query,
    _RarityTier? rarityFilter,
  ) {
    final source = species ?? const <GeoSpeciesScore>[];
    if (identical(source, _lastSpeciesSource) &&
        identical(stats, _lastStatsSource) &&
        query == _lastSearchQuery &&
        rarityFilter == _lastRarityFilter) {
      return _cachedFiltered;
    }
    _lastSpeciesSource = source;
    _lastStatsSource = stats;
    _lastSearchQuery = query;
    _lastRarityFilter = rarityFilter;

    final filtered = source.where((s) {
      if (rarityFilter != null && _rarityFor(s.occurrence) != rarityFilter) {
        return false;
      }
      if (query.isEmpty) return true;
      return s.label.commonName.toLowerCase().contains(query) ||
          s.label.scientificName.toLowerCase().contains(query);
    }).toList();

    // Sort: Found species first (rare → uncommon → common, then occurrence desc),
    // then unfound species (rare visitors first so they sparkle right below).
    filtered.sort((a, b) {
      final aFound = stats.containsKey(a.label.scientificName.toLowerCase());
      final bFound = stats.containsKey(b.label.scientificName.toLowerCase());
      if (aFound != bFound) return aFound ? -1 : 1;
      final aRarity = _rarityFor(a.occurrence).index;
      final bRarity = _rarityFor(b.occurrence).index;
      if (aRarity != bRarity) return bRarity.compareTo(aRarity);
      return b.occurrence.compareTo(a.occurrence);
    });

    _cachedFiltered = filtered;
    return filtered;
  }

  Widget _buildCard(GeoSpeciesScore item, ChehakTokens tokens) {
    final sciKey = item.label.scientificName.toLowerCase();
    final stat = _collectionStats[sciKey];
    final rarity = _rarityFor(item.occurrence);
    final watched = _watchlist.contains(sciKey);
    return _CollectorBirdCard(
      item: item,
      rarity: rarity,
      stat: stat,
      watched: watched,
      tokens: tokens,
      onToggleWatch: () => _toggleWatch(
        item.label.scientificName,
        item.label.commonName,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final sectionState = ref.watch(_exploreSectionsProvider);
    final sectionNotifier = ref.read(_exploreSectionsProvider.notifier);
    final isSearching = _searchLower.isNotEmpty;
    final foundExpanded = isSearching || sectionState.foundExpanded;
    final unfoundExpanded = isSearching || sectionState.unfoundExpanded;

    final tokens =
        Theme.of(context).extension<ChehakTokens>() ?? ChehakTokens.light;
    final settings = ref.watch(
      appSettingsProvider.select((a) {
        final s = a.value ?? const AppSettings();
        return (latitude: s.latitude, longitude: s.longitude);
      }),
    );
    final hasCoords = settings.latitude != null && settings.longitude != null;

    // Refresh collection counts whenever Field Log sessions change.
    ref.listen(sessionsProvider, (_, _) {
      if (mounted && hasCoords) unawaited(_loadData());
    });

    final allSpecies = _species ?? const <GeoSpeciesScore>[];
    var totalFound = 0;
    var rareFound = 0;
    var rareTotal = 0;
    var uncommonFound = 0;
    var uncommonTotal = 0;
    var commonFound = 0;
    var commonTotal = 0;
    for (final s in allSpecies) {
      final isFound = _collectionStats.containsKey(
        s.label.scientificName.toLowerCase(),
      );
      final rarity = _rarityFor(s.occurrence);
      if (isFound) totalFound++;
      switch (rarity) {
        case _RarityTier.rare:
          rareTotal++;
          if (isFound) rareFound++;
        case _RarityTier.uncommon:
          uncommonTotal++;
          if (isFound) uncommonFound++;
        case _RarityTier.common:
          commonTotal++;
          if (isFound) commonFound++;
      }
    }
    final filtered = _filteredAndSorted(
      _species,
      _collectionStats,
      _searchLower,
      _rarityFilter,
    );
    final foundItems = <GeoSpeciesScore>[];
    final unfoundItems = <GeoSpeciesScore>[];
    for (final s in filtered) {
      if (_collectionStats.containsKey(s.label.scientificName.toLowerCase())) {
        foundItems.add(s);
      } else {
        unfoundItems.add(s);
      }
    }

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: const ChehakMasthead(showBackButton: false),
      body: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
        child: !hasCoords
            ? Center(
                child: Card(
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
                          'No GPS or saved coordinates set.\nFetch GPS to discover birds expected in this area.',
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 14),
                        FilledButton.icon(
                          onPressed: () async {
                            await ref
                                .read(appSettingsProvider.notifier)
                                .refreshLocation();
                            if (!mounted) return;
                            await _loadData();
                          },
                          icon: const Icon(Icons.my_location_rounded),
                          label: const Text('Use Current GPS Location'),
                        ),
                      ],
                    ),
                  ),
                ),
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Row 1: Explore title + dynamic subtitle + inline Now | Month | Year toggle
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Explore',
                              style: TextStyle(
                                fontFamily: AppTheme.serifFont,
                                fontSize: 22,
                                fontWeight: FontWeight.w700,
                                color: tokens.text,
                                height: 1.08,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              _loading
                                  ? 'Expected here'
                                  : 'Expected here · $totalFound/${allSpecies.length}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w500,
                                color: tokens.muted,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      _PeriodSegmentedToggle(
                        period: _period,
                        nowLabel: 'Now',
                        tokens: tokens,
                        onChanged: (next) {
                          if (next == _period) return;
                          setState(() => _period = next);
                          unawaited(_loadData());
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),

                  // Row 2: Single horizontally scrollable strip (All ⌄ + rarity pills + 🔍)
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 200),
                    switchInCurve: Curves.easeOutCubic,
                    switchOutCurve: Curves.easeInCubic,
                    child: _searchOpen
                        ? SizedBox(
                            key: const ValueKey('explore-search-open'),
                            height: 36,
                            child: TextField(
                              controller: _searchController,
                              focusNode: _searchFocusNode,
                              onChanged: (v) => setState(
                                () => _searchLower = v.trim().toLowerCase(),
                              ),
                              style: TextStyle(
                                fontSize: 13.5,
                                color: tokens.text,
                              ),
                              decoration: InputDecoration(
                                prefixIcon: Icon(
                                  Icons.search_rounded,
                                  size: 18,
                                  color: tokens.muted,
                                ),
                                suffixIcon: IconButton(
                                  tooltip: 'Close search',
                                  padding: EdgeInsets.zero,
                                  icon: Icon(
                                    Icons.close_rounded,
                                    size: 18,
                                    color: tokens.muted,
                                  ),
                                  onPressed: _closeSearch,
                                ),
                                hintText: 'Search species…',
                                hintStyle: TextStyle(
                                  fontSize: 13,
                                  color: tokens.mutedSoft,
                                ),
                                isDense: true,
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 8,
                                ),
                                filled: true,
                                fillColor: tokens.surface,
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(999),
                                  borderSide: BorderSide(color: tokens.border),
                                ),
                                enabledBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(999),
                                  borderSide: BorderSide(color: tokens.border),
                                ),
                              ),
                            ),
                          )
                        : Row(
                            key: const ValueKey('explore-pills-row'),
                            children: [
                              Expanded(
                                child: SingleChildScrollView(
                                  scrollDirection: Axis.horizontal,
                                  child: Builder(
                                    builder: (context) {
                                      final palette = _ExploreRarityPalette.of(
                                        context,
                                        tokens,
                                      );
                                      return Row(
                                        children: [
                                          _RarityFilterPill(
                                            stars: '★★★',
                                            countLabel: '$rareFound/$rareTotal',
                                            starColor: palette.rareStar,
                                            selected:
                                                _rarityFilter ==
                                                _RarityTier.rare,
                                            tokens: tokens,
                                            onTap: () => setState(
                                              () => _rarityFilter =
                                                  _rarityFilter ==
                                                      _RarityTier.rare
                                                  ? null
                                                  : _RarityTier.rare,
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          _RarityFilterPill(
                                            stars: '★★',
                                            countLabel:
                                                '$uncommonFound/$uncommonTotal',
                                            starColor: palette.uncommonStar,
                                            selected:
                                                _rarityFilter ==
                                                _RarityTier.uncommon,
                                            tokens: tokens,
                                            onTap: () => setState(
                                              () => _rarityFilter =
                                                  _rarityFilter ==
                                                      _RarityTier.uncommon
                                                  ? null
                                                  : _RarityTier.uncommon,
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          _RarityFilterPill(
                                            stars: '★',
                                            countLabel:
                                                '$commonFound/$commonTotal',
                                            starColor: palette.commonStar,
                                            selected:
                                                _rarityFilter ==
                                                _RarityTier.common,
                                            tokens: tokens,
                                            onTap: () => setState(
                                              () => _rarityFilter =
                                                  _rarityFilter ==
                                                      _RarityTier.common
                                                  ? null
                                                  : _RarityTier.common,
                                            ),
                                          ),
                                        ],
                                      );
                                    },
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Tooltip(
                                message: 'Search species',
                                child: InkWell(
                                  onTap: _openSearch,
                                  customBorder: const CircleBorder(),
                                  child: AnimatedContainer(
                                    duration: const Duration(milliseconds: 160),
                                    width: 38,
                                    height: 38,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: tokens.glassFill,
                                      border: Border.all(
                                        color: tokens.glassBorder,
                                      ),
                                    ),
                                    child: Icon(
                                      Icons.search_rounded,
                                      size: 19,
                                      color: tokens.muted,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                  ),
                  const SizedBox(height: 10),
                  Expanded(
                    child: _loading
                        ? const Center(child: CircularProgressIndicator())
                        : _error != null
                        ? Center(
                            child: Text(
                              'Error: $_error',
                              style: TextStyle(color: tokens.dangerFg),
                            ),
                          )
                        : filtered.isEmpty
                        ? Center(
                            child: Text(
                              'No matching species found.',
                              style: TextStyle(
                                fontSize: 13.5,
                                color: tokens.muted,
                              ),
                            ),
                          )
                        : CustomScrollView(
                            slivers: [
                              if (foundItems.isNotEmpty) ...[
                                SliverToBoxAdapter(
                                  child: _CollapsibleExploreSectionHeader(
                                    title: 'Found (${foundItems.length})',
                                    expanded: foundExpanded,
                                    items: foundItems,
                                    tokens: tokens,
                                    onToggle: sectionNotifier.toggleFound,
                                  ),
                                ),
                                if (foundExpanded)
                                  SliverPadding(
                                    padding: const EdgeInsets.only(bottom: 10),
                                    sliver: SliverList.builder(
                                      itemCount: foundItems.length,
                                      itemBuilder: (context, idx) => Padding(
                                        padding: const EdgeInsets.only(
                                          bottom: 8,
                                        ),
                                        child: _buildCard(
                                          foundItems[idx],
                                          tokens,
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                              if (unfoundItems.isNotEmpty) ...[
                                SliverToBoxAdapter(
                                  child: _CollapsibleExploreSectionHeader(
                                    title: 'Unfound (${unfoundItems.length})',
                                    expanded: unfoundExpanded,
                                    items: unfoundItems,
                                    tokens: tokens,
                                    onToggle: sectionNotifier.toggleUnfound,
                                  ),
                                ),
                                if (unfoundExpanded)
                                  SliverList.builder(
                                    itemCount: unfoundItems.length,
                                    itemBuilder: (context, idx) => Padding(
                                      padding: const EdgeInsets.only(bottom: 8),
                                      child: _buildCard(
                                        unfoundItems[idx],
                                        tokens,
                                      ),
                                    ),
                                  ),
                              ],
                              SliverToBoxAdapter(
                                child: SizedBox(
                                  height:
                                      96 + MediaQuery.paddingOf(context).bottom,
                                ),
                              ),
                            ],
                          ),
                  ),
                ],
              ),
      ),
    );
  }
}

class _CollapsibleExploreSectionHeader extends StatelessWidget {
  final String title;
  final bool expanded;
  final List<GeoSpeciesScore> items;
  final ChehakTokens tokens;
  final VoidCallback onToggle;

  const _CollapsibleExploreSectionHeader({
    required this.title,
    required this.expanded,
    required this.items,
    required this.tokens,
    required this.onToggle,
  });

  Widget _starCount(int stars, int count, Color color) {
    final emptyColor = color.withValues(alpha: 0.22);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < 3; i++)
          Icon(
            Icons.star_rounded,
            size: 12.5,
            color: i < stars ? color : emptyColor,
          ),
        const SizedBox(width: 2.5),
        Text(
          '$count',
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
            color: color,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    var rare = 0;
    var uncommon = 0;
    var common = 0;
    for (final s in items) {
      final occ = s.occurrence;
      if (occ >= 0.35) {
        common++;
      } else if (occ >= 0.12) {
        uncommon++;
      } else {
        rare++;
      }
    }

    final palette = _ExploreRarityPalette.of(context, tokens);
    final rareColor = palette.rareStar;
    final uncommonColor = palette.uncommonStar;
    final commonColor = palette.commonStar;

    return InkWell(
      onTap: onToggle,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 2),
        child: Row(
          children: [
            Text(
              title,
              style: TextStyle(
                fontFamily: AppTheme.serifFont,
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: tokens.text,
              ),
            ),
            if (!expanded) ...[
              const SizedBox(width: 10),
              Expanded(
                child: Wrap(
                  spacing: 8,
                  runSpacing: 2,
                  children: [
                    if (rare > 0) _starCount(3, rare, rareColor),
                    if (uncommon > 0) _starCount(2, uncommon, uncommonColor),
                    if (common > 0) _starCount(1, common, commonColor),
                  ],
                ),
              ),
            ] else
              const Spacer(),
            AnimatedRotation(
              turns: expanded ? 0.5 : 0.0,
              duration: const Duration(milliseconds: 180),
              child: Icon(
                Icons.keyboard_arrow_down_rounded,
                size: 20,
                color: tokens.muted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PeriodSegmentedToggle extends StatelessWidget {
  final _ExplorePeriod period;
  final String nowLabel;
  final ChehakTokens tokens;
  final ValueChanged<_ExplorePeriod> onChanged;

  const _PeriodSegmentedToggle({
    required this.period,
    required this.nowLabel,
    required this.tokens,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final onPrimary = Theme.of(context).colorScheme.onPrimary;
    Widget segment(_ExplorePeriod p, String label) {
      final selected = p == period;
      return InkWell(
        onTap: () => onChanged(p),
        borderRadius: BorderRadius.circular(999),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 11),
          decoration: BoxDecoration(
            color: selected ? tokens.accent : Colors.transparent,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Text(
            label,
            maxLines: 1,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              color: selected ? onPrimary : tokens.muted,
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(2.5),
      decoration: BoxDecoration(
        color: tokens.surfaceTint.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: tokens.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          segment(_ExplorePeriod.now, nowLabel),
          segment(_ExplorePeriod.thisMonth, 'Month'),
          segment(_ExplorePeriod.allYear, 'Year'),
        ],
      ),
    );
  }
}

class _RarityFilterPill extends StatelessWidget {
  final String stars;
  final String countLabel;
  final Color starColor;
  final bool selected;
  final ChehakTokens tokens;
  final VoidCallback onTap;

  const _RarityFilterPill({
    required this.stars,
    required this.countLabel,
    required this.starColor,
    required this.selected,
    required this.tokens,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final onPrimary = Theme.of(context).colorScheme.onPrimary;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(999),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7.5),
        decoration: BoxDecoration(
          color: selected
              ? tokens.accent.withValues(alpha: 0.92)
              : tokens.glassFill,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected ? tokens.accent : tokens.glassBorder,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              stars,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: selected ? onPrimary : starColor,
                height: 1.0,
              ),
            ),
            const SizedBox(width: 5),
            Text(
              countLabel,
              style: TextStyle(
                fontSize: 13,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                color: selected ? onPrimary : tokens.muted,
                fontFeatures: const [FontFeature.tabularFigures()],
                height: 1.0,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CollectorBirdCard extends ConsumerStatefulWidget {
  final GeoSpeciesScore item;
  final _RarityTier rarity;
  final _SpeciesStat? stat;
  final bool watched;
  final ChehakTokens tokens;
  final VoidCallback onToggleWatch;

  const _CollectorBirdCard({
    required this.item,
    required this.rarity,
    required this.stat,
    required this.watched,
    required this.tokens,
    required this.onToggleWatch,
  });

  @override
  ConsumerState<_CollectorBirdCard> createState() => _CollectorBirdCardState();
}

class _CollectorBirdCardState extends ConsumerState<_CollectorBirdCard> {
  @override
  void initState() {
    super.initState();
    if (widget.stat != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        ref
            .read(birdThumbnailServiceProvider)
            .requestThumbnail(widget.item.label.scientificName);
      });
    }
  }

  int _starCount() => switch (widget.rarity) {
    _RarityTier.common => 1,
    _RarityTier.uncommon => 2,
    _RarityTier.rare => 3,
  };

  Widget _starRow(Color starColor) {
    final count = _starCount();
    final emptyColor = starColor.withValues(alpha: 0.22);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < 3; i++)
          Padding(
            padding: EdgeInsets.only(right: i == 2 ? 0 : 1.5),
            child: Icon(
              Icons.star_rounded,
              size: 14.5,
              color: i < count ? starColor : emptyColor,
            ),
          ),
      ],
    );
  }

  Widget _logoPlaceholder() {
    return Center(
      child: FractionallySizedBox(
        widthFactor: 0.9,
        heightFactor: 0.9,
        child: Image.asset(
          'assets/images/chehak_logo.png',
          fit: BoxFit.contain,
          alignment: Alignment.center,
          filterQuality: FilterQuality.medium,
        ),
      ),
    );
  }

  Widget _photoPane({required double opacity}) {
    final service = ref.watch(birdThumbnailServiceProvider);
    return Opacity(
      opacity: opacity,
      child: ListenableBuilder(
        listenable: service,
        builder: (context, _) {
          final file = service.cachedFileFor(widget.item.label.scientificName);
          if (file == null) {
            return _logoPlaceholder();
          }
          return Image.file(
            file,
            fit: BoxFit.cover,
            alignment: Alignment.center,
            gaplessPlayback: true,
            errorBuilder: (_, _, _) => _logoPlaceholder(),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = widget.tokens;
    final palette = _ExploreRarityPalette.of(context, tokens);
    final isDark = palette.isDark;
    final isFound = widget.stat != null;
    final isRare = widget.rarity == _RarityTier.rare;
    final isUncommon = widget.rarity == _RarityTier.uncommon;

    final borderColor = isRare
        ? palette.rareOuterBorder
        : (isUncommon ? palette.uncommonBorder : palette.commonBorder);
    final starColor = isRare
        ? palette.rareStar
        : (isUncommon ? palette.uncommonStar : palette.commonStar);

    final innerContent = Stack(
      children: [
        if (isRare)
          Positioned.fill(
            child: IgnorePointer(
              child: CustomPaint(
                painter: _RareCornerSparklesPainter(
                  color: (isDark ? palette.rareStar : const Color(0xFFCBB06A))
                      .withValues(alpha: isDark ? 0.42 : 0.68),
                ),
              ),
            ),
          ),
        ConstrainedBox(
          constraints: BoxConstraints(minHeight: isFound ? 68 : 54),
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Full-bleed bird photo filling the left edge of the card
                Semantics(
                  button: true,
                  label: 'View details for ${widget.item.label.commonName}',
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => _openBirdSummary(context),
                    child: SizedBox(
                      width: 54,
                      child: _photoPane(opacity: isFound ? 1.0 : 0.72),
                    ),
                  ),
                ),
                // Center details: common name, scientific name, optional found stats
                Expanded(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(
                      10,
                      isFound ? 7 : 4,
                      6,
                      isFound ? 7 : 4,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          widget.item.label.commonName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700,
                            color: tokens.text,
                            height: 1.18,
                          ),
                        ),
                        const SizedBox(height: 1.5),
                        Text(
                          widget.item.label.scientificName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            fontStyle: FontStyle.italic,
                            color: tokens.mutedSoft,
                            height: 1.18,
                          ),
                        ),
                        if (isFound) ...[
                          const SizedBox(height: 3.5),
                          Text(
                            '${(widget.stat!.maxConfidence * 100).round()}% · ${widget.stat!.count}×',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              height: 1.15,
                              color: isRare
                                  ? palette.rareStar
                                  : (isUncommon
                                        ? palette.uncommonStar
                                        : palette.commonStar),
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                // Right column: 3-slot stars + matching check/bell badge
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    2,
                    isFound ? 7 : 4,
                    10,
                    isFound ? 7 : 4,
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                    isFound
                        ? Tooltip(
                            message: 'Found',
                            child: Container(
                              width: 20,
                              height: 20,
                              decoration: BoxDecoration(
                                color: isRare
                                    ? const Color(0xFF9B7A3B)
                                    : tokens.accent,
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: Colors.white.withValues(alpha: 0.35),
                                  width: 0.6,
                                ),
                              ),
                              child: Icon(
                                Icons.check_rounded,
                                size: 12.5,
                                color: isRare
                                    ? Colors.white
                                    : Theme.of(context).colorScheme.onPrimary,
                              ),
                            ),
                          )
                        : Tooltip(
                            message: widget.watched ? 'Remove alert' : 'Alert me',
                            child: InkResponse(
                              onTap: widget.onToggleWatch,
                              radius: 18,
                              child: Container(
                                width: 20,
                                height: 20,
                                decoration: BoxDecoration(
                                  color: widget.watched
                                      ? (isRare
                                            ? const Color(0xFF9B7A3B)
                                            : tokens.accent)
                                      : tokens.surface.withValues(alpha: 0.85),
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: widget.watched
                                        ? Colors.white.withValues(alpha: 0.35)
                                        : borderColor.withValues(alpha: 0.7),
                                    width: 0.6,
                                  ),
                                ),
                                child: Icon(
                                  widget.watched
                                      ? Icons.notifications_active_rounded
                                      : Icons.notifications_none_rounded,
                                  size: 12.5,
                                  color: widget.watched
                                      ? (isRare
                                            ? Colors.white
                                            : Theme.of(
                                                context,
                                              ).colorScheme.onPrimary)
                                      : tokens.mutedSoft,
                                ),
                              ),
                            ),
                          ),
                    const SizedBox(height: 4),
                    _starRow(starColor),
                  ],
                ),
              ),
              ],
            ),
          ),
        ),
      ],
    );

    final Widget card = isRare
        ? Container(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: isDark
                    ? const [Color(0xFF342912), Color(0xFF231B0B)]
                    : const [
                        Color(0xFFFFFCF2),
                        Color(0xFFF6ECCE),
                        Color(0xFFF0E2BA),
                      ],
              ),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: borderColor, width: 1.3),
            ),
            padding: const EdgeInsets.all(2.2),
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(11.2),
                border: Border.all(
                  color: palette.rareInnerBorder,
                  width: 0.75,
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: innerContent,
            ),
          )
        : Container(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: isUncommon
                    ? palette.uncommonGradient
                    : palette.commonGradient,
              ),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: borderColor,
                width: isUncommon ? 1.15 : 1.05,
              ),
              boxShadow: palette.cardShadow(isUncommon: isUncommon),
            ),
            clipBehavior: Clip.antiAlias,
            child: innerContent,
          );

    if (isFound && isRare) {
      return InkWell(
        onTap: () => showRareDiscoveryOverlay(
          context,
          commonName: widget.item.label.commonName,
          scientificName: widget.item.label.scientificName,
          confidence: widget.stat!.maxConfidence,
          detectionCount: widget.stat!.count,
        ),
        borderRadius: BorderRadius.circular(14),
        child: card,
      );
    }
    return card;
  }

  void _openBirdSummary(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _ExploreBirdSummarySheet(
        commonName: widget.item.label.commonName,
        scientificName: widget.item.label.scientificName,
        rarity: widget.rarity,
        stat: widget.stat,
        tokens: widget.tokens,
      ),
    );
  }
}

class _ExploreBirdSummarySheet extends ConsumerStatefulWidget {
  final String commonName;
  final String scientificName;
  final _RarityTier rarity;
  final _SpeciesStat? stat;
  final ChehakTokens tokens;

  const _ExploreBirdSummarySheet({
    required this.commonName,
    required this.scientificName,
    required this.rarity,
    required this.stat,
    required this.tokens,
  });

  @override
  ConsumerState<_ExploreBirdSummarySheet> createState() =>
      _ExploreBirdSummarySheetState();
}

class _ExploreBirdSummarySheetState
    extends ConsumerState<_ExploreBirdSummarySheet> {
  final AudioPlayer _player = AudioPlayer();
  StreamSubscription<PlayerState>? _playerStateSub;
  List<BirdDetection> _calls = const [];
  bool _loadingCalls = true;
  String? _playingId;
  int _playSeq = 0;

  @override
  void initState() {
    super.initState();
    _playerStateSub = _player.playerStateStream.listen((state) {
      if (state.processingState == ProcessingState.completed && mounted) {
        setState(() => _playingId = null);
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final service = ref.read(birdThumbnailServiceProvider);
      service.requestThumbnail(widget.scientificName);
      service.requestFullPhoto(widget.scientificName);
    });
    _loadCalls();
  }

  Future<void> _loadCalls() async {
    if (widget.stat == null) {
      if (mounted) setState(() => _loadingCalls = false);
      return;
    }
    try {
      final rows = await DatabaseService.instance.getDetectionsForSpecies(
        widget.scientificName,
      );
      if (!mounted) return;
      setState(() {
        _calls = rows;
        _loadingCalls = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingCalls = false);
    }
  }

  @override
  void dispose() {
    _playerStateSub?.cancel();
    _player.dispose();
    super.dispose();
  }

  bool _canPlay(BirdDetection call) {
    final path = call.clipPath;
    if (path == null || path.isEmpty) return false;
    return File(path).existsSync();
  }

  Future<void> _togglePlay(BirdDetection call) async {
    final path = call.clipPath;
    if (path == null || path.isEmpty) return;

    if (_playingId == call.id) {
      _playSeq++;
      await _player.stop();
      if (mounted) setState(() => _playingId = null);
      return;
    }

    final seq = ++_playSeq;
    try {
      await _player.stop();
      final playablePath = await WavUtils.prepareLoudPlaybackPath(path);
      if (!mounted || seq != _playSeq) return;
      await _player.setFilePath(playablePath);
      if (!mounted || seq != _playSeq) return;
      setState(() => _playingId = call.id);
      await _player.play();
    } catch (_) {
      if (mounted && seq == _playSeq) {
        setState(() => _playingId = null);
      }
    }
  }

  static String _formatOffset(double seconds) {
    final total = seconds.round();
    final mins = total ~/ 60;
    final secs = total % 60;
    return '${mins.toString().padLeft(2, '0')}:${secs.toString().padLeft(2, '0')}';
  }

  Widget _confidencePill(double confidence, {String label = 'Confidence'}) {
    final tokens = widget.tokens;
    final pct = (confidence * 100).round();
    final isStrong = confidence >= 0.75;
    final bg = isStrong ? tokens.accentSoft : tokens.warningBg;
    final fg = isStrong ? tokens.accentText : tokens.warningFg;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        '$label: $pct%',
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: fg,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = widget.tokens;
    final service = ref.watch(birdThumbnailServiceProvider);
    final isFound = widget.stat != null;
    final maxConf = widget.stat?.maxConfidence ?? 0.0;
    final totalCount = _calls.isNotEmpty
        ? _calls.length
        : (widget.stat?.count ?? 0);

    return ChehakBottomSheetFrame(
      title: widget.commonName,
      tokens: tokens,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            widget.scientificName,
            style: TextStyle(
              fontSize: 13.5,
              fontStyle: FontStyle.italic,
              color: tokens.mutedSoft,
            ),
          ),
          const SizedBox(height: 12),
          ListenableBuilder(
            listenable: service,
            builder: (context, _) {
              final fullFile = service.cachedFullPhotoFor(
                widget.scientificName,
              );
              final thumbFile = service.cachedFileFor(widget.scientificName);
              final displayFile = fullFile ?? thumbFile;
              final attribution = displayFile == null
                  ? null
                  : service.attributionFor(widget.scientificName);
              final loadingFull = service.isFullPhotoLoading(
                widget.scientificName,
              );
              final isOnline = service.isOnline;

              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 260),
                    child: AspectRatio(
                      aspectRatio: 4 / 3,
                      child: Container(
                        decoration: BoxDecoration(
                          color: tokens.accentSoft,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: tokens.accent.withValues(alpha: 0.22),
                            width: 0.5,
                          ),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            if (displayFile != null)
                              Image.file(
                                displayFile,
                                fit: BoxFit.cover,
                                alignment: Alignment.center,
                                gaplessPlayback: true,
                                errorBuilder: (_, _, _) => Image.asset(
                                  'assets/images/chehak_logo.png',
                                  fit: BoxFit.cover,
                                  alignment: Alignment.center,
                                  filterQuality: FilterQuality.medium,
                                ),
                              )
                            else
                              Image.asset(
                                'assets/images/chehak_logo.png',
                                fit: BoxFit.cover,
                                alignment: Alignment.center,
                                filterQuality: FilterQuality.medium,
                              ),
                            if (loadingFull)
                              Positioned(
                                right: 10,
                                bottom: 10,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 9,
                                    vertical: 5,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Colors.black.withValues(alpha: 0.55),
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                  child: const Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      SizedBox(
                                        width: 11,
                                        height: 11,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 1.8,
                                          color: Colors.white,
                                        ),
                                      ),
                                      SizedBox(width: 6),
                                      Text(
                                        'Loading full photo',
                                        style: TextStyle(
                                          fontSize: 11,
                                          color: Colors.white,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  if (attribution != null) ...[
                    const SizedBox(height: 5),
                    Text(
                      attribution.displayText,
                      style: TextStyle(
                        fontSize: 10.5,
                        height: 1.3,
                        color: tokens.mutedSoft,
                      ),
                    ),
                  ],
                  if (fullFile == null && !isOnline) ...[
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Icon(
                          Icons.cloud_off_rounded,
                          size: 13,
                          color: tokens.muted,
                        ),
                        const SizedBox(width: 5),
                        Expanded(
                          child: Text(
                            'Offline - unable to fetch picture',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: tokens.muted,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              );
            },
          ),
          const SizedBox(height: 14),
          if (isFound) ...[
            Wrap(
              spacing: 10,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.graphic_eq_rounded,
                      size: 15,
                      color: tokens.muted,
                    ),
                    const SizedBox(width: 5),
                    Text(
                      '$totalCount ${totalCount == 1 ? 'detection' : 'detections'}',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: tokens.text,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
                _confidencePill(maxConf, label: 'Max Confidence'),
              ],
            ),
            const SizedBox(height: 12),
            _buildDiscoverySummaryCard(context, widget.stat!, tokens),
            const SizedBox(height: 12),
            SpeciesExternalLinks(
              scientificName: widget.scientificName,
              commonName: widget.commonName,
              tokens: tokens,
            ),
            const SizedBox(height: 12),
            Divider(height: 1, color: tokens.border),
            const SizedBox(height: 8),
            if (_loadingCalls)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: Center(
                  child: SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: tokens.accent,
                    ),
                  ),
                ),
              )
            else if (_calls.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  'Previously discovered — original sessions were deleted, so audio clips are no longer stored.',
                  style: TextStyle(fontSize: 12.5, color: tokens.muted),
                ),
              )
            else
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (var i = 0; i < _calls.length; i++) ...[
                    if (i > 0) Divider(height: 1, color: tokens.border),
                    _buildCallRow(context, _calls[i], tokens),
                  ],
                ],
              ),
          ] else ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                color: tokens.surfaceTint,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: tokens.border),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.hearing_disabled_rounded,
                    size: 16,
                    color: tokens.mutedSoft,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Not heard yet — detections will appear here once recorded.',
                      style: TextStyle(fontSize: 12.5, color: tokens.muted),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            SpeciesExternalLinks(
              scientificName: widget.scientificName,
              commonName: widget.commonName,
              tokens: tokens,
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _openInMaps(
    BuildContext context,
    double lat,
    double lon,
  ) async {
    final uri = Uri.https('maps.google.com', '/', {'q': '$lat,$lon'});
    try {
      final launched = await launchUrl(
        uri,
        mode: LaunchMode.externalApplication,
      );
      if (!launched && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not open maps app.')),
        );
      }
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not open maps app.')),
        );
      }
    }
  }

  Widget _buildDiscoverySummaryCard(
    BuildContext context,
    _SpeciesStat stat,
    ChehakTokens tokens,
  ) {
    final lastDate = formatSessionDateHeader(stat.lastSeen);
    final lastTime = formatSessionTime(context, stat.lastSeen);
    final firstDate = formatSessionDateHeader(stat.firstSeen);
    final firstTime = formatSessionTime(context, stat.firstSeen);
    final showFirstSeen =
        stat.lastSeen.difference(stat.firstSeen).inMinutes >= 1;

    // Prefer persisted GPS on discovered_species; fall back to newest loaded call.
    double? lat = stat.lastLatitude;
    double? lon = stat.lastLongitude;
    if (lat == null || lon == null) {
      for (final c in _calls) {
        if (c.latitude != null && c.longitude != null) {
          lat = c.latitude;
          lon = c.longitude;
          break;
        }
      }
    }
    final hasGps = lat != null && lon != null;
    final gpsText = hasGps
        ? '${lat.toStringAsFixed(4)}, ${lon.toStringAsFixed(4)}'
        : 'Unavailable';

    Widget infoRow({
      required IconData icon,
      required String label,
      required String value,
      VoidCallback? onTap,
    }) {
      final content = Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        child: Row(
          children: [
            Icon(icon, size: 15, color: tokens.muted),
            const SizedBox(width: 8),
            Text(
              label,
              style: TextStyle(fontSize: 12, color: tokens.muted),
            ),
            const Spacer(),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.end,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: onTap != null ? tokens.accentText : tokens.text,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
            if (onTap != null) ...[
              const SizedBox(width: 4),
              Icon(
                Icons.open_in_new_rounded,
                size: 12.5,
                color: tokens.muted,
              ),
            ],
          ],
        ),
      );
      if (onTap == null) return content;
      return InkWell(onTap: onTap, child: content);
    }

    return Container(
      decoration: BoxDecoration(
        color: tokens.surfaceTint,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: tokens.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          infoRow(
            icon: Icons.schedule_rounded,
            label: 'Last found',
            value: '$lastDate • $lastTime',
          ),
          if (showFirstSeen) ...[
            Divider(height: 1, color: tokens.border),
            infoRow(
              icon: Icons.history_rounded,
              label: 'First found',
              value: '$firstDate • $firstTime',
            ),
          ],
          Divider(height: 1, color: tokens.border),
          infoRow(
            icon: Icons.location_on_outlined,
            label: 'Last location',
            value: gpsText,
            onTap: hasGps ? () => _openInMaps(context, lat!, lon!) : null,
          ),
        ],
      ),
    );
  }

  Widget _buildCallRow(
    BuildContext context,
    BirdDetection call,
    ChehakTokens tokens,
  ) {
    final playable = _canPlay(call);
    final isPlaying = _playingId == call.id;
    final dateStr = formatSessionDateHeader(call.timestamp);
    final timeStr = formatSessionTimeWithSeconds(context, call.timestamp);

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '$dateStr • $timeStr • @ ${_formatOffset(call.offsetSeconds)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: tokens.text,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(height: 3),
                _confidencePill(call.confidence),
              ],
            ),
          ),
          if (playable) ...[
            const SizedBox(width: 10),
            InkWell(
              onTap: () => _togglePlay(call),
              borderRadius: BorderRadius.circular(999),
              child: Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: isPlaying ? tokens.accentSoft : Colors.transparent,
                  border: Border.all(
                    color: tokens.accent.withValues(alpha: 0.45),
                    width: 1.0,
                  ),
                ),
                child: Icon(
                  isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                  size: 19,
                  color: tokens.accentText,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _RareCornerSparklesPainter extends CustomPainter {
  final Color color;

  const _RareCornerSparklesPainter({required this.color});

  void _drawStar(Canvas canvas, Offset c, double r, Paint paint) {
    final p = Path()
      ..moveTo(c.dx, c.dy - r)
      ..quadraticBezierTo(c.dx + r * 0.16, c.dy - r * 0.16, c.dx + r, c.dy)
      ..quadraticBezierTo(c.dx + r * 0.16, c.dy + r * 0.16, c.dx, c.dy + r)
      ..quadraticBezierTo(c.dx - r * 0.16, c.dy + r * 0.16, c.dx - r, c.dy)
      ..quadraticBezierTo(c.dx - r * 0.16, c.dy - r * 0.16, c.dx, c.dy - r)
      ..close();
    canvas.drawPath(p, paint);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill;
    // Top-left pair of delicate sparkles
    _drawStar(canvas, const Offset(9, 10), 4.0, paint);
    _drawStar(canvas, const Offset(16, 6.5), 2.1, paint);
    // Bottom-right pair of delicate sparkles
    _drawStar(canvas, Offset(size.width - 10, size.height - 10), 4.2, paint);
    _drawStar(canvas, Offset(size.width - 17, size.height - 6), 2.2, paint);
  }

  @override
  bool shouldRepaint(covariant _RareCornerSparklesPainter oldDelegate) =>
      oldDelegate.color != color;
}
