import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'kml_export.dart';

enum ScannerOpMode {
  coilPiVlf,
  magScanner,
  ertTomo,
}

enum MagAcquisitionMode { manual, live }

enum SurfaceProfile { automatic, concrete, asphalt, sand }

extension SurfaceProfileDetails on SurfaceProfile {
  String get label => switch (this) {
        SurfaceProfile.automatic => 'Automatic / soil',
        SurfaceProfile.concrete => 'Concrete profile',
        SurfaceProfile.asphalt => 'Asphalt profile',
        SurfaceProfile.sand => 'Sand profile',
      };

  int get firmwareValue => index;
}

enum HeatmapPalette { terrain, viridis, inferno, ocean, plasma, grayscale }

extension HeatmapPaletteDetails on HeatmapPalette {
  String get label => switch (this) {
        HeatmapPalette.terrain => 'Terrain',
        HeatmapPalette.viridis => 'Viridis',
        HeatmapPalette.inferno => 'Inferno',
        HeatmapPalette.ocean => 'Ocean',
        HeatmapPalette.plasma => 'Plasma',
        HeatmapPalette.grayscale => 'Grayscale',
      };

  List<Color> get colors => switch (this) {
        HeatmapPalette.terrain => const [
            Color(0xFF004D80),
            Color(0xFF0088FF),
            Color(0xFF2ECC71),
            Color(0xFFFFC107),
            Color(0xFFFF3D00)
          ],
        HeatmapPalette.viridis => const [
            Color(0xFF440154),
            Color(0xFF3B528B),
            Color(0xFF21918C),
            Color(0xFF5EC962),
            Color(0xFFFDE725)
          ],
        HeatmapPalette.inferno => const [
            Color(0xFF000004),
            Color(0xFF57106E),
            Color(0xFFBC3754),
            Color(0xFFF98E09),
            Color(0xFFFCFFA4)
          ],
        HeatmapPalette.ocean => const [
            Color(0xFF001B44),
            Color(0xFF005F9E),
            Color(0xFF22B8CF),
            Color(0xFF80E8D0),
            Color(0xFFE7FFF4)
          ],
        HeatmapPalette.plasma => const [
            Color(0xFF0D0887),
            Color(0xFF7E03A8),
            Color(0xFFCC4778),
            Color(0xFFF89540),
            Color(0xFFF0F921)
          ],
        HeatmapPalette.grayscale => const [
            Color(0xFF090909),
            Color(0xFF414141),
            Color(0xFF858585),
            Color(0xFFC8C8C8),
            Color(0xFFF7F7F7)
          ],
      };
}

class ScanPacketV39 {
  final ScannerOpMode opMode;
  final double mBotUT;
  final double mTopUT;
  final double gradUT;
  final double coilDeltaMV;
  final double ertSpacingM;
  final double resistivityOhmM;
  final int code;
  final String target;
  final bool magneticDataValid;
  final bool magneticAnomaly;

  const ScanPacketV39({
    required this.opMode,
    this.mBotUT = 0,
    this.mTopUT = 0,
    required this.gradUT,
    required this.coilDeltaMV,
    required this.ertSpacingM,
    required this.resistivityOhmM,
    required this.code,
    required this.target,
    this.magneticDataValid = false,
    this.magneticAnomaly = false,
  });

  static ScanPacketV39? tryParse(String rawLine) {
    final trimmed = rawLine.trim();
    if (!trimmed.startsWith(r'$SCAN,') || !trimmed.endsWith('*')) {
      return null;
    }
    final parts = trimmed.substring(6, trimmed.length - 1).split(',');
    if (parts.length != 11 && parts.length != 13) return null;

    final modeRaw = parts[0].trim().toUpperCase();
    final ScannerOpMode mode;
    if (modeRaw == 'COIL_PI_VLF') {
      mode = ScannerOpMode.coilPiVlf;
    } else if (modeRaw == 'ERT_TOMO') {
      mode = ScannerOpMode.ertTomo;
    } else if (modeRaw == 'MAG_SCANNER') {
      mode = ScannerOpMode.magScanner;
    } else {
      return null;
    }

    final mBot = double.tryParse(parts[1]);
    final mTop = double.tryParse(parts[2]);
    final gradU = double.tryParse(parts[3]);
    final coilMV = double.tryParse(parts[6]);
    final codeVal = int.tryParse(parts[7]);
    final label = parts[8].trim();
    final spacing = double.tryParse(parts[9]);
    final rho = double.tryParse(parts[10]);
    final flagsValid = parts.length == 11 ||
        ((parts[11].trim() == '0' || parts[11].trim() == '1') &&
            (parts[12].trim() == '0' || parts[12].trim() == '1'));

    if (mBot == null ||
        mTop == null ||
        gradU == null ||
        coilMV == null ||
        codeVal == null ||
        spacing == null ||
        rho == null ||
        label.isEmpty ||
        !mBot.isFinite ||
        !mTop.isFinite ||
        !gradU.isFinite ||
        !coilMV.isFinite ||
        !spacing.isFinite ||
        !rho.isFinite ||
        !flagsValid ||
        (parts.length == 13 &&
            parts[12].trim() == '1' &&
            parts[11].trim() != '1')) {
      return null;
    }

    return ScanPacketV39(
      opMode: mode,
      mBotUT: mBot,
      mTopUT: mTop,
      gradUT: gradU,
      coilDeltaMV: coilMV,
      ertSpacingM: spacing,
      resistivityOhmM: rho,
      code: codeVal,
      target: label,
      magneticDataValid: parts.length == 13 && parts[11].trim() == '1',
      magneticAnomaly: parts.length == 13 && parts[12].trim() == '1',
    );
  }
}

class ScanGeoFix {
  final double latitude;
  final double longitude;
  final double accuracyMeters;
  final DateTime capturedAt;

  const ScanGeoFix({
    required this.latitude,
    required this.longitude,
    required this.accuracyMeters,
    required this.capturedAt,
  });

  bool get isValid =>
      latitude.isFinite &&
      longitude.isFinite &&
      accuracyMeters.isFinite &&
      latitude >= -90 &&
      latitude <= 90 &&
      longitude >= -180 &&
      longitude <= 180 &&
      accuracyMeters >= 0;
}

enum AnomalyShape { triangle, circle, square, wideRectangle, diamond }

class AnomalyStyle {
  final String label;
  final Color color;
  final AnomalyShape shape;
  const AnomalyStyle(this.label, this.color, this.shape);
}

const Map<int, AnomalyStyle> anomalyStyles = {
  2: AnomalyStyle('FERROUS', Color(0xFFFF3030), AnomalyShape.triangle),
  3: AnomalyStyle('NON_FERROUS', Color(0xFF00E5FF), AnomalyShape.circle),
  -1: AnomalyStyle('VOID', Color(0xFFD050FF), AnomalyShape.square),
  6: AnomalyStyle('WATER', Color(0xFF168BFF), AnomalyShape.wideRectangle),
  1: AnomalyStyle('MINERAL_SOIL', Color(0xFF42E66B), AnomalyShape.diamond),
  4: AnomalyStyle('ASPHALT', Color(0xFFFFB020), AnomalyShape.diamond),
  5: AnomalyStyle('SAND', Color(0xFFFFE34D), AnomalyShape.diamond),
  7: AnomalyStyle('CONCRETE PROFILE', Color(0xFFB0A8A0), AnomalyShape.square),
  0: AnomalyStyle('SOIL', Color(0xFFB7BDB9), AnomalyShape.diamond),
};

AnomalyStyle anomalyStyleForId(int metalId) =>
    anomalyStyles[metalId] ??
    const AnomalyStyle('UNKNOWN', Color(0xFFB7BDB9), AnomalyShape.diamond);

class ScanMarkerHitV39 {
  final int row;
  final int col;
  final ScanPacketV39 packet;

  const ScanMarkerHitV39({
    required this.row,
    required this.col,
    required this.packet,
  });
}

class CrossSectionControllerV39 extends ChangeNotifier {
  static const int gridSize = 10, maxSamples = 100;
  static const double interpolationCutoff =
      1.5; // cell units; distant cells remain blank
  final int columns;
  final void Function(String cmd)? onSendCommand;
  HeatmapPalette palette = HeatmapPalette.terrain;
  bool showGridLines = true, bilinearSmoothing = true;
  bool showContours = true, showVoxels = false, showPeaks = true;
  bool showTargetLayers = true;
  final Set<int> visibleTargetCodes = Set<int>.of(anomalyStyles.keys);
  SurfaceProfile surfaceProfile = SurfaceProfile.automatic;
  double ertCurrentMA = 10, wetMaxOhmM = 55, dryMinOhmM = 450;
  double _previousFirmwareDryMin = 450;
  String firmwareVersion = 'unknown', firmwareMode = 'MAG_SCANNER';
  bool isScanning = false, isFull = false, capturePending = false;
  double surfaceRotation = 0, surfaceZoom = 1;
  Offset surfacePan = Offset.zero;
  MagAcquisitionMode magAcquisitionMode = MagAcquisitionMode.manual;
  int cursorCol = 0, capturedCount = 0;
  String scanMessage = 'Start a scan, then capture one cell at a time.';
  ScanPacketV39? latest;
  Timer? _pendingTimer;
  Timer? _sweepTimer;
  late List<List<double?>> _field;
  late List<List<ScanPacketV39?>> _packets;
  CrossSectionControllerV39({int columns = 10, this.onSendCommand})
      : columns = 10 {
    _resetMatrices();
  }
  List<List<double?>> get field => _field;
  List<List<ScanPacketV39?>> get packets => _packets;
  void _resetMatrices() {
    _field =
        List.generate(gridSize, (_) => List<double?>.filled(gridSize, null));
    _packets = List.generate(
        gridSize, (_) => List<ScanPacketV39?>.filled(gridSize, null));
  }

