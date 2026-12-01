import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import '../core/repo.dart';
import 'sensor_ingest.dart';

/// Bluetooth LE sensor link (ESP32 firmware: firmware/esp32_ble_sensor).
/// The node exposes [serviceUuid] with a notify characteristic [dataUuid]
/// that streams the same JSON payload as MQTT, one object per line ("\n").
class BleSensorService extends ChangeNotifier {
  BleSensorService._();
  static final BleSensorService i = BleSensorService._();

  static final serviceUuid = Guid('9b7e0001-5c2a-4e2f-9a43-5a8f2a6b0a01');
  static final dataUuid = Guid('9b7e0002-5c2a-4e2f-9a43-5a8f2a6b0a01');

  final SensorIngest _ingest = SensorIngest('ble');
  final List<ScanResult> found = [];
  BluetoothDevice? device;
  String status = 'idle';
  String? lastPayload;
  DateTime? lastTs;
  int farmId = 1;
  final StringBuffer _buf = StringBuffer();
  StreamSubscription? _scanSub, _valSub, _connSub;

  Future<bool> supported() async {
    try {
      return await FlutterBluePlus.isSupported;
    } catch (_) {
      return false;
    }
  }

  Future<void> scan() async {
    found.clear();
    if (!await supported()) {
      status = 'unsupported';
      notifyListeners();
      return;
    }
    if (FlutterBluePlus.adapterStateNow != BluetoothAdapterState.on) {
      status = 'bluetooth_off';
      notifyListeners();
      return;
    }
    status = 'scanning';
    notifyListeners();
    await _scanSub?.cancel();
    _scanSub = FlutterBluePlus.scanResults.listen((list) {
      found
        ..clear()
        ..addAll(list);
      notifyListeners();
    });
    try {
      await FlutterBluePlus.startScan(withServices: [serviceUuid], timeout: const Duration(seconds: 10));
      await FlutterBluePlus.isScanning.where((s) => s == false).first;
    } catch (e, st) {
      await Repo.i.logError('ble.scan', e, st);
      status = 'error: $e';
      notifyListeners();
      return;
    }
    status = found.isEmpty ? 'not_found' : 'found';
    notifyListeners();
  }

  Future<void> connect(BluetoothDevice d, int farm) async {
    await disconnect();
    farmId = farm;
    status = 'connecting';
    notifyListeners();
    try {
      await d.connect(timeout: const Duration(seconds: 15));
      device = d;
      _connSub = d.connectionState.listen((s) {
        if (s == BluetoothConnectionState.disconnected) {
          status = 'disconnected';
          notifyListeners();
        }
      });
      final services = await d.discoverServices();
      BluetoothCharacteristic? ch;
      for (final s in services) {
        if (s.uuid != serviceUuid) continue;
        for (final c in s.characteristics) {
          if (c.uuid == dataUuid) ch = c;
        }
      }
      if (ch == null) {
        status = 'service_missing';
        notifyListeners();
        await d.disconnect();
        return;
      }
      _valSub = ch.onValueReceived.listen(_onBytes);
      await ch.setNotifyValue(true);
      await Repo.i.setSetting('ble.device', d.remoteId.str);
      status = 'connected';
      notifyListeners();
    } catch (e, st) {
      await Repo.i.logError('ble.connect', e, st);
      status = 'error: $e';
      notifyListeners();
    }
  }

  void _onBytes(List<int> bytes) {
    _buf.write(utf8.decode(bytes, allowMalformed: true));
    final text = _buf.toString();
    _buf.clear();
    // keep any trailing partial line for the next notification
    final lines = text.split('\n');
    final tail = lines.removeLast();
    if (tail.length < 2048) _buf.write(tail);
    for (final l in lines) {
      final line = l.trim();
      if (line.isEmpty) continue;
      lastPayload = line;
      lastTs = DateTime.now();
      _ingest.ingest(line, farmId);
    }
    notifyListeners();
  }

  Future<void> disconnect() async {
    await _valSub?.cancel();
    await _connSub?.cancel();
    _valSub = null;
    _connSub = null;
    try {
      await device?.disconnect();
    } catch (_) {}
    device = null;
    status = 'idle';
    notifyListeners();
  }
}
