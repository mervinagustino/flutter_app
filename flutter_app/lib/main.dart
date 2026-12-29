import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_libserialport/flutter_libserialport.dart';
import 'cross_section.dart';

void main() => runApp(const ZirtechScannerApp());

class ZirtechScannerApp extends StatelessWidget {
  const ZirtechScannerApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Zirtech Scanner',
        theme: ThemeData.dark(useMaterial3: true),
        home: const BluetoothScannerHome(),
      );
}

class SppBridge {
  static const _methods = MethodChannel('zirtech/bluetooth');
  static const _events = EventChannel('zirtech/bluetooth/events');
  static const _locationEvents = EventChannel('zirtech/location/events');

  final StreamController<String> _windowsLines =
      StreamController<String>.broadcast();
  SerialPort? _windowsPort;
  SerialPortReader? _windowsReader;
  StreamSubscription<Uint8List>? _windowsReadSubscription;
  String _windowsPending = '';

  Stream<String> get lines => Platform.isWindows
      ? _windowsLines.stream
      : _events.receiveBroadcastStream().map((event) => event.toString());

  Stream<ScanGeoFix> get locationFixes => Platform.isWindows
      ? const Stream<ScanGeoFix>.empty()
      : _locationEvents.receiveBroadcastStream().map((event) {
          final data =
              Map<String, dynamic>.from(jsonDecode(event.toString()) as Map);
          return ScanGeoFix(
            latitude: (data['latitude'] as num).toDouble(),
            longitude: (data['longitude'] as num).toDouble(),
            accuracyMeters: (data['accuracy'] as num).toDouble(),
            capturedAt: DateTime.fromMillisecondsSinceEpoch(
              (data['time'] as num).toInt(),
              isUtc: true,
            ),
          );
        });

  Future<List<Map<String, String>>> bondedDevices() async {
    if (Platform.isWindows) {
      return SerialPort.availablePorts.map((portName) {
        final port = SerialPort(portName);
        try {
          final description = port.description?.trim();
          final transport = port.transport == SerialPortTransport.bluetooth
              ? 'Bluetooth'
              : 'Serial';
          return <String, String>{
            'name': description == null || description.isEmpty
                ? '$portName ($transport)'
                : '$portName — $description',
            'address': portName,
          };
        } finally {
          port.dispose();
        }
      }).toList();
    }
    final raw = await _methods.invokeListMethod<dynamic>('getBondedDevices') ??
        const [];
    return raw
        .map((item) {
          final map = Map<String, dynamic>.from(item as Map);
          return <String, String>{
            'name': (map['name'] ?? 'Unnamed ESP32').toString(),
            'address': (map['address'] ?? '').toString(),
          };
        })
        .where((device) => device['address']!.isNotEmpty)
        .toList();
  }

  Future<Map<String, dynamic>> connect(String address) async {
    if (!Platform.isWindows) {
      return Map<String, dynamic>.from(
        await _methods.invokeMapMethod<String, dynamic>(
                'connect', {'address': address}) ??
            const {},
      );
    }
    await _closeWindowsPort();
    final port = SerialPort(address);
    try {
      if (!port.openReadWrite()) {
        throw StateError(
            'Hindi mabuksan ang $address. Tiyaking hindi ito ginagamit ng ibang app.');
      }
      final config = port.config;
      config
        ..baudRate = 115200
        ..bits = 8
        ..parity = SerialPortParity.none
        ..stopBits = 1
        ..setFlowControl(SerialPortFlowControl.none);
      port.config = config;
      _windowsPort = port;
      _windowsPending = '';
      final reader = SerialPortReader(port);
      _windowsReader = reader;
      _windowsReadSubscription = reader.stream.listen(
        _consumeWindowsBytes,
        onError: (Object error) {
          _windowsLines
              .add(jsonEncode({'event': 'BT_DISCONNECTED', 'error': '$error'}));
        },
      );
      return {'name': address};
    } catch (_) {
      if (_windowsPort != port) {
        if (port.isOpen) port.close();
        port.dispose();
      }
      rethrow;
    }
  }