  void setShowGridLines(bool v) {
    showGridLines = v;
    notifyListeners();
  }

  void setBilinearSmoothing(bool v) {
    bilinearSmoothing = v;
    notifyListeners();
  }

  void setContours(bool value) {
    showContours = value;
    notifyListeners();
  }

  void setVoxels(bool value) {
    showVoxels = value;
    notifyListeners();
  }

  void setPeaks(bool value) {
    showPeaks = value;
    notifyListeners();
  }

  void setTargetLayers(bool value) {
    showTargetLayers = value;
    notifyListeners();
  }

  void toggleTargetLayer(int code) {
    if (!visibleTargetCodes.add(code)) visibleTargetCodes.remove(code);
    notifyListeners();
  }

  bool isTargetLayerVisible(int code) => visibleTargetCodes.contains(code);

  void setSurfaceProfile(SurfaceProfile value) {
    if (surfaceProfile == value) return;
    surfaceProfile = value;
    onSendCommand?.call('surf${value.firmwareValue}\n');
    notifyListeners();
  }

  void setPalette(HeatmapPalette value) {
    palette = value;
    notifyListeners();
  }

  void rotateSurface(double radians) {
    if (!radians.isFinite) return;
    surfaceRotation = (surfaceRotation + radians) % (math.pi * 2);
    notifyListeners();
  }

  void zoomSurface(double factor) {
    if (!factor.isFinite || factor <= 0) return;
    surfaceZoom = (surfaceZoom * factor).clamp(.55, 3.5).toDouble();
    notifyListeners();
  }

  void panSurface(Offset delta) {
    if (!delta.dx.isFinite || !delta.dy.isFinite) return;
    surfacePan = Offset(
      (surfacePan.dx + delta.dx).clamp(-1000.0, 1000.0).toDouble(),
      (surfacePan.dy + delta.dy).clamp(-1000.0, 1000.0).toDouble(),
    );
    notifyListeners();
  }

  void resetSurfaceView() {
    surfaceRotation = 0;
    surfaceZoom = 1;
    surfacePan = Offset.zero;
    notifyListeners();
  }

  void updateErtSettings(
      {required double currentMA,
      required double wetMax,
      required double dryMin}) {
    if (!currentMA.isFinite || !wetMax.isFinite || !dryMin.isFinite) return;
    ertCurrentMA = currentMA.clamp(0.1, 2000.0).toDouble();
    wetMaxOhmM = wetMax.clamp(1.0, 9990.0).toDouble();
    dryMinOhmM = dryMin.clamp(wetMaxOhmM + 1, 10000.0).toDouble();
    onSendCommand?.call('erti${ertCurrentMA.toStringAsFixed(1)}\n');
    if (wetMaxOhmM >= _previousFirmwareDryMin) {
      onSendCommand?.call('ertd${dryMinOhmM.toStringAsFixed(1)}\n');
      onSendCommand?.call('ertw${wetMaxOhmM.toStringAsFixed(1)}\n');
    } else {
      onSendCommand?.call('ertw${wetMaxOhmM.toStringAsFixed(1)}\n');
      onSendCommand?.call('ertd${dryMinOhmM.toStringAsFixed(1)}\n');
    }
    _previousFirmwareDryMin = dryMinOhmM;
    notifyListeners();
  }

  void setMagAcquisitionMode(MagAcquisitionMode value) {
    if (magAcquisitionMode == value) return;
    magAcquisitionMode = value;
    if (value == MagAcquisitionMode.manual) {
      _sweepTimer?.cancel();
      _sweepTimer = null;
    }
    onSendCommand?.call(
        value == MagAcquisitionMode.live && firmwareMode == 'MAG_SCANNER'
            ? 'maglive1\n'
            : 'maglive0\n');
    scanMessage = value == MagAcquisitionMode.live
        ? 'Live sweep selected · automatic next-cell capture about every 700 ms.'
        : 'Manual mode selected · capture with the app or GPIO14 button.';
    notifyListeners();
  }

  void startScan() {
    if (isFull) reset();
    clearPending();
    isScanning = true;
    scanMessage = magAcquisitionMode == MagAcquisitionMode.live &&
            firmwareMode == 'MAG_SCANNER'
        ? 'MAG live scan armed · sampling automatically.'
        : 'Scan armed. Capture the next cell.';
    final firmwareMagLive = magAcquisitionMode == MagAcquisitionMode.live &&
        firmwareMode == 'MAG_SCANNER';
    onSendCommand?.call(firmwareMagLive ? 'maglive1\n' : 'maglive0\n');
    onSendCommand?.call('s\n');
    if (magAcquisitionMode == MagAcquisitionMode.live &&
        firmwareMode != 'MAG_SCANNER') {
      _scheduleSweepCapture(const Duration(milliseconds: 300));
    }
    notifyListeners();
  }

  void _scheduleSweepCapture(
      [Duration delay = const Duration(milliseconds: 700)]) {
    _sweepTimer?.cancel();
    _sweepTimer = Timer(delay, () {
      _sweepTimer = null;
      if (isScanning &&
          !isFull &&
          magAcquisitionMode == MagAcquisitionMode.live &&
          firmwareMode != 'MAG_SCANNER') {
        requestCapture();
      }
    });
  }

  void stopScan() {
    _sweepTimer?.cancel();
    _sweepTimer = null;
    isScanning = false;
    clearPending();
    scanMessage = 'Scan stopped. Start begins a new grid.';
    onSendCommand?.call('p\n');
    notifyListeners();
  }

  void requestCapture() {
    if (!isScanning ||
        capturePending ||
        isFull ||
        (firmwareMode == 'MAG_SCANNER' &&
            magAcquisitionMode == MagAcquisitionMode.live)) return;
    capturePending = true;
    scanMessage = 'Waiting for one sensor reading…';
    _pendingTimer?.cancel();
    _pendingTimer = Timer(const Duration(seconds: 8), () {
      clearPending();
      scanMessage = 'No sample received; try the button again.';
      if (magAcquisitionMode == MagAcquisitionMode.live &&
          firmwareMode != 'MAG_SCANNER') {
        _scheduleSweepCapture();
      }
      notifyListeners();
    });
    onSendCommand?.call('capture\n');
    notifyListeners();
  }

  void clearPending() {
    _pendingTimer?.cancel();
    _pendingTimer = null;
    capturePending = false;
  }

  void onFirmwareMessage(String line) {
    try {
      final decoded = jsonDecode(line);
      if (decoded is! Map<String, dynamic>) return;
      final event = decoded['event'];
      if (event == 'CFG') {
        firmwareVersion = (decoded['ver'] ?? firmwareVersion).toString();
        final current = decoded['ert_mA'],
            wet = decoded['wet_max'],
            dry = decoded['dry_min'];
        if (current is num && current.toDouble().isFinite)
          ertCurrentMA = current.toDouble();
        if (wet is num && wet.toDouble().isFinite) wetMaxOhmM = wet.toDouble();
        if (dry is num && dry.toDouble().isFinite) dryMinOhmM = dry.toDouble();
        if (dryMinOhmM <= wetMaxOhmM) dryMinOhmM = wetMaxOhmM + 1;
        _previousFirmwareDryMin = dryMinOhmM;
        final profile = decoded['surf'];
        if (profile is num && profile.toInt() >= 0 && profile.toInt() <= 3) {
          surfaceProfile = SurfaceProfile.values[profile.toInt()];
        }
      } else if (event == 'CALIBRATING') {
        scanMessage =
            (decoded['msg'] ?? 'Ground balancing in progress…').toString();
      } else if (event == 'CALIBRATED') {
        final samples = decoded['samples'] ?? 0;
        scanMessage =
            'Software ground offset complete · $samples fresh samples.';
      } else if (event == 'CALIBRATION_FAILED') {
        scanMessage =
            'Ground balance failed (${decoded['reason'] ?? 'sensor unavailable'}); check the sensors and recalibrate.';
      } else if (event == 'MODE_CHANGED') {
        firmwareMode = (decoded['mode'] ?? firmwareMode).toString();
        onSendCommand?.call(magAcquisitionMode == MagAcquisitionMode.live &&
                firmwareMode == 'MAG_SCANNER'
            ? 'maglive1\n'
            : 'maglive0\n');
        if (isScanning &&
            magAcquisitionMode == MagAcquisitionMode.live &&
            firmwareMode != 'MAG_SCANNER') {
          _scheduleSweepCapture(const Duration(milliseconds: 300));
        }
      } else if (event == 'SCAN_COMPLETE') {
        isFull = capturedCount >= maxSamples;
        isScanning = false;
        clearPending();
        scanMessage = isFull
            ? 'All 100 cells captured.'
            : 'Scanner stopped before all cells were captured.';
      } else if (event == 'CAPTURE_ERROR') {
        clearPending();
        scanMessage = 'No valid sensor reading; retry this cell.';
        if (magAcquisitionMode == MagAcquisitionMode.live &&
            firmwareMode != 'MAG_SCANNER') {
          _scheduleSweepCapture();
        }
      } else if (event == 'CAPTURE_REJECTED') {
        scanMessage = 'A capture is already waiting.';
      } else if (event == 'BT_DISCONNECTED') {
        isScanning = false;
        clearPending();
        scanMessage = 'Bluetooth disconnected; scan is paused.';
      }
      notifyListeners();
    } on FormatException {/* ordinary scan records are not JSON */}
  }

