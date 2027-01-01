import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/theme/app_theme.dart';
import '../../services/birdnet_service.dart';
import '../../state/app_providers.dart';
import '../widgets/chehak_masthead.dart';
import '../widgets/glass_surface.dart';
import '../widgets/support_development_sheet.dart';

/// App information, model specifications, service/asset credits,
/// and creator attribution.
class AboutScreen extends ConsumerStatefulWidget {
  final String initialVersion;

  const AboutScreen({super.key, this.initialVersion = '1.0.0'});

  @override
  ConsumerState<AboutScreen> createState() => _AboutScreenState();
}

class _AboutScreenState extends ConsumerState<AboutScreen> {
  static final Uri _privacyPolicyUri = Uri.parse(
    'https://theluminair.github.io/chehak-id/privacy-policy.html',
  );

  late String _version = widget.initialVersion;
  String? _buildNumber;

  Future<void> _openPrivacyPolicy(BuildContext context) async {
    try {
      final launched = await launchUrl(
        _privacyPolicyUri,
        mode: LaunchMode.externalApplication,
      );
      if (!launched && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not open privacy policy link.')),
        );
      }
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not open privacy policy link.')),
        );
      }
    }
  }

  @override
  void initState() {
    super.initState();
    _loadPackageInfo();
  }

  Future<void> _loadPackageInfo() async {
    try {
      final info = await PackageInfo.fromPlatform();
      if (!mounted) return;
      setState(() {
        _version = info.version;
        _buildNumber = info.buildNumber;
      });
    } catch (_) {}
  }

  String get _versionBadge {
    if (_buildNumber != null && _buildNumber!.isNotEmpty) {
      return 'Version $_version (Build $_buildNumber)';
    }
    if (_version.contains('+')) {
      final parts = _version.split('+');
      return 'Version ${parts[0]} (Build ${parts[1]})';
    }
    return 'Version $_version';
  }

  @override
  Widget build(BuildContext context) {
    final tokens =
        Theme.of(context).extension<ChehakTokens>() ?? ChehakTokens.light;
    final modelAsync = ref.watch(birdNetInitProvider);
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    final modelStatusLabel = modelAsync.isLoading
        ? 'Loading'
        : (modelAsync.hasError ? 'Unavailable' : 'Ready');
    final modelStatusIsError = modelAsync.hasError;

    return ChehakGlassBackdrop(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: const ChehakMasthead(showBackButton: true),
        body: ListView(
          padding: EdgeInsets.fromLTRB(16, 14, 16, 28 + bottomInset),
          children: [
            // Hero App Card + Creator Tribute
            Container(
              decoration: BoxDecoration(
                color: tokens.surface,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: tokens.border),
              ),
              padding: const EdgeInsets.fromLTRB(18, 22, 18, 18),
              child: Column(
                children: [
                  Container(
                    width: 76,
                    height: 76,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: tokens.surfaceTint,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: tokens.border),
                    ),
                    child: Image.asset(
                      'assets/images/chehak_logo.png',
                      fit: BoxFit.contain,
                      errorBuilder: (_, _, _) => Icon(
                        Icons.eco_rounded,
                        size: 38,
                        color: tokens.accent,
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Chehak ID',
                    style: TextStyle(
                      fontFamily: AppTheme.serifFont,
                      fontSize: 24,
                      fontWeight: FontWeight.w700,
                      color: tokens.text,
                      letterSpacing: -0.3,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Offline-first acoustic bird identification',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 13, color: tokens.muted),
                  ),
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 11,
                      vertical: 4.5,
                    ),
                    decoration: BoxDecoration(
                      color: tokens.accentSoft,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: tokens.accent.withValues(alpha: 0.3),
                      ),
                    ),
                    child: Text(
                      _versionBadge,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: tokens.accentText,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Divider(height: 1, color: tokens.border),
                  const SizedBox(height: 14),
                  Wrap(
                    alignment: WrapAlignment.center,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 4,
                    children: [
                      Text(
                        'Created with',
                        style: TextStyle(fontSize: 13, color: tokens.text),
                      ),
                      const Icon(
                        Icons.favorite_rounded,
                        size: 15,
                        color: Color(0xFFB3261E),
                      ),
                      Text(
                        'for bird lovers everywhere',
                        style: TextStyle(fontSize: 13, color: tokens.text),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'by Manoj Nair',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: tokens.muted,
                    ),
                  ),
                  const SizedBox(height: 10),
                  InkWell(
                    borderRadius: BorderRadius.circular(999),
                    onTap: () => showSupportDevelopmentSheet(
                      context,
                      tokens: tokens,
                    ),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: tokens.surfaceTint,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: tokens.border),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.local_cafe_outlined,
                            size: 14,
                            color: tokens.muted,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            'Buy me a Coffee',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                              color: tokens.muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),

            // Combined Models & Data Credits
            _AboutCard(
              title: 'MODELS & DATA CREDITS',
              tokens: tokens,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 32,
                        height: 32,
                        decoration: BoxDecoration(
                          color: tokens.surfaceTint,
                          borderRadius: BorderRadius.circular(9),
                          border: Border.all(color: tokens.border),
                        ),
                        child: Icon(
                          Icons.graphic_eq_rounded,
                          size: 17,
                          color: tokens.accentText,
                        ),
                      ),
                      const SizedBox(width: 11),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    'BirdNET+',
                                    style: TextStyle(
                                      fontSize: 14.5,
                                      fontWeight: FontWeight.w600,
                                      color: tokens.text,
                                    ),
                                  ),
                                ),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 2.5,
                                  ),
                                  decoration: BoxDecoration(
                                    color: modelStatusIsError
                                        ? tokens.dangerBg
                                        : tokens.accentSoft,
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Container(
                                        width: 6,
                                        height: 6,
                                        decoration: BoxDecoration(
                                          shape: BoxShape.circle,
                                          color: modelStatusIsError
                                              ? tokens.dangerFg
                                              : tokens.accent,
                                        ),
                                      ),
                                      const SizedBox(width: 5),
                                      Text(
                                        modelStatusLabel,
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w600,
                                          color: modelStatusIsError
                                              ? tokens.dangerFg
                                              : tokens.accentText,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Cornell Lab of Ornithology (K. Lisa Yang Center for Conservation Bioacoustics) & Chemnitz University of Technology.',
                              style: TextStyle(
                                fontSize: 12,
                                height: 1.35,
                                color: tokens.muted,
                              ),
                            ),
                            const SizedBox(height: 10),
                            Container(
                              decoration: BoxDecoration(
                                color: tokens.surfaceTint,
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(color: tokens.border),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  _NestedModelRow(
                                    label: 'Acoustic Model',
                                    value: 'BirdNET+ V3.0.1 Global 12K',
                                    meta:
                                        'Pruned FP16 • 11,725 classes • 32 kHz / 3.0s',
                                    tokens: tokens,
                                  ),
                                  Divider(height: 1, color: tokens.border),
                                  _NestedModelRow(
                                    label: 'Geographic Model',
                                    value: BirdNetService.geoModelDisplayName,
                                    meta:
                                        'FP16 • 17,612 species • Location & season filter',
                                    tokens: tokens,
                                  ),
                                  Divider(height: 1, color: tokens.border),
                                  _NestedModelRow(
                                    label: 'Runtime',
                                    value: 'On-device TensorFlow Lite',
                                    meta: 'All audio stays private on your phone',
                                    tokens: tokens,
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                Divider(height: 1, color: tokens.border),
                _CreditRow(
                  icon: Icons.photo_library_outlined,
                  title: 'Wikimedia Commons',
                  subtitle:
                      'Open-license species photography and thumbnails resolved via Wikipedia & Wikimedia Commons (commons.wikimedia.org). Non-commercial and All Rights Reserved photos are excluded; cached images include creator and license attribution.',
                  tokens: tokens,
                ),
                Divider(height: 1, color: tokens.border),
                _CreditRow(
                  icon: Icons.wb_sunny_outlined,
                  title: 'Open-Meteo',
                  subtitle:
                      'Current and historical weather snapshots for recording sessions (open-meteo.com).',
                  tokens: tokens,
                ),
              ],
            ),
            const SizedBox(height: 18),
            Center(
              child: TextButton.icon(
                onPressed: () => _openPrivacyPolicy(context),
                style: TextButton.styleFrom(
                  foregroundColor: tokens.muted,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                ),
                icon: const Icon(Icons.privacy_tip_outlined, size: 15),
                label: const Text(
                  'Privacy Policy',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500),
                ),
              ),
            ),
            const SizedBox(height: 2),
            Text(
              'Chehak ID · Crafted by Manoj Nair',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 11.5, color: tokens.mutedSoft),
            ),
          ],
        ),
      ),
    );
  }
}