  void _consumeWindowsBytes(Uint8List bytes) {
    _windowsPending += utf8.decode(bytes, allowMalformed: true);
    var newline = _windowsPending.indexOf('\n');
    while (newline >= 0) {
      final line = _windowsPending.substring(0, newline).replaceAll('\r', '');
      if (line.isNotEmpty) _windowsLines.add(line);
      _windowsPending = _windowsPending.substring(newline + 1);
      newline = _windowsPending.indexOf('\n');
    }
    if (_windowsPending.length > 16384) _windowsPending = '';
  }

  Future<void> send(String command) async {
    if (!Platform.isWindows) {
      await _methods.invokeMethod<void>('send', {'text': command});
      return;
    }
    final port = _windowsPort;
    if (port == null || !port.isOpen) {
      throw StateError('Walang aktibong Bluetooth COM connection.');
    }
    final bytes = Uint8List.fromList(utf8.encode(command));
    final written = port.write(bytes);
    if (written != bytes.length) {
      throw StateError('Hindi naisulat nang buo ang command sa ${port.name}.');
    }
  }

  Future<void> disconnect() async {
    if (Platform.isWindows) {
      await _closeWindowsPort();
    } else {
      await _methods.invokeMethod<void>('disconnect');
    }
  }

  Future<void> _closeWindowsPort() async {
    await _windowsReadSubscription?.cancel();
    _windowsReadSubscription = null;
    _windowsReader?.close();
    _windowsReader = null;
    final port = _windowsPort;
    _windowsPort = null;
    if (port != null) {
      if (port.isOpen) port.close();
      port.dispose();
    }
  }

  Future<bool> startLocationTracking() async => Platform.isWindows
      ? false
      : await _methods.invokeMethod<bool>('startLocationTracking') ?? false;

  Future<void> stopLocationTracking() => Platform.isWindows
      ? Future<void>.value()
      : _methods.invokeMethod<void>('stopLocationTracking');

  Future<String?> saveKml(String filename, String contents) async {
    if (Platform.isWindows) {
      final location = await getSaveLocation(
        suggestedName: filename,
        acceptedTypeGroups: const [
          XTypeGroup(label: 'KML file', extensions: ['kml']),
        ],
      );
      if (location == null) return null;
      await XFile.fromData(
        Uint8List.fromList(utf8.encode(contents)),
        mimeType: 'application/vnd.google-earth.kml+xml',
      ).saveTo(location.path);
      return location.path;
    }
    return _methods.invokeMethod<String>('saveKml', {
      'filename': filename,
      'contents': contents,
    });
  }

  Future<String?> savePng(String filename, List<int> pngBytes) async {
    if (Platform.isWindows) {
      final location = await getSaveLocation(
        suggestedName: filename,
        acceptedTypeGroups: const [
          XTypeGroup(label: 'PNG image', extensions: ['png']),
        ],
      );
      if (location == null) return null;
      await XFile.fromData(
        Uint8List.fromList(pngBytes),
        mimeType: 'image/png',
      ).saveTo(location.path);
      return location.path;
    }
    return _methods.invokeMethod<String>('savePng', {
      'filename': filename,
      'base64': base64Encode(pngBytes),
    });
  }

  Future<String?> saveCsv(String filename, String contents) async {
    if (Platform.isWindows) {
      final location = await getSaveLocation(
        suggestedName: filename,
        acceptedTypeGroups: const [
          XTypeGroup(label: 'CSV file', extensions: ['csv']),
        ],
      );
      if (location == null) return null;
      await XFile.fromData(
        Uint8List.fromList(utf8.encode(contents)),
        mimeType: 'text/csv',
      ).saveTo(location.path);
      return location.path;
    }
    return _methods.invokeMethod<String>('saveCsv', {
      'filename': filename,
      'contents': contents,
    });
  }
}

class BluetoothScannerHome extends StatefulWidget {
  const BluetoothScannerHome({super.key});

  @override
  State<BluetoothScannerHome> createState() => _BluetoothScannerHomeState();
}

class _BluetoothScannerHomeState extends State<BluetoothScannerHome> {
  final SppBridge _bridge = SppBridge();
  final StreamController<String> _lineController =
      StreamController<String>.broadcast();
  StreamSubscription<String>? _nativeSubscription;
  bool _connected = false;
  bool _activated = false;
  Completer<Map<String, dynamic>>? _authResponse;
  bool _busy = false;
  String _deviceLabel = 'Not connected';
  String _status = Platform.isWindows
      ? 'Pair the ESP32 in Windows first, then select its outgoing COM port.'
      : 'Pair the ESP32 in Android Bluetooth settings first.';