  bool onPacket(ScanPacketV39 pkt) {
    latest = pkt;
    if (!isScanning || isFull || capturedCount >= maxSamples) {
      notifyListeners();
      return false;
    }
    clearPending();
    final index = capturedCount,
        col = index % gridSize,
        row = index ~/ gridSize;
    _packets[row][col] = pkt;
    _field[row][col] = intensityFor(pkt);
    capturedCount++;
    scanMessage = magAcquisitionMode == MagAcquisitionMode.live &&
            pkt.opMode == ScannerOpMode.magScanner
        ? 'LIVE · Cell $capturedCount/100 · ${anomalyStyles[pkt.code]?.label ?? 'UNKNOWN'}'
        : 'Cell $capturedCount/100 · ${anomalyStyles[pkt.code]?.label ?? 'UNKNOWN'}';
    cursorCol =
        capturedCount < maxSamples ? capturedCount % gridSize : gridSize - 1;
    if (capturedCount == maxSamples) {
      _sweepTimer?.cancel();
      _sweepTimer = null;
      isFull = true;
      isScanning = false;
      onSendCommand?.call('p\n');
    } else if (magAcquisitionMode == MagAcquisitionMode.live &&
        pkt.opMode != ScannerOpMode.magScanner) {
      _scheduleSweepCapture();
    }
    notifyListeners();
    return true;
  }

  void reset() {
    _sweepTimer?.cancel();
    _sweepTimer = null;
    clearPending();
    isScanning = false;
    _resetMatrices();
    cursorCol = 0;
    capturedCount = 0;
    isFull = false;
    latest = null;
    scanMessage = 'Start a scan, then capture one cell at a time.';
    notifyListeners();
  }

  double intensityFor(ScanPacketV39 pkt) {
    if (pkt.opMode == ScannerOpMode.ertTomo) {
      if (pkt.resistivityOhmM <= wetMaxOhmM) return -.85;
      if (pkt.resistivityOhmM >= dryMinOhmM) return .90;
      return (((pkt.resistivityOhmM - wetMaxOhmM) /
                  (dryMinOhmM - wetMaxOhmM) *
                  2) -
              1)
          .clamp(-.6, .6)
          .toDouble();
    }
    if (pkt.code == 2 || pkt.gradUT >= 2.5)
      return (pkt.gradUT / 10).clamp(.45, 1.0).toDouble();
    if (pkt.code == -1 || pkt.gradUT <= -.3)
      return -(pkt.gradUT.abs() / 3).clamp(.35, 1.0).toDouble();
    if (pkt.code == 3 || pkt.coilDeltaMV.abs() >= 50)
      return (pkt.coilDeltaMV.abs() / 500).clamp(.30, .95).toDouble();
    return 0;
  }

  double? interpolatedAt(double col, double row) {
    double sum = 0, weights = 0;
    for (var r = 0; r < gridSize; r++) {
      for (var c = 0; c < gridSize; c++) {
        final v = _field[r][c];
        if (v == null) continue;
        final d = (c - col) * (c - col) + (r - row) * (r - row);
        if (d == 0) return v;
        if (d > interpolationCutoff * interpolationCutoff) continue;
        final w = 1 / d;
        sum += v * w;
        weights += w;
      }
    }
    return weights == 0 ? null : sum / weights;
  }

  double? displayedAt(double col, double row) {
    final measured = _field[row.round().clamp(0, gridSize - 1).toInt()]
        [col.round().clamp(0, gridSize - 1).toInt()];
    if (measured != null) return measured;
    return bilinearSmoothing ? interpolatedAt(col, row) : null;
  }

  Color colorFromIntensity(double v) {
    final stops = palette.colors,
        scaled = ((v.clamp(-1.0, 1.0).toDouble() + 1) / 2) *
            (palette.colors.length - 1);
    final i = scaled.floor().clamp(0, stops.length - 2).toInt();
    return Color.lerp(stops[i], stops[i + 1], scaled - i) ?? stops[i];
  }

  @override
  void dispose() {
    _sweepTimer?.cancel();
    _sweepTimer = null;
    clearPending();
    super.dispose();
  }
}

typedef _ContourProjector = Offset Function(
    double col, double row, double value);

void _drawContours(
  Canvas canvas,
  CrossSectionControllerV39 controller,
  _ContourProjector project,
) {
  if (!controller.showContours) return;
  const levels = [-.75, -.5, -.25, 0.0, .25, .5, .75];
  final paint = Paint()
    ..color = Colors.white.withValues(alpha: .42)
    ..style = PaintingStyle.stroke
    ..strokeWidth = .8;
  for (final level in levels) {
    for (var row = 0; row < 9; row++) {
      for (var col = 0; col < 9; col++) {
        final values = [
          controller.displayedAt(col.toDouble(), row.toDouble()),
          controller.displayedAt((col + 1).toDouble(), row.toDouble()),
          controller.displayedAt((col + 1).toDouble(), (row + 1).toDouble()),
          controller.displayedAt(col.toDouble(), (row + 1).toDouble()),
        ];
        if (values.any((value) => value == null)) continue;
        final corners = <Offset>[
          Offset(col.toDouble(), row.toDouble()),
          Offset((col + 1).toDouble(), row.toDouble()),
          Offset((col + 1).toDouble(), (row + 1).toDouble()),
          Offset(col.toDouble(), (row + 1).toDouble()),
        ];
        final crossings = <Offset>[];
        for (var edge = 0; edge < 4; edge++) {
          final next = (edge + 1) % 4;
          final a = values[edge]!;
          final b = values[next]!;
          if ((a < level && b >= level) || (b < level && a >= level)) {
            final t = (level - a) / (b - a);
            crossings.add(Offset.lerp(corners[edge], corners[next], t)!);
          }
        }
        for (var i = 0; i + 1 < crossings.length; i += 2) {
          canvas.drawLine(
            project(crossings[i].dx, crossings[i].dy, level),
            project(crossings[i + 1].dx, crossings[i + 1].dy, level),
            paint,
          );
        }
      }
    }
  }
}

bool _isMeasuredPeak(CrossSectionControllerV39 controller, int row, int col) {
  final value = controller.field[row][col];
  if (value == null || value.abs() < .3) return false;
  for (var r = math.max(0, row - 1); r <= math.min(9, row + 1); r++) {
    for (var c = math.max(0, col - 1); c <= math.min(9, col + 1); c++) {
      if (r == row && c == col) continue;
      final neighbor = controller.field[r][c];
      if (neighbor != null && neighbor.abs() > value.abs()) return false;
    }
  }
  return true;
}

class BilinearCrossSectionPainterV39 extends CustomPainter {
  final CrossSectionControllerV39 controller;
  BilinearCrossSectionPainterV39({required this.controller})
      : super(repaint: controller);
  @override
  void paint(Canvas canvas, Size size) {
    const n = CrossSectionControllerV39.gridSize;
    canvas.drawRect(
        Offset.zero & size, Paint()..color = const Color(0xFF0E1311));
    if (size.isEmpty) return;
    final cw = size.width / n, rh = size.height / n;
    // Sample once per displayed cell; inverse-distance interpolation is limited to 1.5 cells.
    for (var r = 0; r < n; r++)
      for (var c = 0; c < n; c++) {
        final value = controller.displayedAt(c.toDouble(), r.toDouble());
        if (value != null)
          canvas.drawRect(Rect.fromLTWH(c * cw, r * rh, cw + .4, rh + .4),
              Paint()..color = controller.colorFromIntensity(value));
      }
    if (controller.showGridLines) {
      final p = Paint()
        ..color = Colors.white.withValues(alpha: .22)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1;
      for (var i = 0; i <= n; i++) {
        canvas.drawLine(Offset(i * cw, 0), Offset(i * cw, size.height), p);
        canvas.drawLine(Offset(0, i * rh), Offset(size.width, i * rh), p);
      }
    }
    _drawContours(
      canvas,
      controller,
      (col, row, _) => Offset((col + .5) * cw, (row + .5) * rh),
    );
    for (var row = 0; row < n; row++)
      for (var col = 0; col < n; col++) {
        final pkt = controller.packets[row][col];
        if (pkt == null ||
            !controller.showTargetLayers ||
            !controller.isTargetLayerVisible(pkt.code)) continue;
        final center = Offset((col + .5) * cw, (row + .5) * rh);
        _drawAnomalyMarker(
            canvas,
            center,
            anomalyStyles[pkt.code] ??
                const AnomalyStyle(
                    'UNKNOWN', Color(0xFFB7BDB9), AnomalyShape.diamond),
            math.min(cw, rh) * .32);
        if (pkt.magneticAnomaly) {
          canvas.drawCircle(
              center,
              math.min(cw, rh) * .46,
              Paint()
                ..color = const Color(0xFFFF3B30)
                ..style = PaintingStyle.stroke
                ..strokeWidth = 1.8);
        }
        if (cw >= 18) {
          final label = TextPainter(
            text: TextSpan(
              text: '${pkt.code}',
              style: const TextStyle(
                  color: Colors.white,
                  fontSize: 7,
                  fontWeight: FontWeight.bold),
            ),
            textDirection: TextDirection.ltr,
          )..layout();
          label.paint(
              canvas,
              Offset(center.dx - label.width / 2,
                  center.dy + math.min(cw, rh) * .32));
        }
        if (controller.showPeaks && _isMeasuredPeak(controller, row, col)) {
          final peakPaint = Paint()
            ..color = Colors.white
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.2;
          canvas.drawCircle(center, math.min(cw, rh) * .43, peakPaint);
        }
      }
    if (!controller.isFull) {
      final index = controller.capturedCount,
          col = index % 10,
          row = index ~/ 10;
      if (row < 10)
        canvas.drawRect(
            Rect.fromLTWH(col * cw + 1, row * rh + 1, cw - 2, rh - 2),
            Paint()
              ..color = controller.isScanning ? Colors.white : Colors.white54
              ..style = PaintingStyle.stroke
              ..strokeWidth = 2);
    }
  }

