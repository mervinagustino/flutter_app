import 'dart:io';
import 'package:zirtech_scanner/kml_export.dart';

void main() {
  final samples = [
    KmlScanSample(
      sequence: 1,
      capturedAt: DateTime.utc(2026, 12, 9, 7),
      latitude: 10.12345678,
      longitude: 106.87654321,
      accuracyMeters: 4.5,
      mode: 'COIL_PI_VLF',
      target: 'Iron & <copper>',
      code: 2,
      gradientUT: 2.8,
      coilDeltaMV: 52,
      resistivityOhmM: 130,
    ),
    KmlScanSample(
      sequence: 2,
      capturedAt: DateTime.utc(2026, 12, 9, 7, 0, 1),
      latitude: 10.1235,
      longitude: 106.8766,
      accuracyMeters: 5,
      mode: 'MAG_SCANNER',
      target: 'Magnetic sample',
      code: 1,
      gradientUT: 1.2,
      coilDeltaMV: 12,
      resistivityOhmM: 90,
    ),
  ];
  final kml = buildKmlDocument(samples);
  if (!kml.contains('106.8765432,10.1234568,0') ||
      !kml.contains('Iron &amp; &lt;copper&gt;') ||
      !kml.contains('<LineString>')) {
    throw StateError('KML smoke test failed.');
  }
  File('/tmp/zirtech-scan-smoke.kml').writeAsStringSync(kml);
  stdout.writeln('KML smoke test passed: ${samples.length} geotagged samples.');
}
