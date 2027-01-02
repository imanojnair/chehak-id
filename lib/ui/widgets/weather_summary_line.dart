import 'package:material_ui/material_ui.dart';

import '../../core/models/weather_snapshot.dart';
import '../../core/theme/app_theme.dart';

/// Shared compact inline weather summary with icons matching Session Summary.
class WeatherSummaryLine extends StatelessWidget {
  final String? condition;
  final String? temperature;
  final String? wind;
  final String? rain;
  final String? clouds;
  final String fallbackText;
  final ChehakTokens tokens;
  final bool expand;
  final bool muted;
  final Key? semanticsKey;
  final Key? contentKey;

  const WeatherSummaryLine({
    super.key,
    required this.condition,
    required this.temperature,
    required this.wind,
    required this.rain,
    required this.clouds,
    required this.tokens,
    this.fallbackText = 'Weather unavailable',
    this.expand = true,
    this.muted = false,
    this.semanticsKey,
    this.contentKey,
  });

  factory WeatherSummaryLine.fromSnapshot({
    Key? key,
    required WeatherSnapshot? weather,
    required bool useMetricUnits,
    required ChehakTokens tokens,
    String fallbackText = 'Weather unavailable',
    bool expand = true,
    bool muted = false,
    Key? semanticsKey,
    Key? contentKey,
  }) {
    final rawCondition = weather?.condition.trim() ?? '';
    final condition =
        rawCondition.isEmpty || rawCondition.toLowerCase() == 'unknown'
        ? null
        : rawCondition;
    final tempC = weather?.temperatureC;
    final temperature = tempC == null
        ? null
        : '${(useMetricUnits ? tempC : tempC * 9 / 5 + 32).toStringAsFixed(1)}°${useMetricUnits ? 'C' : 'F'}';
    final windKmh = weather?.windSpeedKmh;
    final wind = windKmh == null
        ? null
        : '${(useMetricUnits ? windKmh : windKmh * 0.621371).toStringAsFixed(1)} ${useMetricUnits ? 'km/h' : 'mph'}';
    final rainMm = weather?.precipitationMm;
    final rain = (rainMm == null || !rainMm.isFinite)
        ? null
        : '${(useMetricUnits ? rainMm : rainMm * 0.0393701).toStringAsFixed(1)} ${useMetricUnits ? 'mm' : 'in'}';
    final cloudPct = weather?.cloudCoverPercent;
    final clouds = (cloudPct == null || !cloudPct.isFinite)
        ? null
        : '${cloudPct.round()}%';

    return WeatherSummaryLine(
      key: key,
      condition: condition,
      temperature: temperature,
      wind: wind,
      rain: rain,
      clouds: clouds,
      tokens: tokens,
      fallbackText: fallbackText,
      expand: expand,
      muted: muted,
      semanticsKey: semanticsKey,
      contentKey: contentKey,
    );
  }

  @override
  Widget build(BuildContext context) {
    final items = <Widget>[];
    final labels = <String>[];
    final metadataStyle = TextStyle(
      fontSize: muted ? 12 : 13,
      fontWeight: FontWeight.w400,
      color: muted ? tokens.muted : tokens.text,
      fontFeatures: const [FontFeature.tabularFigures()],
    );

    void addItem(IconData icon, String value, {String? semanticLabel}) {
      labels.add(semanticLabel ?? value);
      final children = <Widget>[];
      if (items.isNotEmpty) {
        children.addAll([
          SizedBox(width: muted ? 5 : 6),
          Text('•', style: metadataStyle),
          SizedBox(width: muted ? 5 : 6),
        ]);
      }
      children.addAll([
        Icon(
          icon,
          size: muted ? 13.5 : 15,
          color: muted ? tokens.mutedSoft : tokens.muted,
        ),
        SizedBox(width: muted ? 4 : 6),
        Text(value, maxLines: 1, softWrap: false, style: metadataStyle),
      ]);
      items.add(Row(mainAxisSize: MainAxisSize.min, children: children));
    }

    if (temperature != null) {
      addItem(Icons.thermostat_outlined, temperature!);
    }
    if (wind != null) {
      addItem(Icons.air, wind!, semanticLabel: 'Wind $wind');
    }
    if (clouds != null) {
      addItem(Icons.cloud_outlined, clouds!, semanticLabel: 'Clouds $clouds');
    }
    final rainValue = rain;
    if (rainValue != null) {
      addItem(
        Icons.water_drop_outlined,
        rainValue,
        semanticLabel: 'Rain $rainValue',
      );
    }
    if (items.isEmpty) {
      addItem(Icons.cloud_off_outlined, fallbackText);
    }

    final wrap = Wrap(
      key: contentKey,
      spacing: 0,
      runSpacing: 2,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: items,
    );

    return Semantics(
      key: semanticsKey,
      container: true,
      excludeSemantics: true,
      label: labels.join(' • '),
      child: expand ? SizedBox(width: double.infinity, child: wrap) : wrap,
    );
  }
}