  @override
  bool shouldRepaint(covariant BilinearCrossSectionPainterV39 oldDelegate) =>
      true;
}

void _drawAnomalyMarker(
    Canvas canvas, Offset center, AnomalyStyle style, double radius) {
  final path = Path();
  switch (style.shape) {
    case AnomalyShape.triangle:
      path.moveTo(center.dx, center.dy - radius);
      path.lineTo(center.dx + radius, center.dy + radius);
      path.lineTo(center.dx - radius, center.dy + radius);
      path.close();
    case AnomalyShape.square:
      path.addRect(Rect.fromCenter(
          center: center, width: radius * 1.7, height: radius * 1.7));
    case AnomalyShape.wideRectangle:
      path.addRect(Rect.fromCenter(
          center: center, width: radius * 2.4, height: radius * 1.3));
    case AnomalyShape.circle:
      canvas.drawCircle(center, radius, Paint()..color = style.color);
    case AnomalyShape.diamond:
      path.moveTo(center.dx, center.dy - radius);
      path.lineTo(center.dx + radius, center.dy);
      path.lineTo(center.dx, center.dy + radius);
      path.lineTo(center.dx - radius, center.dy);
      path.close();
  }
  final fillPaint = Paint()..color = style.color;
  final darkOutline = Paint()
    ..color = Colors.black
    ..style = PaintingStyle.stroke
    ..strokeWidth = 2;
  final lightOutline = Paint()
    ..color = Colors.white
    ..style = PaintingStyle.stroke
    ..strokeWidth = .8;
  if (style.shape == AnomalyShape.circle) {
    canvas.drawCircle(center, radius, fillPaint);
    canvas.drawCircle(center, radius + 1, darkOutline);
    canvas.drawCircle(center, radius + 1, lightOutline);
  } else {
    canvas.drawPath(path, fillPaint);
    canvas.drawPath(path, darkOutline);
    canvas.drawPath(path, lightOutline);
  }
}

void drawTargetMarker3D(
  Canvas canvas, {
  required Offset center,
  required int metalId,
  double radius = 7,
}) {
  _drawAnomalyMarker(canvas, center, anomalyStyleForId(metalId), radius);
}

Offset _projectSurfacePoint(Size size, double col, double row, double z) {
  final cw = size.width * .065;
  final rh = size.height * .04;
  final left = size.width * .08;
  final top = size.height * .55;
  return Offset(
    left + col * cw + row * cw * .32,
    top - row * rh - z * size.height * .12,
  );
}

Offset _transformSurfacePoint(
  Offset point,
  Size size,
  CrossSectionControllerV39 controller,
) {
  final center = size.center(Offset.zero);
  final translated = point - center;
  final rotated = Offset(
    translated.dx * math.cos(controller.surfaceRotation) -
        translated.dy * math.sin(controller.surfaceRotation),
    translated.dx * math.sin(controller.surfaceRotation) +
        translated.dy * math.cos(controller.surfaceRotation),
  );
  return center + controller.surfacePan + rotated * controller.surfaceZoom;
}

class Surface3DPainterV39 extends CustomPainter {
  final CrossSectionControllerV39 controller;
  Surface3DPainterV39({required this.controller}) : super(repaint: controller);

  ScanMarkerHitV39? hitTestMarker(Offset position, Size size,
      {double hitRadius = 18}) {
    if (size.isEmpty || !controller.showTargetLayers) return null;
    ScanMarkerHitV39? closest;
    var closestDistanceSquared = hitRadius * hitRadius;
    for (var row = 0; row < CrossSectionControllerV39.gridSize; row++) {
      for (var col = 0; col < CrossSectionControllerV39.gridSize; col++) {
        final packet = controller.packets[row][col];
        final value = controller.field[row][col];
        if (packet == null ||
            value == null ||
            !controller.isTargetLayerVisible(packet.code)) continue;
        final center = _transformSurfacePoint(
          _projectSurfacePoint(size, col.toDouble(), row.toDouble(), value),
          size,
          controller,
        );
        final dx = center.dx - position.dx;
        final dy = center.dy - position.dy;
        final distanceSquared = dx * dx + dy * dy;
        if (distanceSquared <= closestDistanceSquared) {
          closestDistanceSquared = distanceSquared;
          closest = ScanMarkerHitV39(row: row, col: col, packet: packet);
        }
      }
    }
    return closest;
  }

  @override
  void paint(Canvas canvas, Size size) {
    const bg = Color(0xFF101814), n = CrossSectionControllerV39.gridSize;
    canvas.drawRect(Offset.zero & size, Paint()..color = bg);
    if (size.isEmpty) return;
    final viewCenter = size.center(Offset.zero);
    canvas
      ..save()
      ..translate(viewCenter.dx + controller.surfacePan.dx,
          viewCenter.dy + controller.surfacePan.dy)
      ..rotate(controller.surfaceRotation)
      ..scale(controller.surfaceZoom)
      ..translate(-viewCenter.dx, -viewCenter.dy);
    Offset point(double col, double row, double z) =>
        _projectSurfacePoint(size, col, row, z);
    // Interpolate only within the measured-neighbor cutoff; this is a spatial
    // relief surface and does not infer a depth profile.
    final subdivisions = controller.isFull ? 3 : 1;
    for (var r = 0; r < n - 1; r++) {
      for (var c = 0; c < n - 1; c++) {
        for (var sy = 0; sy < subdivisions; sy++) {
          for (var sx = 0; sx < subdivisions; sx++) {
            final x0 = c + sx / subdivisions;
            final x1 = c + (sx + 1) / subdivisions;
            final y0 = r + sy / subdivisions;
            final y1 = r + (sy + 1) / subdivisions;
            double? sample(double x, double y) => controller.isFull
                ? controller.interpolatedAt(x, y)
                : controller.displayedAt(x, y);
            final vals = [
              sample(x0, y0),
              sample(x1, y0),
              sample(x1, y1),
              sample(x0, y1),
            ];
            if (vals.any((v) => v == null)) continue;
            final pts = [
              point(x0, y0, vals[0]!),
              point(x1, y0, vals[1]!),
              point(x1, y1, vals[2]!),
              point(x0, y1, vals[3]!),
            ];
            final path = Path()
              ..moveTo(pts[0].dx, pts[0].dy)
              ..lineTo(pts[1].dx, pts[1].dy)
              ..lineTo(pts[2].dx, pts[2].dy)
              ..lineTo(pts[3].dx, pts[3].dy)
              ..close();
            final mean = vals.fold<double>(0, (sum, v) => sum + v!) / 4;
            canvas.drawPath(
                path,
                Paint()
                  ..color = controller.colorFromIntensity(mean)
                  ..style = PaintingStyle.fill);
            if (!controller.isFull || (sx == 0 && sy == 0)) {
              canvas.drawPath(
                  path,
                  Paint()
                    ..color = Colors.white24
                    ..style = PaintingStyle.stroke
                    ..strokeWidth = .5);
            }
          }
        }
      }
    }
    _drawContours(
      canvas,
      controller,
      (col, row, level) => point(col, row, level),
    );
    for (var r = 0; r < n; r++)
      for (var c = 0; c < n; c++) {
        final pkt = controller.packets[r][c];
        if (pkt == null) continue;
        final value = controller.field[r][c]!;
        final targetStyle = anomalyStyleForId(pkt.code);
        if (controller.showVoxels) {
          const half = .34, baseZ = -1.15;
          final top = [
            point(c - half, r - half, value),
            point(c + half, r - half, value),
            point(c + half, r + half, value),
            point(c - half, r + half, value),
          ];
          final bottom = [
            point(c - half, r - half, baseZ),
            point(c + half, r - half, baseZ),
            point(c + half, r + half, baseZ),
            point(c - half, r + half, baseZ),
          ];
          final topPath = Path()
            ..moveTo(top[0].dx, top[0].dy)
            ..lineTo(top[1].dx, top[1].dy)
            ..lineTo(top[2].dx, top[2].dy)
            ..lineTo(top[3].dx, top[3].dy)
            ..close();
          final sidePath = Path()
            ..moveTo(top[1].dx, top[1].dy)
            ..lineTo(top[2].dx, top[2].dy)
            ..lineTo(bottom[2].dx, bottom[2].dy)
            ..lineTo(bottom[1].dx, bottom[1].dy)
            ..close();
          final frontPath = Path()
            ..moveTo(top[2].dx, top[2].dy)
            ..lineTo(top[3].dx, top[3].dy)
            ..lineTo(bottom[3].dx, bottom[3].dy)
            ..lineTo(bottom[2].dx, bottom[2].dy)
            ..close();
          canvas
            ..drawPath(sidePath,
                Paint()..color = targetStyle.color.withValues(alpha: .22))
            ..drawPath(frontPath,
                Paint()..color = targetStyle.color.withValues(alpha: .34))
            ..drawPath(topPath,
                Paint()..color = targetStyle.color.withValues(alpha: .72))
            ..drawPath(
                topPath,
                Paint()
                  ..color = Colors.white38
                  ..style = PaintingStyle.stroke
                  ..strokeWidth = .6);
        }
        final center = point(c.toDouble(), r.toDouble(), value);
        if (controller.showTargetLayers &&
            controller.isTargetLayerVisible(pkt.code)) {
          drawTargetMarker3D(canvas,
              center: center, metalId: pkt.code, radius: 5);
          if (controller.showPeaks && _isMeasuredPeak(controller, r, c)) {
            canvas.drawCircle(
                center,
                8,
                Paint()
                  ..color = Colors.white
                  ..style = PaintingStyle.stroke
                  ..strokeWidth = 1.2);
          }
        }
        if (pkt.magneticAnomaly) {
          canvas.drawCircle(
              center,
              9,
              Paint()
                ..color = const Color(0xFFFF3B30)
                ..style = PaintingStyle.stroke
                ..strokeWidth = 1.8);
        }
      }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant Surface3DPainterV39 oldDelegate) => true;
}

