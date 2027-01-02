import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/theme/app_theme.dart';
import '../../services/birdnet_service.dart';
import '../widgets/chehak_masthead.dart';
import '../widgets/glass_surface.dart';
import '../widgets/support_development_sheet.dart';

/// App information, model specifications, service/asset credits,
/// and creator attribution.
class AboutScreen extends StatefulWidget {
  final String initialVersion;

  const AboutScreen({super.key, this.initialVersion = '1.0.0'});

  @override
  State<AboutScreen> createState() => _AboutScreenState();
}

class _AboutScreenState extends State<AboutScreen> {
  static final Uri _privacyPolicyUri = Uri.parse(
    'https://theluminair.github.io/chehak-id/privacy-policy.html',
  );
  static final Uri _wikimediaUri = Uri.parse('https://commons.wikimedia.org');
  static final Uri _openMeteoUri = Uri.parse('https://open-meteo.com');

  late String _version = widget.initialVersion;
  String? _buildNumber;

  Future<void> _openExternalUri(
    BuildContext context,
    Uri uri,
    String label,
  ) async {
    try {
      final launched = await launchUrl(
        uri,
        mode: LaunchMode.externalApplication,
      );
      if (!launched && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not open $label link.')),
        );
      }
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not open $label link.')),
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
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return ChehakGlassBackdrop(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: const ChehakMasthead(showBackButton: true, title: 'About'),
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
                  const ChehakWordmark(
                    fontSize: 24,
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 3),
                  Text(
                    _versionBadge,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: tokens.mutedSoft,
                      fontFeatures: const [FontFeature.tabularFigures()],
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
                      Icon(
                        Icons.favorite_rounded,
                        size: 15,
                        color: tokens.accent,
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
                            Text(
                              'BirdNET+',
                              style: TextStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w600,
                                color: tokens.text,
                              ),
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
                            Divider(height: 1, color: tokens.border),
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
                Divider(height: 1, color: tokens.border),
                _CreditRow(
                  icon: Icons.photo_library_outlined,
                  title: 'Wikimedia Commons',
                  subtitlePrefix:
                      'Open-license species photography and thumbnails resolved via Wikipedia & Wikimedia Commons (',
                  linkText: 'commons.wikimedia.org',
                  subtitleSuffix:
                      '). Non-commercial and All Rights Reserved photos are excluded; cached images include creator and license attribution.',
                  onLinkTap: () => _openExternalUri(
                    context,
                    _wikimediaUri,
                    'Wikimedia Commons',
                  ),
                  tokens: tokens,
                ),
                Divider(height: 1, color: tokens.border),
                _CreditRow(
                  icon: Icons.wb_sunny_outlined,
                  title: 'Open-Meteo',
                  subtitlePrefix:
                      'Current and historical weather snapshots for recording sessions (',
                  linkText: 'open-meteo.com',
                  subtitleSuffix: ').',
                  onLinkTap: () =>
                      _openExternalUri(context, _openMeteoUri, 'Open-Meteo'),
                  tokens: tokens,
                ),
              ],
            ),
            const SizedBox(height: 18),
            Center(
              child: Material(
                color: tokens.surfaceTint,
                shape: StadiumBorder(side: BorderSide(color: tokens.border)),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => _openExternalUri(
                    context,
                    _privacyPolicyUri,
                    'privacy policy',
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 7,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.privacy_tip_outlined,
                          size: 14.5,
                          color: tokens.accentText,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          'Privacy Policy',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: tokens.accentText,
                          ),
                        ),
                        const SizedBox(width: 5),
                        Icon(
                          Icons.open_in_new_rounded,
                          size: 12.5,
                          color: tokens.accentText.withValues(alpha: 0.78),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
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
      padding: const EdgeInsets.symmetric(vertical: 8),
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

class _CreditRow extends StatefulWidget {
  final IconData icon;
  final String title;
  final String subtitlePrefix;
  final String linkText;
  final String subtitleSuffix;
  final VoidCallback onLinkTap;
  final ChehakTokens tokens;

  const _CreditRow({
    required this.icon,
    required this.title,
    required this.subtitlePrefix,
    required this.linkText,
    required this.subtitleSuffix,
    required this.onLinkTap,
    required this.tokens,
  });

  @override
  State<_CreditRow> createState() => _CreditRowState();
}

class _CreditRowState extends State<_CreditRow> {
  late TapGestureRecognizer _linkRecognizer;

  @override
  void initState() {
    super.initState();
    _linkRecognizer = TapGestureRecognizer()..onTap = widget.onLinkTap;
  }

  @override
  void didUpdateWidget(covariant _CreditRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.onLinkTap != widget.onLinkTap) {
      _linkRecognizer.onTap = widget.onLinkTap;
    }
  }

  @override
  void dispose() {
    _linkRecognizer.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = widget.tokens;
    final bodyStyle = TextStyle(
      fontSize: 12,
      height: 1.35,
      color: tokens.muted,
    );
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
            child: Icon(widget.icon, size: 17, color: tokens.accentText),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.title,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                    color: tokens.text,
                  ),
                ),
                const SizedBox(height: 2),
                Text.rich(
                  TextSpan(
                    style: bodyStyle,
                    children: [
                      TextSpan(text: widget.subtitlePrefix),
                      TextSpan(
                        text: widget.linkText,
                        recognizer: _linkRecognizer,
                        style: bodyStyle.copyWith(
                          color: tokens.accentText,
                          fontWeight: FontWeight.w600,
                          decoration: TextDecoration.underline,
                          decorationColor: tokens.accentText.withValues(
                            alpha: 0.5,
                          ),
                        ),
                      ),
                      TextSpan(text: widget.subtitleSuffix),
                    ],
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
