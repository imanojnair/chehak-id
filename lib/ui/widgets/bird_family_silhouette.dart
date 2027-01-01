import 'package:material_ui/material_ui.dart';

/// Broad bird-family silhouette groups used on offline/unfound Explore cards.
enum BirdFamilySilhouette { owl, kingfisher, heron, raptor, songbird }

/// Classifies a species into one of 5 offline silhouette families using its
/// common and scientific names (zero asset bloat, 100% offline).
BirdFamilySilhouette birdFamilyFor({
  required String commonName,
  required String scientificName,
}) {
  final text = '${commonName.toLowerCase()} ${scientificName.toLowerCase()}';

  if (RegExp(
    r'\b(owl|owlet|scops|barn-owl|boobook|frogmouth|nightjar|strix|athene|bubo|otus|tyto|glaucidium|ninox)\b',
  ).hasMatch(text)) {
    return BirdFamilySilhouette.owl;
  }
  if (RegExp(
    r'\b(kingfisher|bee-eater|roller|hornbill|jacamar|motmot|alcedo|halcyon|ceryle|todiramphus|merops|coracias)\b',
  ).hasMatch(text)) {
    return BirdFamilySilhouette.kingfisher;
  }
  if (RegExp(
    r'\b(heron|egret|stork|ibis|crane|bittern|spoonbill|flamingo|pelican|cormorant|darter|sandpiper|plover|snipe|curlew|godwit|lapwing|jacana|moorhen|coot|rail|ardea|egretta|bubulcus|ciconia|threskiornis|grus)\b',
  ).hasMatch(text)) {
    return BirdFamilySilhouette.heron;
  }
  if (RegExp(
    r'\b(eagle|hawk|kite|falcon|kestrel|harrier|buzzard|vulture|osprey|shikra|sparrowhawk|goshawk|accipiter|buteo|aquila|falco|milvus|circus|gyps|pandion|elanus|haliastur)\b',
  ).hasMatch(text)) {
    return BirdFamilySilhouette.raptor;
  }
  return BirdFamilySilhouette.songbird;
}

/// Refined, field-guide-style vector silhouette for a [BirdFamilySilhouette].
class BirdFamilySilhouetteIcon extends StatelessWidget {
  final BirdFamilySilhouette family;
  final Color color;
  final double size;

  const BirdFamilySilhouetteIcon({
    super.key,
    required this.family,
    required this.color,
    this.size = 64,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(painter: _FamilySilhouettePainter(family, color)),
    );
  }
}

class _FamilySilhouettePainter extends CustomPainter {
  final BirdFamilySilhouette family;
  final Color color;

  const _FamilySilhouettePainter(this.family, this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide / 100.0;
    final ox = (size.width - 100.0 * s) / 2.0;
    final oy = (size.height - 100.0 * s) / 2.0;

    canvas.save();
    canvas.translate(ox, oy);
    canvas.scale(s, s);

    final bodyPaint = Paint()
      ..color = color
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;

    final softLine = Paint()
      ..color = color.withValues(alpha: (color.a * 0.65).clamp(0.0, 1.0))
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;

    final legPaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.85
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;

    switch (family) {
      case BirdFamilySilhouette.owl:
        _drawOwl(canvas, bodyPaint, softLine, legPaint);
      case BirdFamilySilhouette.kingfisher:
        _drawKingfisher(canvas, bodyPaint, softLine, legPaint);
      case BirdFamilySilhouette.heron:
        _drawHeron(canvas, bodyPaint, softLine, legPaint);
      case BirdFamilySilhouette.raptor:
        _drawRaptor(canvas, bodyPaint, softLine, legPaint);
      case BirdFamilySilhouette.songbird:
        _drawSongbird(canvas, bodyPaint, softLine, legPaint);
    }

    canvas.restore();
  }