class InteractiveSurface3DV39 extends StatefulWidget {
  final CrossSectionControllerV39 controller;

  const InteractiveSurface3DV39({super.key, required this.controller});

  @override
  State<InteractiveSurface3DV39> createState() =>
      _InteractiveSurface3DV39State();
}

class _InteractiveSurface3DV39State extends State<InteractiveSurface3DV39> {
  ScanMarkerHitV39? _selected;
  double _lastGestureScale = 1;

  void _inspectAt(Offset position, Size size) {
    final hit = Surface3DPainterV39(controller: widget.controller)
        .hitTestMarker(position, size);
    setState(() => _selected = hit);
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, constraints) {
          final size = Size(constraints.maxWidth, constraints.maxHeight);
          return Stack(
            fit: StackFit.expand,
            children: [
              CustomPaint(
                  painter: Surface3DPainterV39(controller: widget.controller)),
              Listener(
                onPointerSignal: (event) {
                  if (event is PointerScrollEvent) {
                    widget.controller
                        .zoomSurface(event.scrollDelta.dy < 0 ? 1.1 : .9);
                  }
                },
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onTapUp: (details) => _inspectAt(details.localPosition, size),
                  onScaleStart: (_) => _lastGestureScale = 1,
                  onScaleUpdate: (details) {
                    final horizontal = details.focalPointDelta.dx;
                    widget.controller.rotateSurface(horizontal * .012);
                    if (details.pointerCount > 1) {
                      widget.controller.panSurface(details.focalPointDelta);
                    }
                    final scaleDelta = details.scale / _lastGestureScale;
                    if (scaleDelta.isFinite && scaleDelta > 0) {
                      widget.controller.zoomSurface(scaleDelta);
                    }
                    _lastGestureScale = details.scale;
                  },
                  child: const SizedBox.expand(),
                ),
              ),
              Positioned(
                left: 8,
                bottom: 8,
                child: Material(
                  color: const Color(0xBB101814),
                  borderRadius: BorderRadius.circular(8),
                  child: Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                    child: TextButton.icon(
                      style: TextButton.styleFrom(
                          foregroundColor: Colors.white70,
                          padding: EdgeInsets.zero,
                          minimumSize: const Size(0, 28)),
                      onPressed: widget.controller.resetSurfaceView,
                      icon: const Icon(Icons.threesixty, size: 15),
                      label: const Text('Drag rotate · pinch zoom · Reset',
                          style: TextStyle(fontSize: 10)),
                    ),
                  ),
                ),
              ),
              if (_selected case final selected?)
                Positioned(
                  top: 36,
                  left: 8,
                  right: 8,
                  child: _buildReadingTooltip(selected),
                ),
            ],
          );
        },
      );

  Widget _buildReadingTooltip(ScanMarkerHitV39 hit) {
    final packet = hit.packet;
    final style = anomalyStyleForId(packet.code);
    return Material(
      color: const Color(0xEE101814),
      elevation: 8,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 4, right: 9),
              child: SizedBox(
                width: 16,
                height: 16,
                child: CustomPaint(
                  painter: _LegendShapePainter(style),
                ),
              ),
            ),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('${style.label} · Metal/Anomaly ID ${packet.code}',
                      style: TextStyle(
                          color: style.color,
                          fontSize: 12,
                          fontWeight: FontWeight.w700)),
                  Text(
                    '${packet.target} · cell ${hit.row + 1}, ${hit.col + 1}\n'
                    'Mode: ${packet.opMode.name}  ·  '
                    'MAG: ${packet.magneticDataValid ? "valid" : "unavailable"} · '
                    'bottom ${packet.mBotUT.toStringAsFixed(2)} / '
                    'top ${packet.mTopUT.toStringAsFixed(2)} µT\n'
                    'Gradient: ${packet.gradUT.toStringAsFixed(2)} µT · '
                    'candidate: ${packet.magneticAnomaly ? "yes" : "no"}\n'
                    'Coil: ${packet.coilDeltaMV.toStringAsFixed(1)} mV  ·  '
                    'ERT: ${packet.resistivityOhmM.toStringAsFixed(1)} Ω·m  ·  '
                    'Spacing: ${packet.ertSpacingM.toStringAsFixed(2)} m',
                    style: const TextStyle(
                        color: Colors.white, fontSize: 10, height: 1.35),
                  ),
                ],
              ),
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
              padding: EdgeInsets.zero,
              tooltip: 'Close reading',
              onPressed: () => setState(() => _selected = null),
              icon: const Icon(Icons.close, size: 16, color: Colors.white70),
            ),
          ],
        ),
      ),
    );
  }
}

class _LegendShapePainter extends CustomPainter {
  final AnomalyStyle style;
  const _LegendShapePainter(this.style);
  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2);
    _drawAnomalyMarker(canvas, c, style, 4.5);
  }

  @override
  bool shouldRepaint(covariant _LegendShapePainter oldDelegate) =>
      style != oldDelegate.style;
}

class _AnomalyLegend extends StatelessWidget {
  const _AnomalyLegend();
  @override
  Widget build(BuildContext context) => Wrap(
      spacing: 10,
      runSpacing: 4,
      children: anomalyStyles.entries
          .map((e) => Row(mainAxisSize: MainAxisSize.min, children: [
                SizedBox(
                    width: 12,
                    height: 12,
                    child: CustomPaint(painter: _LegendShapePainter(e.value))),
                const SizedBox(width: 3),
                Text('${e.key} ${e.value.label}',
                    style: const TextStyle(color: Colors.white70, fontSize: 9))
              ]))
          .toList());
}

class _OverlayControls extends StatelessWidget {
  final CrossSectionControllerV39 controller;

  const _OverlayControls({required this.controller});

  @override
  Widget build(BuildContext context) => Wrap(
        spacing: 6,
        runSpacing: 2,
        children: [
          FilterChip(
            label: const Text('Contours'),
            selected: controller.showContours,
            onSelected: controller.setContours,
          ),
          FilterChip(
            label: const Text('Voxel cells'),
            selected: controller.showVoxels,
            onSelected: controller.setVoxels,
          ),
          FilterChip(
            label: const Text('Peaks'),
            selected: controller.showPeaks,
            onSelected: controller.setPeaks,
          ),
          FilterChip(
            label: const Text('Targets'),
            selected: controller.showTargetLayers,
            onSelected: controller.setTargetLayers,
          ),
        ],
      );
}

class _TargetLayerSelector extends StatelessWidget {
  final CrossSectionControllerV39 controller;

  const _TargetLayerSelector({required this.controller});

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: anomalyStyles.entries.map((entry) {
            final style = entry.value;
            final selected = controller.isTargetLayerVisible(entry.key);
            return Padding(
              padding: const EdgeInsets.only(right: 6),
              child: FilterChip(
                avatar: CircleAvatar(backgroundColor: style.color, radius: 7),
                label: Text('${entry.key} ${style.label}'),
                selected: selected,
                onSelected: (_) => controller.toggleTargetLayer(entry.key),
              ),
            );
          }).toList(),
        ),
      );
}

class CrossSectionV39Screen extends StatefulWidget {
  final Stream<String> rawLineStream;
  final Stream<ScanGeoFix> locationFixStream;
  final void Function(String cmd)? onSendCommand;
  final Future<bool> Function()? onStartLocationTracking;
  final Future<void> Function()? onStopLocationTracking;
  final Future<String?> Function(String filename, String contents)? onSaveKml;
  final Future<String?> Function(String filename, String contents)? onSaveCsv;
  final Future<String?> Function(String filename, Uint8List pngBytes)?
      onSaveImage;

  const CrossSectionV39Screen({
    super.key,
    required this.rawLineStream,
    required this.locationFixStream,
    this.onSendCommand,
    this.onStartLocationTracking,
    this.onStopLocationTracking,
    this.onSaveKml,
    this.onSaveCsv,
    this.onSaveImage,
  });