  String get _platformCode => Platform.isWindows ? 'W' : 'A';

  String get _platformLabel => Platform.isWindows ? 'Windows' : 'Android';

  @override
  void initState() {
    super.initState();
    _nativeSubscription = _bridge.lines.listen(
      _handleNativeLine,
      onError: (Object error) {
        if (mounted)
          setState(() => _status = 'Bluetooth receive error: $error');
      },
    );
  }

  void _handleNativeLine(String line) {
    _lineController.add(line);
    try {
      final decoded = jsonDecode(line);
      if (decoded is Map && <String>{'AUTH_STATUS', 'AUTH_OK', 'AUTH_ERROR'}.contains(decoded['event'])) {
        _authResponse?.complete(Map<String, dynamic>.from(decoded));
        _authResponse = null;
      }
      if (decoded is Map && decoded['event'] == 'BT_DISCONNECTED' && mounted) {
        setState(() {
          _connected = false;
          _activated = false;
          _deviceLabel = 'Not connected';
          _status = 'Bluetooth link lost. Reconnect to continue.';
        });
      }
    } on FormatException {
      // Most incoming lines are scan records, not JSON status events.
    }
  }

  Future<Map<String, dynamic>> _requestAuthEvent(String command) async {
    final completer = Completer<Map<String, dynamic>>();
    _authResponse = completer;
    try {
      await _bridge.send(command);
      return await completer.future.timeout(const Duration(seconds: 5));
    } finally {
      if (identical(_authResponse, completer)) _authResponse = null;
    }
  }

