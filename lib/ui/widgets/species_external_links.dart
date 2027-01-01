import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/theme/app_theme.dart';
import '../../state/app_providers.dart';

/// Compact row of external reference pills (**eBird**, **Wikipedia**,
/// **iNaturalist**) for reading more about a bird species.
///
/// Uses the exact `ebird_code` and `inat_id` bundled in the BirdNET+ labels CSV
/// to link directly to the species pages on eBird and iNaturalist.
class SpeciesExternalLinks extends ConsumerWidget {
  final String scientificName;
  final String commonName;
  final ChehakTokens tokens;

  const SpeciesExternalLinks({
    super.key,
    required this.scientificName,
    required this.commonName,
    required this.tokens,
  });

  String get _query {
    final sci = scientificName.trim();
    return sci.isNotEmpty ? sci : commonName.trim();
  }

  Future<void> _open(BuildContext context, Uri uri, String label) async {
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
  Widget build(BuildContext context, WidgetRef ref) {
    final q = _query;
    if (q.isEmpty) return const SizedBox.shrink();

    // Watch init state so links resolve directly once labels finish loading.
    ref.watch(birdNetInitProvider);
    final label = ref
        .read(birdNetServiceProvider)
        .findLabelByScientificName(scientificName);
    final ebirdCode = label?.ebirdCode;
    final inatId = label?.inatId;

    final ebirdUri = (ebirdCode != null && ebirdCode.isNotEmpty)
        ? Uri.https('ebird.org', '/species/$ebirdCode')
        : null;
    final wikiUri = Uri.https('en.wikipedia.org', '/wiki/Special:Search', {
      'search': q,
    });
    final inatUri = (inatId != null && inatId.isNotEmpty)
        ? Uri.https('www.inaturalist.org', '/taxa/$inatId')
        : Uri.https('www.inaturalist.org', '/taxa/search', {'q': q});

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          'LEARN MORE',
          style: TextStyle(
            fontSize: 10.5,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.7,
            color: tokens.mutedSoft,
          ),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (ebirdUri != null)
              _LinkPill(
                label: 'eBird',
                tokens: tokens,
                onTap: () => _open(context, ebirdUri, 'eBird'),
              ),
            _LinkPill(
              label: 'Wikipedia',
              tokens: tokens,
              onTap: () => _open(context, wikiUri, 'Wikipedia'),
            ),
            _LinkPill(
              label: 'iNaturalist',
              tokens: tokens,
              onTap: () => _open(context, inatUri, 'iNaturalist'),
            ),
          ],
        ),
      ],
    );
  }
}

class _LinkPill extends StatelessWidget {
  final String label;
  final ChehakTokens tokens;
  final VoidCallback onTap;

  const _LinkPill({
    required this.label,
    required this.tokens,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: tokens.surfaceTint,
      shape: StadiumBorder(side: BorderSide(color: tokens.border)),
      child: InkWell(
        onTap: onTap,
        customBorder: const StadiumBorder(),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: tokens.accentText,
                ),
              ),
              const SizedBox(width: 4),
              Icon(
                Icons.open_in_new_rounded,
                size: 12.5,
                color: tokens.muted,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
