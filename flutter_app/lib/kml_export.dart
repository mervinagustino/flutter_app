class KmlScanSample {
  final int sequence;
  final DateTime capturedAt;
  final double latitude;
  final double longitude;
  final double accuracyMeters;
  final String mode;
  final String target;
  final int code;
  final double gradientUT;
  final double coilDeltaMV;
  final double resistivityOhmM;

  const KmlScanSample({
    required this.sequence,
    required this.capturedAt,
    required this.latitude,
    required this.longitude,
    required this.accuracyMeters,
    required this.mode,
    required this.target,
    required this.code,
    required this.gradientUT,
    required this.coilDeltaMV,
    required this.resistivityOhmM,
  });

  bool get hasValidCoordinates =>
      latitude.isFinite &&
      longitude.isFinite &&
      latitude >= -90 &&
      latitude <= 90 &&
      longitude >= -180 &&
      longitude <= 180;
}

String buildKmlDocument(List<KmlScanSample> samples,
    {String name = 'Zirtech scan'}) {
  if (samples.isEmpty) {
    throw ArgumentError.value(
        samples, 'samples', 'At least one geotagged scan point is required.');
  }
  if (samples.any((sample) => !sample.hasValidCoordinates)) {
    throw ArgumentError.value(
        samples, 'samples', 'All scan points must have valid GPS coordinates.');
  }

  String xml(String value) => value
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&apos;');

  String styleId(int code) => code < 0 ? 'target_n${-code}' : 'target_$code';
  String colorFor(int code) => switch (code) {
        2 => 'ff3030ff', // ferrous: red (KML uses AABBGGRR)
        3 => 'ffffe500', // non-ferrous: cyan
        -1 => 'ffff50d0', // void: purple
        6 => 'ffff8b16', // water: blue
        1 => 'ff6be642',
        4 => 'ff20b0ff',
        5 => 'ff4de3ff',
        _ => 'ffb9bdb7',
      };
  String targetClass(int code) => switch (code) {
        2 => 'METAL ANOMALY · FERROUS',
        3 => 'METAL ANOMALY · NON-FERROUS',
        -1 => 'VOID ANOMALY',
        6 => 'WATER ANOMALY',
        1 => 'MINERAL SOIL',
        4 => 'ASPHALT',
        5 => 'SAND',
        _ => 'SOIL / UNCLASSIFIED',
      };
  String targetStyle(int code) =>
      '<Style id="${styleId(code)}"><IconStyle><color>${colorFor(code)}</color>'
      '<scale>1.05</scale><Icon><href>https://maps.google.com/mapfiles/kml/shapes/placemark_circle.png</href>'
      '</Icon></IconStyle><LabelStyle><color>${colorFor(code)}</color><scale>0.8</scale></LabelStyle></Style>';

  final out = StringBuffer()
    ..writeln('<?xml version="1.0" encoding="UTF-8"?>')
    ..writeln('<kml xmlns="http://www.opengis.net/kml/2.2">')
    ..writeln('<Document><name>${xml(name)}</name>');

  for (final code in samples.map((sample) => sample.code).toSet()) {
    out.writeln(targetStyle(code));
  }
  out.writeln('<Folder><name>Geotagged scan targets</name>');

  for (final sample in samples) {
    final coords = '${sample.longitude.toStringAsFixed(7)},'
        '${sample.latitude.toStringAsFixed(7)},0';
    final when = sample.capturedAt.toUtc().toIso8601String();
    final namePrefix = sample.code == 2 || sample.code == 3
        ? 'METAL ANOMALY'
        : targetClass(sample.code);
    out
      ..writeln(
          '<Placemark><name>${xml(namePrefix)} · Cell ${sample.sequence.toString().padLeft(2, '0')} · ${xml(sample.target)} (ID ${sample.code})</name>')
      ..writeln(
          '<description>${xml('${targetClass(sample.code)}; mode ${sample.mode}; target ${sample.target}; ID ${sample.code}; gradient ${sample.gradientUT.toStringAsFixed(3)} µT; coil ${sample.coilDeltaMV.toStringAsFixed(1)} mV; resistivity ${sample.resistivityOhmM.toStringAsFixed(1)} Ω·m; GPS accuracy ${sample.accuracyMeters.toStringAsFixed(1)} m.')}</description>')
      ..writeln(
          '<styleUrl>#${styleId(sample.code)}</styleUrl><TimeStamp><when>$when</when></TimeStamp>')
      ..writeln('<ExtendedData>')
      ..writeln(
          '<Data name="classification"><value>${xml(targetClass(sample.code))}</value></Data>')
      ..writeln('<Data name="mode"><value>${xml(sample.mode)}</value></Data>')
      ..writeln(
          '<Data name="target"><value>${xml(sample.target)}</value></Data>')
      ..writeln('<Data name="code"><value>${sample.code}</value></Data>')
      ..writeln(
          '<Data name="gradient_uT"><value>${sample.gradientUT}</value></Data>')
      ..writeln(
          '<Data name="coil_delta_mV"><value>${sample.coilDeltaMV}</value></Data>')
      ..writeln(
          '<Data name="resistivity_ohm_m"><value>${sample.resistivityOhmM}</value></Data>')
      ..writeln(
          '<Data name="gps_accuracy_m"><value>${sample.accuracyMeters}</value></Data>')
      ..writeln(
          '</ExtendedData><Point><coordinates>$coords</coordinates></Point></Placemark>');
  }
  out.writeln('</Folder>');

  if (samples.length > 1) {
    out.writeln(
        '<Placemark><name>Scan path</name><Style><LineStyle><color>ff00d7ff</color><width>3</width></LineStyle></Style>');
    out.writeln('<LineString><tessellate>1</tessellate><coordinates>');
    for (final sample in samples) {
      out.writeln('${sample.longitude.toStringAsFixed(7)},'
          '${sample.latitude.toStringAsFixed(7)},0');
    }
    out.writeln('</coordinates></LineString></Placemark>');
  }

  out.writeln('</Document></kml>');
  return out.toString();
}