  Future<bool> _activateSession() async {
    final status = await _requestAuthEvent('auth?$_platformCode\n');
    if (status['event'] != 'AUTH_STATUS') {
      throw StateError('The firmware did not return an activation status.');
    }
    if (status['active'] == true) return true;
    if (status['locked'] == true) {
      throw StateError('The $_platformLabel activation is bound to another Bluetooth host.');
    }
    if (!mounted) return false;
    while (mounted) {
      final controller = TextEditingController();
      final code = await showDialog<String>(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) => AlertDialog(
          title: Text('Activate the $_platformLabel app'),
          content: TextField(
            controller: controller,
            autofocus: true,
            textCapitalization: TextCapitalization.characters,
            keyboardType: TextInputType.text,
            maxLength: 12,
            onSubmitted: (value) {
              if (RegExp(r'^[A-Za-z0-9]{12}$').hasMatch(value.trim())) {
                Navigator.pop(dialogContext, value.trim());
              }
            },
            decoration: const InputDecoration(labelText: '12-character activation code'),
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Disconnect')),
            FilledButton(onPressed: () => Navigator.pop(dialogContext, controller.text.trim()), child: const Text('Activate'))],
        ),
      );
      controller.dispose();
      if (code == null || !mounted) return false;
      if (!RegExp(r'^[A-Za-z0-9]{12}$').hasMatch(code)) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Enter exactly 12 alphanumeric characters.')));
        continue;
      }
      final result = await _requestAuthEvent('activate:${_platformCode.toLowerCase()}:${code.toLowerCase()}\n');
      if (result['event'] == 'AUTH_OK' && result['platform'] == (_platformCode == 'A' ? 'ANDROID' : 'WINDOWS')) return true;
      if (!mounted) return false;
      final reason = result['reason']?.toString();
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(_authErrorMessage(reason))));
      if (reason == 'bound_to_another_host' || reason == 'already_activated') return false;
    }
    return false;
  }

  String _authErrorMessage(String? reason) => switch (reason) {
    'code_already_used' => 'Nagamit na ang code na ito.',
    'invalid_code_or_platform' => 'Mali ang code o para ito sa Windows.',
    'bound_to_another_host' => 'Ang activation ay nakatali na sa ibang device.',
    _ => 'Hindi na-activate ang app. Subukang muli.',
  };

  Future<void> _connect() async {
    setState(() {
      _busy = true;
      _status = Platform.isWindows
          ? 'Searching available Windows COM ports…'
          : 'Loading paired Bluetooth devices…';
    });
    try {
      final devices = await _bridge.bondedDevices();
      if (!mounted) return;
      if (devices.isEmpty) {
        setState(() => _status = Platform.isWindows
            ? 'No COM ports found. Pair “Zirtech_4D_Scanner_SPP” in Windows Bluetooth settings first.'
            : 'No paired devices. Pair “Zirtech_4D_Scanner_SPP” in Android Settings.');
        return;
      }
      final selected = await showModalBottomSheet<Map<String, String>>(
        context: context,
        builder: (context) => SafeArea(
          child: ListView(
            shrinkWrap: true,
            children: [
              ListTile(
                title: Text(Platform.isWindows
                    ? 'Select the ESP32 Bluetooth COM port'
                    : 'Select paired ESP32 device'),
                subtitle: Platform.isWindows
                    ? const Text(
                        'Choose the outgoing “Standard Serial over Bluetooth link” port.')
                    : null,
              ),
              ...devices.map((device) => ListTile(
                    leading: const Icon(Icons.bluetooth),
                    title: Text(device['name']!),
                    subtitle: Text(device['address']!),
                    onTap: () => Navigator.pop(context, device),
                  )),
            ],
          ),
        ),
      );
      if (selected == null) return;
      setState(() => _status = 'Connecting to ${selected['name']}…');
      final result = await _bridge.connect(selected['address']!);
      if (!mounted) return;
      setState(() {
        _connected = true;
        _deviceLabel = (result['name'] ?? selected['name']) as String;
        _status = Platform.isWindows
            ? 'Connected over Bluetooth SPP via ${selected['address']}'
            : 'Connected over Classic Bluetooth SPP';
      });
      final activated = await _activateSession();
      if (mounted) setState(() => _activated = activated);
      if (activated) await _bridge.send('getcfg\n');
    } on PlatformException catch (error) {
      if (mounted) setState(() => _status = error.message ?? error.code);
    } catch (error) {
      if (mounted) setState(() => _status = 'Connection failed: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _disconnect() async {
    try {
      await _bridge.send('p\n');
      await _bridge.disconnect();
    } catch (_) {}
    if (mounted) {
      setState(() {
        _connected = false;
        _activated = false;
        _deviceLabel = 'Not connected';
        _status = 'Disconnected';
      });
    }
  }

  Future<void> _send(String command) async {
    if (!_connected) {
      if (mounted)
        setState(
            () => _status = 'Connect to the ESP32 before sending commands.');
      return;
    }
    try {
      await _bridge.send(command);
    } on PlatformException catch (error) {
      if (mounted)
        setState(() => _status = error.message ?? 'Bluetooth write failed');
    } catch (error) {
      if (mounted) setState(() => _status = 'Bluetooth write failed: $error');
    }
  }

  @override
  void dispose() {
    _nativeSubscription?.cancel();
    _lineController.close();
    unawaited(_bridge.stopLocationTracking());
    _bridge.disconnect();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: const Text('Zirtech ESP32 Scanner'),
          actions: [
            IconButton(
              tooltip: _connected ? 'Disconnect' : 'Connect paired ESP32',
              onPressed: _busy ? null : (_connected ? _disconnect : _connect),
              icon: Icon(
                  _connected ? Icons.bluetooth_connected : Icons.bluetooth),
            ),
          ],
        ),
        body: Column(
          children: [
            Material(
              color:
                  _connected ? Colors.green.shade900 : Colors.blueGrey.shade900,
              child: ListTile(
                dense: true,
                leading: Icon(_connected ? Icons.link : Icons.link_off),
                title: Text(_deviceLabel),
                subtitle: Text(_status),
                trailing: _busy
                    ? const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : null,
                onTap: _busy ? null : (_connected ? _disconnect : _connect),
              ),
            ),
            Expanded(
              child: !_connected
                  ? Center(child: Text(_status, textAlign: TextAlign.center))
              : !_activated
                      ? Center(child: Text(_status, textAlign: TextAlign.center))
                      : CrossSectionV39Screen(
                rawLineStream: _lineController.stream,
                locationFixStream: _bridge.locationFixes,
                onSendCommand: (command) => _send(command),
                onStartLocationTracking: _bridge.startLocationTracking,
                onStopLocationTracking: _bridge.stopLocationTracking,
                onSaveKml: _bridge.saveKml,
                onSaveCsv: _bridge.saveCsv,
                onSaveImage: _bridge.savePng,
              ),
            ),
          ],
        ),
      );
}