  /// Dignified perched owl silhouette (three-quarter view, no cartoon eyes).
  void _drawOwl(
    Canvas canvas,
    Paint fill,
    Paint softLine,
    Paint leg,
  ) {
    // Subtle curved branch
    final branch = Path()
      ..moveTo(14, 78)
      ..cubicTo(36, 75, 62, 74, 86, 79);
    canvas.drawPath(branch, softLine);

    final bird = Path()
      // Crown with restrained ear tufts
      ..moveTo(39, 17)
      ..cubicTo(35, 11, 34, 10, 38, 13)
      ..cubicTo(45, 11, 52, 11, 58, 14)
      ..cubicTo(62, 10, 62, 11, 59, 17)
      // Right facial disc edge -> proud broad chest
      ..cubicTo(66, 22, 68, 29, 64, 34)
      ..cubicTo(70, 42, 70, 56, 62, 68)
      // Tapered belly to feathered tarsi
      ..cubicTo(58, 73, 55, 74, 52, 74)
      ..lineTo(44, 74)
      // Short wedge tail curving behind perch
      ..cubicTo(40, 79, 34, 85, 29, 88)
      ..cubicTo(31, 82, 34, 75, 36, 70)
      // Folded back & wing contour upward to nape
      ..cubicTo(30, 59, 30, 45, 36, 33)
      ..cubicTo(33, 27, 34, 21, 39, 17)
      ..close();
    canvas.drawPath(bird, fill);

    // Gripping talons
    canvas.drawLine(const Offset(45, 73), const Offset(44, 77), leg);
    canvas.drawLine(const Offset(53, 73), const Offset(54, 77), leg);
  }

  /// Sleek perched kingfisher profile with smooth sloped forehead & dagger bill.
  void _drawKingfisher(
    Canvas canvas,
    Paint fill,
    Paint softLine,
    Paint leg,
  ) {
    final branch = Path()
      ..moveTo(12, 74)
      ..cubicTo(34, 72, 60, 71, 88, 75);
    canvas.drawPath(branch, softLine);

    final bird = Path()
      // Tail tip rising left
      ..moveTo(11, 61)
      ..lineTo(29, 53)
      // Smooth back & scapulars
      ..cubicTo(35, 42, 41, 31, 49, 25)
      // Rounded crown flowing smoothly into long straight dagger bill
      ..cubicTo(53, 19, 63, 19, 67, 25)
      ..lineTo(92, 30)
      ..cubicTo(93, 30.5, 92, 31.5, 90, 31.8)
      ..lineTo(66, 32.5)
      // Slight throat notch into full compact breast
      ..cubicTo(65, 41, 62, 52, 53, 60)
      ..cubicTo(45, 66, 36, 67, 30, 65)
      // Underside of short straight tail
      ..lineTo(13, 64)
      ..cubicTo(11, 63.5, 10, 62.2, 11, 61)
      ..close();
    canvas.drawPath(bird, fill);

    // Compact legs perched firmly
    canvas.drawLine(const Offset(41, 65), const Offset(40, 73), leg);
    canvas.drawLine(const Offset(46, 64), const Offset(47, 73), leg);
  }

  /// Graceful wading heron / egret with S-curve neck & realistic jointed legs.
  void _drawHeron(
    Canvas canvas,
    Paint fill,
    Paint softLine,
    Paint leg,
  ) {
    // Subtle water ripple
    final ripple = Path()
      ..moveTo(18, 91)
      ..cubicTo(36, 89, 58, 89, 76, 91);
    canvas.drawPath(ripple, softLine);

    final bird = Path()
      // Long pointed bill tip pointing right
      ..moveTo(86, 17)
      ..lineTo(64, 15.5)
      // Flat elegant crown & nape
      ..cubicTo(60, 11, 52, 11, 49, 16)
      // Graceful S-curve back of neck
      ..cubicTo(45, 22, 46, 31, 42, 38)
      // Back & folded wing tapering neatly to tail
      ..cubicTo(31, 42, 22, 50, 17, 62)
      ..cubicTo(24, 62, 34, 61, 43, 58)
      // Full lower belly into chest plumes
      ..cubicTo(52, 54, 57, 47, 56, 38)
      // Delicate breast plume hint
      ..cubicTo(59, 41, 61, 42, 59, 36)
      // Front S-curve of slender neck rising to throat
      ..cubicTo(53, 30, 52, 23, 57, 20)
      ..lineTo(64, 19.5)
      ..lineTo(86, 18.2)
      ..cubicTo(87.2, 17.9, 87.2, 17.2, 86, 17)
      ..close();
    canvas.drawPath(bird, fill);

    // Anatomically jointed wading legs (backward-angled intertarsal joint)
    final leg1 = Path()
      ..moveTo(39, 59)
      ..lineTo(36, 73)
      ..lineTo(38, 90);
    final leg2 = Path()
      ..moveTo(44, 57)
      ..lineTo(48, 72)
      ..lineTo(46, 90);
    canvas.drawPath(leg1, leg);
    canvas.drawPath(leg2, leg);
    // Fine toes resting on ripple
    canvas.drawLine(const Offset(35, 90), const Offset(43, 90), softLine);
    canvas.drawLine(const Offset(43, 90), const Offset(52, 90), softLine);
  }