class _AboutCard extends StatelessWidget {
  final String title;
  final ChehakTokens tokens;
  final List<Widget> children;

  const _AboutCard({
    required this.title,
    required this.tokens,
    required this.children,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: tokens.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
            child: Text(
              title,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.9,
                color: tokens.muted,
              ),
            ),
          ),
          Divider(height: 1, color: tokens.border),
          ...children,
        ],
      ),
    );
  }
}

class _NestedModelRow extends StatelessWidget {
  final String label;
  final String value;
  final String meta;
  final ChehakTokens tokens;

  const _NestedModelRow({
    required this.label,
    required this.value,
    required this.meta,
    required this.tokens,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(11, 8, 11, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w500,
              color: tokens.mutedSoft,
            ),
          ),
          const SizedBox(height: 1.5),
          Text(
            value,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: tokens.text,
            ),
          ),
          const SizedBox(height: 1),
          Text(
            meta,
            style: TextStyle(
              fontSize: 11.5,
              color: tokens.muted,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

class _CreditRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final ChehakTokens tokens;

  const _CreditRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.tokens,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 11, 14, 11),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: tokens.surfaceTint,
              borderRadius: BorderRadius.circular(9),
              border: Border.all(color: tokens.border),
            ),
            child: Icon(icon, size: 17, color: tokens.accentText),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                    color: tokens.text,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.35,
                    color: tokens.muted,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