  @override
  State<CrossSectionV39Screen> createState() => _CrossSectionV39ScreenState();
}

class _CapturedScan {
  final int sequence;
  final ScanPacketV39 packet;
  final ScanGeoFix? location;

  const _CapturedScan(this.sequence, this.packet, this.location);
}

class _CrossSectionV39ScreenState extends State<CrossSectionV39Screen> {
  late final CrossSectionControllerV39 _ctrl;
  StreamSubscription<String>? _sub;
  StreamSubscription<ScanGeoFix>? _locationSub;
  ScanGeoFix? _latestFix;
  final List<_CapturedScan> _capturedScans = [];
  bool _savingKml = false;
  bool _savingCsv = false;
  bool _saving3dImage = false;
  final GlobalKey _main3dCaptureKey = GlobalKey();
  String _locationStatus = 'GPS starts when a scan begins.';

  @override
  void initState() {
    super.initState();
    _ctrl = CrossSectionControllerV39(
        columns: 10, onSendCommand: widget.onSendCommand);
    _sub = widget.rawLineStream.listen((line) {
      _ctrl.onFirmwareMessage(line);
      final packet = ScanPacketV39.tryParse(line);
      if (packet == null) return;
      final wasCapturing = _ctrl.isScanning && !_ctrl.isFull;
      final previousCount = _ctrl.capturedCount;
      final accepted = _ctrl.onPacket(packet);
      if (wasCapturing && accepted && _ctrl.capturedCount > previousCount) {
        _capturedScans.add(_CapturedScan(
          _ctrl.capturedCount,
          packet,
          _currentUsableFix(),
        ));
      }
      if (_ctrl.isFull) {
        _stopLocationTracking();
        if (mounted)
          setState(() => _locationStatus =
              'Scan complete · ${_ctrl.capturedCount}/100 samples');
      }
    }, onDone: () {
      _ctrl.stopScan();
      if (mounted) setState(() => _locationStatus = 'Scanner disconnected');
    });
    _locationSub = widget.locationFixStream.listen(
      (fix) {
        if (fix.isValid) _latestFix = fix;
      },
      onError: (Object error) {
        if (mounted)
          setState(() => _locationStatus = 'GPS update failed: $error');
      },
    );
  }

  ScanGeoFix? _currentUsableFix() {
    final fix = _latestFix;
    if (fix == null || !fix.isValid) return null;
    final age = DateTime.now()
        .toUtc()
        .difference(fix.capturedAt.toUtc())
        .inSeconds
        .abs();
    if (age > 120) return null;
    return fix;
  }

  void _stopLocationTracking() {
    final stop = widget.onStopLocationTracking;
    if (stop != null) unawaited(stop().catchError((Object _) {}));
  }

  Future<void> _startScan() async {
    if (_ctrl.isScanning) return;
    _capturedScans.clear();
    _latestFix = null;
    if (_ctrl.capturedCount > 0 || _ctrl.isFull) _ctrl.reset();
    setState(() => _locationStatus = 'Requesting location access…');
    var locationReady = false;
    try {
      final start = widget.onStartLocationTracking;
      if (start != null) locationReady = await start();
      _locationStatus = locationReady
          ? 'GPS active · Tap CAPTURE / NEXT CELL or use the ESP32 button'
          : 'Tap CAPTURE / NEXT CELL or use the ESP32 button; GPS/KML needs a location fix';
    } catch (error) {
      _locationStatus = 'GPS unavailable · $error';
    }
    if (!mounted) return;
    setState(() {});
    _ctrl.startScan();
  }

  void _stopScan() {
    _ctrl.stopScan();
    _stopLocationTracking();
    setState(() => _locationStatus = 'Scan stopped');
  }

