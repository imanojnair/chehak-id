import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'core/models/app_settings.dart';
import 'core/theme/app_theme.dart';
import 'state/app_providers.dart';
import 'ui/screens/explore_screen.dart';
import 'ui/screens/history_screen.dart';
import 'ui/screens/listen_screen.dart';
import 'ui/screens/settings_screen.dart';
import 'ui/widgets/glass_surface.dart';

class ChehakApp extends ConsumerWidget {
  const ChehakApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final themePreset = ref.watch(
      appSettingsProvider.select((value) => value.value?.themePreset),
    );
    final language = ref.watch(
      appSettingsProvider.select((value) => value.value?.appLanguage),
    );
    final activePreset = themePreset ?? AppThemePreset.chehak;

    final activeTheme = switch (activePreset) {
      AppThemePreset.chehak => AppTheme.light(),
      AppThemePreset.iris => AppTheme.iris(),
      AppThemePreset.darkForest => AppTheme.dark(),
    };

    return MaterialApp(
      title: 'Chehak ID',
      debugShowCheckedModeBanner: false,
      locale: (language ?? AppLanguageOption.system).locale,
      theme: activeTheme,
      darkTheme: activeTheme,
      themeMode: ThemeMode.light,
      home: const WithForegroundTask(child: HomeShell()),
    );
  }
}

class HomeShell extends ConsumerStatefulWidget {
  const HomeShell({super.key});

  @override
  ConsumerState<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends ConsumerState<HomeShell> {
  final Set<int> _visitedTabs = {0};
  bool _glassBlurEnabled = false;
  bool _glassBlurEnableScheduled = false;

  Widget _buildTab(int idx) {
    switch (idx) {
      case 0:
        return const ListenScreen();
      case 1:
        return const ExploreScreen();
      case 2:
        return const HistoryScreen();
      case 3:
        return const SettingsScreen();
      default:
        return const SizedBox.shrink();
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens =
        Theme.of(context).extension<ChehakTokens>() ?? ChehakTokens.light;
    final index = ref.watch(activeTabProvider);
    _visitedTabs.add(index);
    if (!_glassBlurEnabled &&
        !_glassBlurEnableScheduled &&
        MediaQuery.sizeOf(context).width > 0) {
      _glassBlurEnableScheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _glassBlurEnabled = true);
      });
    }
    final isLiveListening = ref.watch(
      liveControllerProvider.select((s) => s.isListening),
    );
    void selectTab(int tab) => ref.read(activeTabProvider.notifier).setTab(tab);

    return GlassEffectsScope(
      blurEnabled: _glassBlurEnabled && !isLiveListening,
      child: Scaffold(
        extendBody: true,
        body: ChehakGlassBackdrop(
          child: IndexedStack(
            index: index,
            children: List<Widget>.generate(
              4,
              (i) => _visitedTabs.contains(i)
                  ? _buildTab(i)
                  : const SizedBox.shrink(),
            ),
          ),
        ),
        bottomNavigationBar: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
            child: GlassContainer(
              blur: 24,
              borderRadius: BorderRadius.circular(999),
              tintColor: tokens.surface.withValues(alpha: 0.96),
              borderColor: tokens.borderStrong.withValues(alpha: 0.55),
              borderWidth: 1.0,
              padding: const EdgeInsets.all(5),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.10),
                  blurRadius: 24,
                  offset: const Offset(0, 8),
                ),
                BoxShadow(
                  color: tokens.accent.withValues(alpha: 0.06),
                  blurRadius: 16,
                  offset: const Offset(0, 2),
                ),
              ],
              child: SizedBox(
                height: 54,
                child: Row(
                  children: [
                    _NavItem(
                      label: 'Identify',
                      selected: index == 0,
                      tokens: tokens,
                      onTap: () => selectTab(0),
                      iconBuilder: (color, selected) =>
                          _LiveWaveformMicIcon(color: color, filled: selected),
                    ),
                    _NavItem(
                      label: 'Explore',
                      selected: index == 1,
                      tokens: tokens,
                      onTap: () => selectTab(1),
                      iconBuilder: (color, selected) => Icon(
                        selected
                            ? Icons.explore_rounded
                            : Icons.explore_outlined,
                        size: 23,
                        color: color,
                      ),
                    ),
                    _NavItem(
                      label: 'Field Log',
                      selected: index == 2,
                      tokens: tokens,
                      onTap: () => selectTab(2),
                      iconBuilder: (color, selected) => Icon(
                        selected
                            ? Icons.article_rounded
                            : Icons.article_outlined,
                        size: 23,
                        color: color,
                      ),
                    ),
                    _NavItem(
                      label: 'Settings',
                      selected: index == 3,
                      tokens: tokens,
                      onTap: () => selectTab(3),
                      iconBuilder: (color, selected) => Icon(
                        selected
                            ? Icons.settings_rounded
                            : Icons.settings_outlined,
                        size: 23,
                        color: color,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  final String label;
  final bool selected;
  final ChehakTokens tokens;
  final VoidCallback onTap;
  final Widget Function(Color color, bool selected) iconBuilder;

  const _NavItem({
    required this.label,
    required this.selected,
    required this.tokens,
    required this.onTap,
    required this.iconBuilder,
  });

  @override
  Widget build(BuildContext context) {
    final iconColor = selected ? tokens.accent : tokens.mutedSoft;
    final labelColor = selected ? tokens.text : tokens.mutedSoft;
    final activeFill = Theme.of(context).brightness == Brightness.dark
        ? tokens.accentSoft
        : tokens.accentSoft;

    return Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        splashColor: tokens.accent.withValues(alpha: 0.08),
        highlightColor: Colors.transparent,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            color: selected ? activeFill : Colors.transparent,
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              SizedBox(
                height: 24,
                child: Center(child: iconBuilder(iconColor, selected)),
              ),
              const SizedBox(height: 3),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: labelColor,
                  height: 1.1,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Custom mic + symmetric soundwave bars icon matching the Live ID tab artwork.
class _LiveWaveformMicIcon extends StatelessWidget {
  final Color color;
  final bool filled;

  const _LiveWaveformMicIcon({required this.color, this.filled = true});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        _waveBar(6, color),
        const SizedBox(width: 2),
        _waveBar(12, color),
        const SizedBox(width: 1),
        Icon(
          filled ? Icons.mic_rounded : Icons.mic_none_rounded,
          size: 22,
          color: color,
        ),
        const SizedBox(width: 1),
        _waveBar(12, color),
        const SizedBox(width: 2),
        _waveBar(6, color),
      ],
    );
  }

  Widget _waveBar(double height, Color color) {
    return Container(
      width: 2,
      height: height,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(99),
      ),
    );
  }
}