  /// Commanding perched raptor (hawk / eagle) with hooked bill & long tail.
  void _drawRaptor(
    Canvas canvas,
    Paint fill,
    Paint softLine,
    Paint leg,
  ) {
    final branch = Path()
      ..moveTo(14, 72)
      ..cubicTo(36, 70, 62, 69, 86, 73);
    canvas.drawPath(branch, softLine);

    final bird = Path()
      // Crown — flat-browed fierce raptor silhouette
      ..moveTo(44, 14)
      ..cubicTo(50, 12, 57, 13, 60, 17.5)
      // Distinct cere & cleanly hooked upper mandible
      ..cubicTo(65, 17.5, 68, 20.5, 67, 24.5)
      ..cubicTo(64.5, 22, 62, 21.5, 59, 22)
      // Proud deep curved chest
      ..cubicTo(63, 30, 64, 43, 57, 56)
      // Feathered thigh taper
      ..cubicTo(53, 62, 49, 64, 46, 65)
      // Long straight raptor tail descending below perch
      ..lineTo(34, 92)
      ..lineTo(27, 90)
      ..lineTo(34, 65)
      // Swept folded primary wing & muscular back up to nape
      ..cubicTo(29, 54, 30, 38, 37, 26)
      ..cubicTo(39, 20, 41, 16, 44, 14)
      ..close();
    canvas.drawPath(bird, fill);

    // Sturdy gripping legs
    canvas.drawLine(const Offset(44, 63), const Offset(43, 71), leg);
    canvas.drawLine(const Offset(50, 62), const Offset(51, 71), leg);
  }

  /// Authentic slender passerine / songbird perched on a botanical twig.
  void _drawSongbird(
    Canvas canvas,
    Paint fill,
    Paint softLine,
    Paint leg,
  ) {
    final twig = Path()
      ..moveTo(14, 73)
      ..cubicTo(36, 71, 60, 72, 86, 70);
    canvas.drawPath(twig, softLine);

    final bird = Path()
      // Slender raised tail tip
      ..moveTo(12, 56)
      ..lineTo(33, 47)
      // Graceful arched back & nape
      ..cubicTo(40, 36, 47, 26, 55, 21)
      // Smooth rounded passerine crown
      ..cubicTo(60, 17, 67, 18, 70, 23)
      // Delicate slightly curved bill
      ..lineTo(82, 26.5)
      ..cubicTo(82.5, 27, 82, 27.8, 80.5, 28)
      ..lineTo(70, 28.5)
      // Soft throat curving into natural rounded breast & belly
      ..cubicTo(70, 38, 66, 50, 56, 57)
      ..cubicTo(48, 62, 39, 62, 33, 59)
      // Neat slender undertail
      ..lineTo(14, 59.5)
      ..cubicTo(12, 59.2, 11, 57.5, 12, 56)
      ..close();
    canvas.drawPath(bird, fill);

    // Fine perched legs angled realistically toward the twig
    canvas.drawLine(const Offset(44, 60), const Offset(42, 72), leg);
    canvas.drawLine(const Offset(50, 59), const Offset(50, 71.5), leg);
  }

  @override
  bool shouldRepaint(covariant _FamilySilhouettePainter oldDelegate) =>
      oldDelegate.family != family || oldDelegate.color != color;
}
