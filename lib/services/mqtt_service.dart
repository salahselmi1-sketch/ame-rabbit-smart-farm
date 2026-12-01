import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:mqtt_client/mqtt_client.dart';
import 'package:mqtt_client/mqtt_server_client.dart';

import '../core/repo.dart';
import 'sensor_ingest.dart';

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
  final SensorIngest _ingest = SensorIngest('mqtt');
  int farmId = 1;

  static const knownParams = sensorParams;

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
    await _ingest.ingest(text, farmId);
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