  void _openFullscreenVisualizer({required bool show3d}) {
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => _FullscreenVisualizerPage(
          controller: _ctrl,
          initialShow3d: show3d,
          onExport3d: _export3dScreenshot,
        ),
      ),
    );
  }

  void _resetScan() {
    if (_ctrl.isScanning) {
      _ctrl.stopScan();
      _stopLocationTracking();
    }
    _capturedScans.clear();
    _latestFix = null;
    _ctrl.reset();
    setState(() => _locationStatus = 'Ready for a new scan');
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  String _modeName(ScannerOpMode mode) => switch (mode) {
        ScannerOpMode.coilPiVlf => 'COIL_PI_VLF',
        ScannerOpMode.magScanner => 'MAG_SCANNER',
        ScannerOpMode.ertTomo => 'ERT_TOMO',
      };

  String _filenameTimestamp(DateTime value) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${value.year}${two(value.month)}${two(value.day)}_${two(value.hour)}${two(value.minute)}${two(value.second)}';
  }

  String _csvCell(Object? value) {
    final text = value?.toString() ?? '';
    return '"${text.replaceAll('"', '""')}"';
  }

  Future<void> _exportCsv() async {
    if (_savingCsv || _capturedScans.isEmpty) return;
    final save = widget.onSaveCsv;
    if (save == null) {
      _showMessage('CSV saving is unavailable on this build.');
      return;
    }
    final rows = <List<Object?>>[
      [
        'sequence',
        'row',
        'column',
        'mode',
        'anomaly_id',
        'target',
        'bottom_uT',
        'top_uT',
        'gradient_uT',
        'coil_delta_mV',
        'resistivity_ohm_m',
        'ert_spacing_m',
        'magnetic_valid',
        'magnetic_candidate',
        'latitude',
        'longitude',
        'gps_accuracy_m',
        'gps_time_utc',
      ],
    ];
    for (final scan in _capturedScans) {
      final packet = scan.packet;
      final fix = scan.location;
      rows.add([
        scan.sequence,
        ((scan.sequence - 1) ~/ 10) + 1,
        ((scan.sequence - 1) % 10) + 1,
        _modeName(packet.opMode),
        packet.code,
        packet.target,
        packet.mBotUT,
        packet.mTopUT,
        packet.gradUT,
        packet.coilDeltaMV,
        packet.resistivityOhmM,
        packet.ertSpacingM,
        packet.magneticDataValid ? 1 : 0,
        packet.magneticAnomaly ? 1 : 0,
        fix?.latitude,
        fix?.longitude,
        fix?.accuracyMeters,
        fix?.capturedAt.toUtc().toIso8601String(),
      ]);
    }
    final contents =
        rows.map((row) => row.map(_csvCell).join(',')).join('\r\n');
    final filename = 'zirtech_scan_${_filenameTimestamp(DateTime.now())}.csv';
    setState(() => _savingCsv = true);
    try {
      final location = await save(filename, contents);
      _showMessage(
          location == null ? 'CSV save cancelled.' : 'CSV saved: $filename');
    } catch (error) {
      _showMessage('Could not save CSV: $error');
    } finally {
      if (mounted) setState(() => _savingCsv = false);
    }
  }

  Future<void> _exportKml() async {
    if (_savingKml) return;
    final points = <KmlScanSample>[];
    for (final scan in _capturedScans) {
      final fix = scan.location;
      if (fix == null || !fix.isValid) continue;
      final packet = scan.packet;
      points.add(KmlScanSample(
        sequence: scan.sequence,
        capturedAt: fix.capturedAt,
        latitude: fix.latitude,
        longitude: fix.longitude,
        accuracyMeters: fix.accuracyMeters,
        mode: _modeName(packet.opMode),
        target: packet.target,
        code: packet.code,
        gradientUT: packet.gradUT,
        coilDeltaMV: packet.coilDeltaMV,
        resistivityOhmM: packet.resistivityOhmM,
      ));
    }
    if (points.isEmpty) {
      _showMessage(
          'No GPS-tagged scan points. Allow location and scan where GPS is available.');
      return;
    }
    if (points.length < _capturedScans.length) {
      _showMessage(
          'Only ${points.length} of ${_capturedScans.length} points have a fresh GPS fix; saving those points.');
    }
    final filename = 'zirtech_scan_${_filenameTimestamp(DateTime.now())}.kml';
    final document = buildKmlDocument(points);
    final save = widget.onSaveKml;
    if (save == null) {
      _showMessage('Android file saving is unavailable on this build.');
      return;
    }
    setState(() => _savingKml = true);
    try {
      final uri = await save(filename, document);
      if (uri == null) {
        _showMessage('KML save cancelled.');
      } else {
        _showMessage('KML saved: $filename');
      }
    } catch (error) {
      _showMessage('Could not save KML: $error');
    } finally {
      if (mounted) setState(() => _savingKml = false);
    }
  }

  Future<void> _export3dScreenshot(GlobalKey boundaryKey) async {
    if (_saving3dImage) return;
    final save = widget.onSaveImage;
    if (save == null) {
      _showMessage('PNG saving is unavailable on this build.');
      return;
    }
    final renderObject = boundaryKey.currentContext?.findRenderObject();
    if (renderObject is! RenderRepaintBoundary) {
      _showMessage('3D view is not ready for capture.');
      return;
    }
    setState(() => _saving3dImage = true);
    try {
      await WidgetsBinding.instance.endOfFrame;
      final image = await renderObject.toImage(pixelRatio: 2.0);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      if (data == null) throw StateError('Could not encode the 3D image.');
      final pngBytes = data.buffer.asUint8List(
        data.offsetInBytes,
        data.lengthInBytes,
      );
      final filename = 'Zirtech_3D_${_filenameTimestamp(DateTime.now())}.png';
      final uri = await save(filename, pngBytes);
      if (uri == null) {
        _showMessage('3D PNG export cancelled.');
      } else {
        _showMessage('3D screenshot saved: $filename');
      }
    } catch (error) {
      _showMessage('Could not save 3D screenshot: $error');
    } finally {
      if (mounted) setState(() => _saving3dImage = false);
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    _locationSub?.cancel();
    _stopLocationTracking();
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _openErtDialog() async {
    final iCtrl =
        TextEditingController(text: _ctrl.ertCurrentMA.toStringAsFixed(1));
    final wCtrl =
        TextEditingController(text: _ctrl.wetMaxOhmM.toStringAsFixed(1));
    final dCtrl =
        TextEditingController(text: _ctrl.dryMinOhmM.toStringAsFixed(1));
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF171E1B),
        title: const Text('ERT Current & Wet/Dry Thresholds',
            style: TextStyle(color: Colors.white)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
                controller: iCtrl,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                style: const TextStyle(color: Colors.white),
                decoration:
                    const InputDecoration(labelText: 'ERT Current (mA)')),
            TextField(
                controller: wCtrl,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                style: const TextStyle(color: Colors.white),
                decoration: const InputDecoration(
                    labelText: 'Wet / Water Max (<= Ω·m)')),
            TextField(
                controller: dCtrl,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                style: const TextStyle(color: Colors.white),
                decoration: const InputDecoration(
                    labelText: 'Dry Void/Rock Min (>= Ω·m)')),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () {
              final mA =
                  double.tryParse(iCtrl.text.trim()) ?? _ctrl.ertCurrentMA;
              final wet =
                  double.tryParse(wCtrl.text.trim()) ?? _ctrl.wetMaxOhmM;
              final dry =
                  double.tryParse(dCtrl.text.trim()) ?? _ctrl.dryMinOhmM;
              _ctrl.updateErtSettings(currentMA: mA, wetMax: wet, dryMin: dry);
              Navigator.pop(ctx);
            },
            child: const Text('Apply'),
          ),
        ],
      ),
    );
    iCtrl.dispose();
    wCtrl.dispose();
    dCtrl.dispose();
  }

  Widget _modeButton(String label, String mode, String command) {
    final selected = _ctrl.firmwareMode == mode;
    return OutlinedButton(
      style: OutlinedButton.styleFrom(
        foregroundColor: selected ? const Color(0xFFB8F4C7) : Colors.white70,
        side: BorderSide(
            color: selected ? const Color(0xFF65E68B) : Colors.white24),
        backgroundColor:
            selected ? const Color(0xFF183324) : Colors.transparent,
      ),
      onPressed: () => widget.onSendCommand?.call(command),
      child: Text(label),
    );
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _ctrl,
        builder: (context, _) {
          final packet = _ctrl.latest;
          return Scaffold(
            backgroundColor: const Color(0xFF0A0E0C),
            appBar: AppBar(
              backgroundColor: const Color(0xFF141A17),
              elevation: 0,
              title: Text('ZIRTECH SCANNER · v${_ctrl.firmwareVersion}',
                  style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      letterSpacing: .5)),
              actions: [
                IconButton(
                    icon: const Icon(Icons.tune),
                    tooltip: 'ERT Current & Wet/Dry',
                    onPressed: _openErtDialog),
              ],
            ),
            body: LayoutBuilder(
              builder: (context, constraints) {
                final surfaceHeight = (constraints.maxHeight * 0.34)
                    .clamp(230.0, 310.0)
                    .toDouble();
                final heatmapHeight = (constraints.maxWidth * 0.78)
                    .clamp(180.0, 280.0)
                    .toDouble();
                return SingleChildScrollView(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Container(
                        height: surfaceHeight,
                        decoration: BoxDecoration(
                            color: const Color(0xFF101814),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: const Color(0xFF29362F))),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(14),
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              RepaintBoundary(
                                  key: _main3dCaptureKey,
                                  child: InteractiveSurface3DV39(
                                      controller: _ctrl)),
                              const Positioned(
                                  left: 12,
                                  top: 9,
                                  child: Text(
                                      '3D SPATIAL SURFACE · NOT DEPTH · 10 × 10',
                                      style: TextStyle(
                                          color: Colors.white70,
                                          fontSize: 10,
                                          fontWeight: FontWeight.w600,
                                          letterSpacing: 1.1))),
                              Positioned(
                                top: 0,
                                right: 0,
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    IconButton(
                                      tooltip: 'Save 3D screenshot',
                                      onPressed: _saving3dImage
                                          ? null
                                          : () => _export3dScreenshot(
                                              _main3dCaptureKey),
                                      icon: _saving3dImage
                                          ? const SizedBox(
                                              width: 18,
                                              height: 18,
                                              child: CircularProgressIndicator(
                                                  strokeWidth: 2))
                                          : const Icon(Icons.save_alt,
                                              color: Colors.white70),
                                    ),
                                    IconButton(
                                      tooltip: 'Open 3D full screen',
                                      onPressed: () =>
                                          _openFullscreenVisualizer(
                                              show3d: true),
                                      icon: const Icon(Icons.fullscreen,
                                          color: Colors.white70),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 10),
                        decoration: BoxDecoration(
                          gradient: const LinearGradient(
                              colors: [Color(0xFF1B2A23), Color(0xFF111815)]),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: const Color(0xFF34483B)),
                        ),
                        child: Row(children: [
                          const Icon(Icons.radar, color: Color(0xFF8DE0A3)),
                          const SizedBox(width: 10),
                          Expanded(
                              child: Text(
                                  '10 × 10 SURVEY · ${_ctrl.capturedCount}/100\n${_ctrl.firmwareMode} · ${_ctrl.magAcquisitionMode == MagAcquisitionMode.live ? "LIVE" : "MANUAL"}',
                                  style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 12,
                                      height: 1.45,
                                      fontWeight: FontWeight.w600))),
                          Container(
                              width: 8,
                              height: 8,
                              decoration: BoxDecoration(
                                  color: _ctrl.isScanning
                                      ? const Color(0xFF65E68B)
                                      : Colors.white30,
                                  shape: BoxShape.circle)),
                        ]),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          _modeButton('PI / VLF', 'COIL_PI_VLF', 'm1\n'),
                          _modeButton('MAG', 'MAG_SCANNER', 'm2\n'),
                          _modeButton('ERT TOMO', 'ERT_TOMO', 'm3\n'),
                          Row(mainAxisSize: MainAxisSize.min, children: [
                            Checkbox(
                                value: _ctrl.bilinearSmoothing,
                                onChanged: (value) =>
                                    _ctrl.setBilinearSmoothing(value ?? true)),
                            const Text('Smooth',
                                style: TextStyle(color: Colors.white))
                          ]),
                          Row(mainAxisSize: MainAxisSize.min, children: [
                            Checkbox(
                                value: _ctrl.showGridLines,
                                onChanged: (value) =>
                                    _ctrl.setShowGridLines(value ?? true)),
                            const Text('Grid',
                                style: TextStyle(color: Colors.white))
                          ]),
                        ],
                      ),
                      Row(
                        children: [
                          const Icon(Icons.layers_outlined,
                              size: 18, color: Colors.white70),
                          const SizedBox(width: 6),
                          const Text('Surface profile',
                              style: TextStyle(
                                  color: Colors.white70, fontSize: 12)),
                          const Spacer(),
                          DropdownButtonHideUnderline(
                            child: DropdownButton<SurfaceProfile>(
                              value: _ctrl.surfaceProfile,
                              dropdownColor: const Color(0xFF1A221E),
                              style: const TextStyle(color: Colors.white),
                              items: SurfaceProfile.values
                                  .map((profile) => DropdownMenuItem(
                                        value: profile,
                                        child: Text(profile.label),
                                      ))
                                  .toList(),
                              onChanged: _ctrl.isScanning
                                  ? null
                                  : (profile) {
                                      if (profile != null) {
                                        _ctrl.setSurfaceProfile(profile);
                                      }
                                    },
                            ),
                          ),
                        ],
                      ),
                      if (_ctrl.surfaceProfile == SurfaceProfile.concrete)
                        const Padding(
                          padding: EdgeInsets.only(left: 24),
                          child: Text(
                              'Manual concrete context · recorded Ω·m is the measured value; this profile does not identify cement automatically.',
                              style: TextStyle(
                                  color: Colors.white54, fontSize: 10)),
                        ),
                      ...[
                        Row(children: [
                          const Icon(Icons.sensors,
                              size: 18, color: Colors.white70),
                          const SizedBox(width: 6),
                          const Text('Acquisition',
                              style: TextStyle(
                                  color: Colors.white70, fontSize: 12)),
                          const Spacer(),
                          DropdownButtonHideUnderline(
                              child: DropdownButton<MagAcquisitionMode>(
                            value: _ctrl.magAcquisitionMode,
                            dropdownColor: const Color(0xFF1A221E),
                            style: const TextStyle(color: Colors.white),
                            items: const [
                              DropdownMenuItem(
                                  value: MagAcquisitionMode.manual,
                                  child: Text('Manual')),
                              DropdownMenuItem(
                                  value: MagAcquisitionMode.live,
                                  child: Text('Live sweep · 700 ms')),
                            ],
                            onChanged: _ctrl.isScanning
                                ? null
                                : (value) {
                                    if (value != null)
                                      _ctrl.setMagAcquisitionMode(value);
                                  },
                          )),
                        ]),
                        const Text(
                            'Live MAG uses firmware timing. PI/VLF live sweep requests one sensor sample at a time from the app; move the coil slowly and evenly. No MPU/IMU position sensing is used.',
                            style:
                                TextStyle(color: Colors.white54, fontSize: 10)),
                      ],
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          Expanded(
                              child: ElevatedButton(
                                  onPressed:
                                      _ctrl.isScanning ? _stopScan : _startScan,
                                  child: Text(_ctrl.isScanning
                                      ? 'STOP SCAN'
                                      : 'START SCAN'))),
                          const SizedBox(width: 4),
                          IconButton(
                              onPressed: _resetScan,
                              icon: const Icon(Icons.refresh,
                                  color: Colors.white70),
                              tooltip: 'Clear scan'),
                          IconButton(
                              onPressed: _capturedScans.isEmpty || _savingKml
                                  ? null
                                  : _exportKml,
                              icon: _savingKml
                                  ? const SizedBox(
                                      width: 20,
                                      height: 20,
                                      child: CircularProgressIndicator(
                                          strokeWidth: 2))
                                  : const Icon(Icons.file_download_outlined),
                              tooltip: 'Export KML'),
                          IconButton(
                            onPressed: _capturedScans.isEmpty || _savingCsv
                                ? null
                                : _exportCsv,
                            icon: _savingCsv
                                ? const SizedBox(
                                    width: 20,
                                    height: 20,
                                    child: CircularProgressIndicator(
                                        strokeWidth: 2))
                                : const Icon(Icons.table_view_outlined),
                            tooltip: 'Export CSV with GPS columns',
                          ),
                        ],
                      ),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton.icon(
                          onPressed: _ctrl.isScanning &&
                                  !_ctrl.capturePending &&
                                  !_ctrl.isFull &&
                                  !(_ctrl.magAcquisitionMode ==
                                      MagAcquisitionMode.live)
                              ? _ctrl.requestCapture
                              : null,
                          icon: Icon(_ctrl.capturePending
                              ? Icons.hourglass_top
                              : Icons.ads_click),
                          label: Text(_ctrl.capturePending
                              ? 'WAITING FOR SENSOR…'
                              : (_ctrl.magAcquisitionMode ==
                                      MagAcquisitionMode.live
                                  ? (_ctrl.isScanning
                                      ? 'LIVE SWEEP · AUTO NEXT CELL'
                                      : 'LIVE MODE · START TO SCAN')
                                  : 'CAPTURE / NEXT CELL')),
                        ),
                      ),
                      Text(_ctrl.scanMessage,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              color: Colors.white70, fontSize: 11)),
                      Text(_locationStatus,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              color: Colors.lightGreenAccent, fontSize: 11)),
                      const SizedBox(height: 4),
                      Text(
                        'Grid: 10 × 10 · ${_ctrl.capturedCount}/100 samples | '
                        'Mode: ${_ctrl.firmwareMode} | Target: ${packet?.target ?? "-"} | '
                        'Gradient: ${packet?.gradUT.toStringAsFixed(2) ?? "0.00"} µT | '
                        'MAG ${packet?.magneticDataValid == true ? "valid" : "unavailable"}: '
                        '${packet?.mBotUT.toStringAsFixed(2) ?? "0.00"}/'
                        '${packet?.mTopUT.toStringAsFixed(2) ?? "0.00"} µT | '
                        'candidate ${packet?.magneticAnomaly == true ? "YES" : "no"} | '
                        'Rho: ${packet?.resistivityOhmM.toStringAsFixed(1) ?? "0.0"} Ω·m',
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            color: Colors.white70, fontSize: 11),
                      ),
                      const SizedBox(height: 8),
                      const _AnomalyLegend(),
                      const SizedBox(height: 6),
                      _OverlayControls(controller: _ctrl),
                      _TargetLayerSelector(controller: _ctrl),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          const Text('2D HEATMAP',
                              style: TextStyle(
                                  color: Colors.white70,
                                  fontWeight: FontWeight.w600,
                                  letterSpacing: 1)),
                          const Spacer(),
                          IconButton(
                            tooltip: 'Open 2D full screen',
                            visualDensity: VisualDensity.compact,
                            onPressed: () =>
                                _openFullscreenVisualizer(show3d: false),
                            icon: const Icon(Icons.fullscreen,
                                color: Colors.white70),
                          ),
                          DropdownButtonHideUnderline(
                            child: DropdownButton<HeatmapPalette>(
                              value: _ctrl.palette,
                              isDense: true,
                              dropdownColor: const Color(0xFF1A221E),
                              style: const TextStyle(color: Colors.white),
                              items: HeatmapPalette.values
                                  .map((value) => DropdownMenuItem(
                                      value: value, child: Text(value.label)))
                                  .toList(),
                              onChanged: (value) {
                                if (value != null) _ctrl.setPalette(value);
                              },
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      SizedBox(
                        width: double.infinity,
                        height: heatmapHeight,
                        child: RepaintBoundary(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(12),
                            child: CustomPaint(
                              painter: BilinearCrossSectionPainterV39(
                                  controller: _ctrl),
                              child: const SizedBox.expand(),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      SizedBox(
                        height: 34,
                        child: _HorizontalHeatmapColorScale(
                            palette: _ctrl.palette),
                      ),
                    ],
                  ),
                );
              },
            ),
          );
        },
      );
}

