import 'package:flutter_test/flutter_test.dart';
import 'package:zirtech_scanner/kml_export.dart';

void main() {
  final sample = KmlScanSample(
    sequence: 1,
    capturedAt: DateTime.utc(2026, 12, 9, 7, 0),
    latitude: 10.12345678,
    longitude: 106.87654321,
    accuracyMeters: 4.5,
    mode: 'COIL_PI_VLF',
    target: 'Iron & <copper>',
    code: 2,
    gradientUT: 2.8,
    coilDeltaMV: 52,
    resistivityOhmM: 130,
  );

  test('writes KML points with longitude before latitude and escapes XML', () {
    final kml = buildKmlDocument([sample]);
    expect(kml, contains('106.8765432,10.1234568,0'));
    expect(kml, contains('Iron &amp; &lt;copper&gt;'));
    expect(kml, contains('<when>2026-12-09T07:00:00.000Z</when>'));
    expect(kml, contains('gps_accuracy_m'));
    expect(kml,
        contains('METAL ANOMALY · Cell 01 · Iron &amp; &lt;copper&gt; (ID 2)'));
    expect(kml, contains('METAL ANOMALY · FERROUS'));
    expect(kml, contains('<styleUrl>#target_2</styleUrl>'));
    expect(kml, contains('<Style id="target_2">'));
    expect(kml, isNot(contains('<LineString>')));
  });

  test('writes one scan path for multiple samples', () {
    final next = KmlScanSample(
      sequence: 2,
      capturedAt: DateTime.utc(2026, 12, 9, 7, 0, 1),
      latitude: 10.1235,
      longitude: 106.8766,
      accuracyMeters: 5,
      mode: 'COIL_PI_VLF',
      target: 'Iron',
      code: 2,
      gradientUT: 3,
      coilDeltaMV: 50,
      resistivityOhmM: 120,
    );
    final kml = buildKmlDocument([sample, next]);
    expect(RegExp('<LineString>').allMatches(kml), hasLength(1));
    expect(kml, contains('106.8766000,10.1235000,0'));
  });

  test('rejects empty surveys and out-of-range GPS coordinates', () {
    expect(() => buildKmlDocument([]), throwsArgumentError);
    final bad = KmlScanSample(
      sequence: 1,
      capturedAt: DateTime.utc(2026),
      latitude: 95,
      longitude: 106,
      accuracyMeters: 2,
      mode: 'MAG_SCANNER',
      target: 'target',
      code: 1,
      gradientUT: 1,
      coilDeltaMV: 1,
      resistivityOhmM: 1,
    );
    expect(() => buildKmlDocument([bad]), throwsArgumentError);
  });
}
