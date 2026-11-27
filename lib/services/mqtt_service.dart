import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:mqtt_client/mqtt_client.dart';
import 'package:mqtt_client/mqtt_server_client.dart';

import '../core/repo.dart';

/// Receives sensor JSON over MQTT (e.g. from the ESP32 firmware in
/// firmware/esp32_mqtt_sensor). Expected payload:
/// {"location":"hall-1","temp_c":24.3,"humidity_pct":61,"nh3_ppm":4,"co2_ppm":850}
/// Readings are stored with source = 'mqtt' (at most one per parameter per
/// [minIntervalS] seconds to protect storage).
class MqttService extends ChangeNotifier {
  MqttService._();
  static final MqttService i = MqttService._();

  MqttServerClient? _client;
  StreamSubscription? _sub;
  String status = 'disconnected';
  String? lastPayload;
  DateTime? lastTs;
  final Map<String, DateTime> _lastSaved = {};
  int minIntervalS = 60;
  int farmId = 1;

  static const knownParams = {
    'temp_c': '°C', 'humidity_pct': '%', 'nh3_ppm': 'ppm', 'co2_ppm': 'ppm',
    'light_lux': 'lux', 'air_speed_ms': 'm/s', 'water_temp_c': '°C',
    'water_flow_lpm': 'L/min', 'power_ok': '', 'fan_ok': '',
  };

  Future<void> connect({
    required String host,
    int port = 1883,
    required String topic,
    String? user,
    String? pass,
    required int farm,
  }) async {
    await disconnect();
    farmId = farm;
    final id = 'ame_farm_${DateTime.now().millisecondsSinceEpoch}';
    final c = MqttServerClient.withPort(host, id, port);
    c.keepAlivePeriod = 30;
    c.logging(on: false);
    c.autoReconnect = true;
    final msg = MqttConnectMessage().withClientIdentifier(id).startClean();
    if (user != null && user.isNotEmpty) msg.authenticateAs(user, pass ?? '');
    c.connectionMessage = msg;
    status = 'connecting';
    notifyListeners();
    try {
      await c.connect();
    } catch (e, st) {
      status = 'error: $e';
      notifyListeners();
      await Repo.i.logError('mqtt.connect', e, st);
      c.disconnect();
      return;
    }
    if (c.connectionStatus?.state != MqttConnectionState.connected) {
      status = 'failed: ${c.connectionStatus?.returnCode}';
      notifyListeners();
      c.disconnect();
      return;
    }
    _client = c;
    status = 'connected';
    c.subscribe(topic, MqttQos.atLeastOnce);
    _sub = c.updates?.listen((events) {
      for (final e in events) {
        final m = e.payload;
        if (m is MqttPublishMessage) {
          final text = MqttPublishPayload.bytesToStringAsString(m.payload.message);
          _handle(text);
        }
      }
    });
    notifyListeners();
  }

  Future<void> _handle(String text) async {
    lastPayload = text;
    lastTs = DateTime.now();
    notifyListeners();
    try {
      final j = jsonDecode(text);
      if (j is! Map) return;
      final loc = j['location']?.toString();
      for (final k in knownParams.keys) {
        final v = j[k];
        double? val;
        if (v is num) val = v.toDouble();
        if (v is bool) val = v ? 1 : 0;
        if (val == null) continue;
        final last = _lastSaved[k];
        if (last != null && DateTime.now().difference(last).inSeconds < minIntervalS) continue;
        _lastSaved[k] = DateTime.now();
        await Repo.i.insert('env_readings', {
          'farm_id': farmId,
          'ts': DateTime.now().toIso8601String(),
          'location': loc,
          'param': k,
          'value': val,
          'unit': knownParams[k],
          'source': 'mqtt',
        }, audit: false);
      }
    } catch (e, st) {
      await Repo.i.logError('mqtt.payload', e, st);
    }
  }

  Future<void> disconnect() async {
    await _sub?.cancel();
    _sub = null;
    _client?.disconnect();
    _client = null;
    status = 'disconnected';
    notifyListeners();
  }
}