class _FullscreenVisualizerPage extends StatefulWidget {
  final CrossSectionControllerV39 controller;
  final bool initialShow3d;
  final Future<void> Function(GlobalKey boundaryKey) onExport3d;

  const _FullscreenVisualizerPage({
    required this.controller,
    required this.initialShow3d,
    required this.onExport3d,
  });

  @override
  State<_FullscreenVisualizerPage> createState() =>
      _FullscreenVisualizerPageState();
}

class _FullscreenVisualizerPageState extends State<_FullscreenVisualizerPage> {
  late bool _show3d;
  final GlobalKey _fullscreen3dCaptureKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    _show3d = widget.initialShow3d;
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: widget.controller,
        builder: (context, _) {
          final palette = widget.controller.palette;
          return Scaffold(
            backgroundColor: const Color(0xFF0A0E0C),
            appBar: AppBar(
              backgroundColor: const Color(0xFF141A17),
              title: Text(
                  _show3d ? '3D spatial surface · not depth' : '2D heatmap'),
              actions: [
                if (_show3d)
                  IconButton(
                    tooltip: 'Save 3D screenshot',
                    onPressed: () => widget.onExport3d(_fullscreen3dCaptureKey),
                    icon: const Icon(Icons.save_alt),
                  ),
              ],
            ),
            body: SafeArea(
              top: false,
              child: LayoutBuilder(
                builder: (context, constraints) => SingleChildScrollView(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Wrap(
                        spacing: 12,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          SegmentedButton<bool>(
                            segments: const [
                              ButtonSegment<bool>(
                                value: false,
                                icon: Icon(Icons.grid_on),
                                label: Text('2D'),
                              ),
                              ButtonSegment<bool>(
                                value: true,
                                icon: Icon(Icons.view_in_ar),
                                label: Text('3D'),
                              ),
                            ],
                            selected: <bool>{_show3d},
                            onSelectionChanged: (selection) =>
                                setState(() => _show3d = selection.first),
                          ),
                          DropdownButtonHideUnderline(
                            child: DropdownButton<HeatmapPalette>(
                              value: palette,
                              dropdownColor: const Color(0xFF1A221E),
                              style: const TextStyle(color: Colors.white),
                              items: HeatmapPalette.values
                                  .map((value) => DropdownMenuItem(
                                        value: value,
                                        child: Text(value.label),
                                      ))
                                  .toList(),
                              onChanged: (value) {
                                if (value != null) {
                                  widget.controller.setPalette(value);
                                }
                              },
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      const SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: _AnomalyLegend(),
                      ),
                      const SizedBox(height: 6),
                      _OverlayControls(controller: widget.controller),
                      _TargetLayerSelector(controller: widget.controller),
                      const SizedBox(height: 8),
                      SizedBox(
                        height: (constraints.maxHeight * .52)
                            .clamp(260.0, 520.0)
                            .toDouble(),
                        child: RepaintBoundary(
                          key: _show3d ? _fullscreen3dCaptureKey : null,
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(14),
                            child: _show3d
                                ? InteractiveSurface3DV39(
                                    controller: widget.controller)
                                : CustomPaint(
                                    painter: BilinearCrossSectionPainterV39(
                                        controller: widget.controller),
                                    child: const SizedBox.expand(),
                                  ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      _HorizontalHeatmapColorScale(palette: palette),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      );
}

class _HorizontalHeatmapColorScale extends StatelessWidget {
  final HeatmapPalette palette;

  const _HorizontalHeatmapColorScale({required this.palette});

  @override
  Widget build(BuildContext context) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: const [
              Text('-1 Low',
                  style: TextStyle(color: Colors.white70, fontSize: 11)),
              Text('0 Base',
                  style: TextStyle(color: Colors.white70, fontSize: 11)),
              Text('+1 High',
                  style: TextStyle(color: Colors.white70, fontSize: 11)),
            ],
          ),
          const SizedBox(height: 5),
          Container(
            height: 12,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(6),
              gradient: LinearGradient(colors: palette.colors),
            ),
          ),
        ],
      );
}
