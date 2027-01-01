import 'package:material_ui/material_ui.dart';

/// Shared fallback bird illustration shown whenever a species photo is not
/// available locally. Scaled consistently to 80% of its frame across all
/// cards, bottom sheets, and discovery overlays.
class BirdPlaceholderLogo extends StatelessWidget {
  const BirdPlaceholderLogo({super.key});

  static const String assetPath = 'assets/images/chehak_logo.png';

  @override
  Widget build(BuildContext context) {
    return Center(
      child: FractionallySizedBox(
        widthFactor: 0.8,
        heightFactor: 0.8,
        child: Image.asset(
          assetPath,
          fit: BoxFit.contain,
          alignment: Alignment.center,
          filterQuality: FilterQuality.medium,
        ),
      ),
    );
  }
}
