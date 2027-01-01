enum SunExposure {
  direct('Direct sun'),
  brightIndirect('Bright indirect light'),
  low('Low light');

  final String label;
  const SunExposure(this.label);
}

/// The first spot in a saved list is the active guide selection.
class GrowingSpot {
  final String name;
  final double hours;
  final String shade;
  final String heat;
  /// Null for older spots, unknown drainage or non-container growing.
  final bool? hasDrainageHoles;
  final SunExposure? exposure;

  const GrowingSpot(this.name, this.hours, {
    this.shade = '',
    this.heat = '',
    this.hasDrainageHoles,
    this.exposure,
  });

  GrowingSpot withHours(double value) =>
      GrowingSpot(name, value, shade: shade, heat: heat,
          hasDrainageHoles: hasDrainageHoles, exposure: exposure);

  Map<String, dynamic> toJson() => {
        'name': name,
        'hours': hours,
        'shade': shade,
        'heat': heat,
        if (exposure != null) 'exposure': exposure!.name,
        if (hasDrainageHoles != null) 'hasDrainageHoles': hasDrainageHoles,
      };

  static List<GrowingSpot> decode(Object? raw, double legacyHours) {
    if (raw == null) {
      if (!legacyHours.isFinite || legacyHours < 0 || legacyHours > 8) {
        throw const FormatException('Invalid afternoon sun hours.');
      }
      return [GrowingSpot('My spot', legacyHours)];
    }
    const invalid = FormatException('Invalid growing spots.');
    if (raw is! List || raw.isEmpty) throw invalid;
    final names = <String>{};
    return raw.map((item) {
      if (item is! Map<String, dynamic>) throw invalid;
      final name = item['name'];
      final hours = item['hours'];
      final shade = item['shade'] ?? '';
      final heat = item['heat'] ?? '';
      final holes = item['hasDrainageHoles'];
      final rawExposure = item['exposure'];
      final exposure = SunExposure.values.where((e) => e.name == rawExposure).firstOrNull;
      if (rawExposure != null && exposure == null) throw invalid;
      if (name is! String || name.trim().isEmpty ||
          !names.add(name.trim().toLowerCase()) ||
          hours is! num || !hours.isFinite || hours < 0 || hours > 8 ||
          shade is! String || heat is! String ||
          (holes != null && holes is! bool)) {
        throw invalid;
      }
      return GrowingSpot(name.trim(), hours.toDouble(), shade: shade, heat: heat,
          hasDrainageHoles: holes as bool?, exposure: exposure);
    }).toList();
  }
}
