import 'dart:convert';

import '../core/repo.dart';

/// Parsed sensor message (shared by MQTT and Bluetooth LE).
class SensorPayload {
  final String? location;
  final Map<String, double> values;
  const SensorPayload(this.location, this.values);
}

/// Parameters accepted from external sensors and their units. Anything else
/// in the payload is ignored — values are never invented or interpolated.
const sensorParams = <String, String>{
  'temp_c': '°C',
  'humidity_pct': '%',
  'nh3_ppm': 'ppm',
  'co2_ppm': 'ppm',
  'light_lux': 'lux',
  'air_speed_ms': 'm/s',
  'water_temp_c': '°C',
  'water_flow_lpm': 'L/min',
  'power_ok': '',
  'fan_ok': '',
};

/// Plausible physical ranges; readings outside are rejected as sensor faults.
const sensorPlausible = <String, List<double>>{
  'temp_c': [-30, 70],
  'humidity_pct': [0, 100],
  'nh3_ppm': [0, 500],
  'co2_ppm': [250, 20000],
  'light_lux': [0, 200000],
  'air_speed_ms': [0, 30],
  'water_temp_c': [-5, 60],
  'water_flow_lpm': [0, 200],
  'power_ok': [0, 1],
  'fan_ok': [0, 1],
};

/// Pure parser (unit-tested). Returns null for anything that is not a JSON object.
SensorPayload? parseSensorPayload(String text, {List<String>? rejected}) {
  Object? j;
  try {
    j = jsonDecode(text);
  } catch (_) {
    return null;
  }
  if (j is! Map) return null;
  final out = <String, double>{};
  for (final k in sensorParams.keys) {
    final v = j[k];
    double? val;
    if (v is num) val = v.toDouble();
    if (v is bool) val = v ? 1 : 0;
    if (val == null || val.isNaN || val.isInfinite) continue;
    final r = sensorPlausible[k]!;
    if (val < r[0] || val > r[1]) {
      rejected?.add('$k=$val');
      continue;
    }
    out[k] = val;
  }
  final loc = j['location']?.toString();
  return SensorPayload(loc == null || loc.isEmpty ? null : loc, out);
}

/// Stores readings with a per-parameter throttle.
class SensorIngest {
  SensorIngest(this.source, {this.minIntervalS = 60});
  final String source; // 'mqtt' | 'ble'
  int minIntervalS;
  final Map<String, DateTime> _lastSaved = {};

  /// Returns the number of readings stored.
  Future<int> ingest(String text, int farmId) async {
    final rejected = <String>[];
    final p = parseSensorPayload(text, rejected: rejected);
    if (p == null) {
      await Repo.i.logError('$source.payload', 'not a JSON object: ${text.length > 120 ? text.substring(0, 120) : text}', null);
      return 0;
    }
    if (rejected.isNotEmpty) {
      await Repo.i.logError('$source.range', 'implausible values rejected: ${rejected.join(', ')}', null);
    }
    var n = 0;
    final now = DateTime.now();
    for (final e in p.values.entries) {
      final key = '${p.location ?? ''}|${e.key}';
      final last = _lastSaved[key];
      if (last != null && now.difference(last).inSeconds < minIntervalS) continue;
      _lastSaved[key] = now;
      await Repo.i.insert('env_readings', {
        'farm_id': farmId,
        'ts': now.toIso8601String(),
        'location': p.location,
        'param': e.key,
        'value': e.value,
        'unit': sensorParams[e.key],
        'source': source,
      }, audit: false);
      n++;
    }
    return n;
  }
}
