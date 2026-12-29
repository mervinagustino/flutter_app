import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'dart:ui' as ui;
import '../lib/cross_section.dart';

ScanPacketV39 packet(int code) => ScanPacketV39(
      opMode: ScannerOpMode.magScanner,
      gradUT: 0,
      coilDeltaMV: 0,
      ertSpacingM: 0,
      resistivityOhmM: 100,
      code: code,
      target: 'test',
    );

void main() {
  test('scan parser accepts legacy and synchronized records safely', () {
    const legacy =
        r'$SCAN,ERT_TOMO,0.000,0.000,+0.000,+0,+0.0000,+0.0,7,CONCRETE_PROFILE,1.00,180.0*';
    const synchronized =
        r'$SCAN,ERT_TOMO,48.250,47.900,+0.420,+420,+0.0000,+0.0,0,ERT_SOIL,1.00,180.0,1,1*';
    const noMag =
        r'$SCAN,ERT_TOMO,0.000,0.000,+0.000,+0,+0.0000,+0.0,0,ERT_SOIL,1.00,180.0,0,0*';

    final oldPacket = ScanPacketV39.tryParse(legacy);
    expect(oldPacket, isNotNull);
    expect(oldPacket!.opMode, ScannerOpMode.ertTomo);
    expect(oldPacket.magneticDataValid, isFalse);
    expect(oldPacket.magneticAnomaly, isFalse);

    final newPacket = ScanPacketV39.tryParse(synchronized);
    expect(newPacket, isNotNull);
    expect(newPacket!.mBotUT, 48.25);
    expect(newPacket.mTopUT, 47.9);
    expect(newPacket.magneticDataValid, isTrue);
    expect(newPacket.magneticAnomaly, isTrue);
    expect(newPacket.code, 0, reason: 'magnetic hit does not rewrite ERT ID');
    expect(ScanPacketV39.tryParse(noMag)?.magneticDataValid, isFalse);
    expect(ScanPacketV39.tryParse(synchronized.replaceFirst(',1,1*', ',2,1*')),
        isNull,
        reason: 'invalid flag values are rejected');
    expect(ScanPacketV39.tryParse(synchronized.replaceFirst(',1,1*', ',0,1*')),
        isNull,
        reason: 'an anomaly flag requires valid magnetic data');
  });

  test('accepted packets fill cells in fixed row-major order', () {
    final controller = CrossSectionControllerV39();
    controller.startScan();
    for (var i = 0; i < 12; i++) {
      expect(controller.onPacket(packet(i % 8)), isTrue);
    }
    expect(controller.capturedCount, 12);
    expect(controller.packets[0][0]?.target, 'test');
    expect(controller.packets[0][9], isNotNull);
    expect(controller.packets[1][0], isNotNull);
    expect(controller.packets[1][1], isNotNull);
    controller.dispose();
  });

  test('does not capture while idle; caps at 100 and reset clears the grid',
      () {
    final controller = CrossSectionControllerV39();
    expect(controller.onPacket(packet(0)), isFalse);
    expect(controller.capturedCount, 0);
    controller.startScan();
    for (var i = 0; i < 105; i++) {
      controller.onPacket(packet(0));
    }
    expect(controller.capturedCount, 100);
    expect(controller.isFull, isTrue);
    expect(controller.isScanning, isFalse);
    expect(controller.packets[9][9], isNotNull);
    expect(controller.interpolatedAt(4.5, 4.5), 0.0,
        reason: 'a completed grid interpolates intermediate 3D mesh points');
    controller.reset();
    expect(controller.capturedCount, 0);
    expect(
        controller.packets.every((row) => row.every((p) => p == null)), isTrue);
    expect(
        controller.field.every((row) => row.every((v) => v == null)), isTrue);
    controller.dispose();
  });

  test('anomaly styles have palette-independent mapped shapes and colors', () {
    expect(anomalyStyles[2]!.label, 'FERROUS');
    expect(anomalyStyles[2]!.color, const Color(0xFFFF3030));
    expect(anomalyStyles[2]!.shape, AnomalyShape.triangle);
    expect(anomalyStyles[3]!.color, const Color(0xFF00E5FF));
    expect(anomalyStyles[3]!.shape, AnomalyShape.circle);
    expect(anomalyStyles[-1]!.shape, AnomalyShape.square);
    expect(anomalyStyles[6]!.shape, AnomalyShape.wideRectangle);
    final controller = CrossSectionControllerV39();
    final before = anomalyStyles[2]!.color;
    controller.setPalette(HeatmapPalette.inferno);
    expect(anomalyStyles[2]!.color, before);
    controller.dispose();
  });

  test('sparse interpolation ignores missing values and stays locally bounded',
      () {
    final controller = CrossSectionControllerV39();
    expect(controller.interpolatedAt(0, 0), isNull);
    controller.startScan();
    controller.onPacket(packet(2));
    expect(controller.interpolatedAt(0, 0), isNotNull);
    expect(controller.interpolatedAt(9, 9), isNull);
    controller.dispose();
  });

  test('overlay toggles and target layers are independent', () {
    final controller = CrossSectionControllerV39();
    expect(controller.showContours, isTrue);
    expect(controller.isTargetLayerVisible(2), isTrue);
    controller.setContours(false);
    controller.toggleTargetLayer(2);
    expect(controller.showContours, isFalse);
    expect(controller.isTargetLayerVisible(2), isFalse);
    expect(controller.isTargetLayerVisible(3), isTrue);
    controller.setVoxels(true);
    controller.setPeaks(false);
    expect(controller.showVoxels, isTrue);
    expect(controller.showPeaks, isFalse);
    controller.dispose();
  });

  test('2D magnetic candidate ring does not change ERT marker ID', () async {
    final controller = CrossSectionControllerV39();
    controller.startScan();
    controller.onPacket(const ScanPacketV39(
      opMode: ScannerOpMode.ertTomo,
      mBotUT: 48.25,
      mTopUT: 47.90,
      gradUT: .42,
      coilDeltaMV: 0,
      ertSpacingM: 1,
      resistivityOhmM: 180,
      code: 0,
      target: 'ERT_SOIL',
      magneticDataValid: true,
      magneticAnomaly: true,
    ));
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    BilinearCrossSectionPainterV39(controller: controller)
        .paint(canvas, const Size(200, 200));
    final picture = recorder.endRecording();
    final image = await picture.toImage(200, 200);
    final data = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
    var foundRedCandidateRing = false;
    for (var y = 8; y <= 12; y++) {
      for (var x = 18; x <= 20; x++) {
        final offset = (y * 200 + x) * 4;
        if (data.getUint8(offset) > 220 &&
            data.getUint8(offset + 1) < 100 &&
            data.getUint8(offset + 2) < 100) {
          foundRedCandidateRing = true;
        }
      }
    }
    expect(foundRedCandidateRing, isTrue);
    expect(controller.packets[0][0]?.code, 0);
    image.dispose();
    picture.dispose();
    controller.dispose();
  });

  test('MAG acquisition mode sends matching firmware commands', () {
    final commands = <String>[];
    final controller = CrossSectionControllerV39(
      onSendCommand: commands.add,
    );

    controller.setMagAcquisitionMode(MagAcquisitionMode.live);
    expect(controller.magAcquisitionMode, MagAcquisitionMode.live);
    expect(commands, ['maglive1\n']);

    controller.startScan();
    expect(commands, ['maglive1\n', 'maglive1\n', 's\n']);
    expect(controller.scanMessage, contains('sampling automatically'));

    controller.stopScan();
    controller.setMagAcquisitionMode(MagAcquisitionMode.manual);
    expect(commands.sublist(commands.length - 2), ['p\n', 'maglive0\n']);
    controller.dispose();
  });

  testWidgets('PI/VLF live sweep captures one cell at a time from the app',
      (tester) async {
    final commands = <String>[];
    final controller = CrossSectionControllerV39(onSendCommand: commands.add);
    controller
        .onFirmwareMessage('{"event":"MODE_CHANGED","mode":"COIL_PI_VLF"}');
    controller.setMagAcquisitionMode(MagAcquisitionMode.live);
    controller.startScan();

    await tester.pump(const Duration(milliseconds: 300));
    expect(commands.where((command) => command == 'capture\n').length, 1);
    expect(controller.capturePending, isTrue);

    const piPacket = ScanPacketV39(
      opMode: ScannerOpMode.coilPiVlf,
      gradUT: 0,
      coilDeltaMV: 120,
      ertSpacingM: 1,
      resistivityOhmM: 100,
      code: 3,
      target: 'NON_FERROUS',
    );
    expect(controller.onPacket(piPacket), isTrue);
    expect(controller.capturedCount, 1);
    expect(commands.where((command) => command == 'capture\n').length, 1,
        reason: 'the next point waits for the sweep interval');

    await tester.pump(const Duration(milliseconds: 700));
    expect(commands.where((command) => command == 'capture\n').length, 2);
    controller.stopScan();
    controller.dispose();
  });

  test('manual concrete profile syncs its firmware value and config', () {
    final commands = <String>[];
    final controller = CrossSectionControllerV39(onSendCommand: commands.add);
    controller.setSurfaceProfile(SurfaceProfile.concrete);
    expect(commands, ['surf1\n']);
    expect(controller.surfaceProfile, SurfaceProfile.concrete);

    controller.onFirmwareMessage('{"event":"CFG","surf":0}');
    expect(controller.surfaceProfile, SurfaceProfile.automatic);
    controller.dispose();
  });

  test(
      'manual button requests one cell while live mode rejects manual requests',
      () {
    final commands = <String>[];
    final controller = CrossSectionControllerV39(
      onSendCommand: commands.add,
    );
    controller.startScan();
    controller.requestCapture();
    expect(commands.last, 'capture\n');
    controller.clearPending();

    controller.setMagAcquisitionMode(MagAcquisitionMode.live);
    controller.startScan();
    final before = commands.length;
    controller.requestCapture();
    expect(commands.length, before);
    expect(controller.onPacket(packet(2)), isTrue);
    expect(controller.capturedCount, 1);
    expect(controller.scanMessage, contains('LIVE'));
    controller.dispose();
  });

  test('3D marker renderer uses mapped color and silhouette for each ID',
      () async {
    const expected = <int, (Color, AnomalyShape)>{
      2: (Color(0xFFFF3030), AnomalyShape.triangle),
      3: (Color(0xFF00E5FF), AnomalyShape.circle),
      -1: (Color(0xFFD050FF), AnomalyShape.square),
      6: (Color(0xFF168BFF), AnomalyShape.wideRectangle),
      1: (Color(0xFF42E66B), AnomalyShape.diamond),
      4: (Color(0xFFFFB020), AnomalyShape.diamond),
      5: (Color(0xFFFFE34D), AnomalyShape.diamond),
      7: (Color(0xFFB0A8A0), AnomalyShape.square),
      0: (Color(0xFFB7BDB9), AnomalyShape.diamond),
    };

    for (final entry in expected.entries) {
      final style = anomalyStyleForId(entry.key);
      expect(style.color, entry.value.$1, reason: 'ID ${entry.key} color');
      expect(style.shape, entry.value.$2, reason: 'ID ${entry.key} shape');

      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      drawTargetMarker3D(canvas,
          center: const Offset(12, 12), metalId: entry.key, radius: 6);
      final picture = recorder.endRecording();
      final image = await picture.toImage(24, 24);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      expect(bytes, isNotNull);

      List<int> pixelAt(int x, int y) {
        final offset = (y * 24 + x) * 4;
        return [
          bytes!.getUint8(offset),
          bytes.getUint8(offset + 1),
          bytes.getUint8(offset + 2),
          bytes.getUint8(offset + 3),
        ];
      }

      final color = entry.value.$1;
      final argb = color.toARGB32();
      final rgba = [
        (argb >> 16) & 0xff,
        (argb >> 8) & 0xff,
        argb & 0xff,
        255,
      ];
      expect(pixelAt(12, 12), rgba, reason: 'ID ${entry.key} fills its center');
      switch (entry.value.$2) {
        case AnomalyShape.triangle:
          expect(pixelAt(17, 17)[3], 0, reason: 'triangle excludes far corner');
        case AnomalyShape.circle:
          expect(pixelAt(17, 17)[3], 0, reason: 'circle excludes far corner');
        case AnomalyShape.square:
          expect(pixelAt(16, 16), rgba, reason: 'square fills its corner');
        case AnomalyShape.wideRectangle:
          expect(pixelAt(18, 12), rgba,
              reason: 'rectangle extends horizontally');
        case AnomalyShape.diamond:
          expect(pixelAt(15, 13)[3], 255,
              reason: 'diamond fills its diagonal interior');
      }
      image.dispose();
      picture.dispose();
    }
  });

  test('3D painter hit-test returns tapped cell and respects hidden layers',
      () {
    final controller = CrossSectionControllerV39();
    controller.startScan();
    controller.onPacket(packet(2));
    const size = Size(500, 300);
    const cellCenter = Offset(40, 148.8); // projected cell 0,0 at intensity .45
    final painter = Surface3DPainterV39(controller: controller);

    final hit = painter.hitTestMarker(cellCenter, size);
    expect(hit?.row, 0);
    expect(hit?.col, 0);
    expect(hit?.packet.code, 2);

    controller.toggleTargetLayer(2);
    expect(painter.hitTestMarker(cellCenter, size), isNull);
    controller.dispose();
  });

  test('3D view supports full rotation, bounded zoom, pan and reset', () {
    final controller = CrossSectionControllerV39();
    controller.rotateSurface(2 * 3.141592653589793);
    expect(controller.surfaceRotation, closeTo(0, 1e-9));
    controller.rotateSurface(3.141592653589793 / 2);
    controller.zoomSurface(100);
    expect(controller.surfaceZoom, 3.5);
    controller.zoomSurface(.001);
    expect(controller.surfaceZoom, .55);
    controller.panSurface(const Offset(42, -18));
    expect(controller.surfacePan, const Offset(42, -18));
    controller.resetSurfaceView();
    expect(controller.surfaceRotation, 0);
    expect(controller.surfaceZoom, 1);
    expect(controller.surfacePan, Offset.zero);
    controller.dispose();
  });

  test('3D marker hit-testing follows a rotated and zoomed drawing', () {
    final controller = CrossSectionControllerV39();
    controller.startScan();
    controller.onPacket(packet(2));
    controller.rotateSurface(3.141592653589793 / 2);
    controller.zoomSurface(1.4);
    controller.panSurface(const Offset(12, 300));
    // Apply the painter's center-based transform to the projected marker.
    const largeSize = Size(700, 700);
    final before = const Offset(56, 385 - 37.8);
    final delta = before - largeSize.center(Offset.zero);
    final rotated = Offset(-delta.dy, delta.dx) * 1.4;
    final position =
        largeSize.center(Offset.zero) + const Offset(12, 300) + rotated;
    final hit = Surface3DPainterV39(controller: controller)
        .hitTestMarker(position, largeSize);
    expect(hit?.row, 0);
    expect(hit?.col, 0);
    controller.dispose();
  });

  testWidgets('tapping a 3D target opens its metal ID and reading tooltip',
      (tester) async {
    final controller = CrossSectionControllerV39();
    controller.startScan();
    controller.onPacket(ScanPacketV39(
      opMode: ScannerOpMode.magScanner,
      gradUT: 4.25,
      mBotUT: 48.25,
      mTopUT: 47.90,
      coilDeltaMV: 18.5,
      ertSpacingM: 1.0,
      resistivityOhmM: 220.0,
      code: 2,
      target: 'FERROUS',
      magneticDataValid: true,
      magneticAnomaly: true,
    ));
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 500,
          height: 300,
          child: InteractiveSurface3DV39(controller: controller),
        ),
      ),
    ));

    await tester.tapAt(const Offset(40, 149));
    await tester.pump();
    expect(find.textContaining('FERROUS · Metal/Anomaly ID 2'), findsOneWidget);
    expect(find.textContaining('Gradient: 4.25 µT'), findsOneWidget);
    expect(find.textContaining('bottom 48.25 / top 47.90 µT'), findsOneWidget);
    expect(find.textContaining('candidate: yes'), findsOneWidget);
    expect(find.textContaining('Coil: 18.5 mV'), findsOneWidget);
    expect(find.textContaining('220.0 Ω·m'), findsOneWidget);
    controller.dispose();
  });
}
