import 'dart:math' as math;
import 'dart:typed_data';

/// Model-free acoustic measurements on 16-bit mono PCM:
///  - RMS level (dBFS), peak level
///  - adaptive noise floor
///  - acoustic *event* segmentation (energy above floor)
///  - per-event features: duration, peak dB, zero-crossing rate, spectral
///    centroid (FFT)
/// Events are UNCLASSIFIED candidates. The app never states that an event is
/// a sneeze, pain or distress unless a person labels it or a validated model
/// is installed. Labelled clips build the training dataset.
class AudioFrameStats {
  final double rmsDb;
  final double peakDb;
  final double zcr;
  const AudioFrameStats(this.rmsDb, this.peakDb, this.zcr);
}

class AcousticEvent {
  final double startS;
  final double durationS;
  final double peakDb;
  final double meanDb;
  final double zcr;
  final double centroidHz;
  const AcousticEvent(this.startS, this.durationS, this.peakDb, this.meanDb, this.zcr, this.centroidHz);

  /// Descriptive shape only (not a diagnosis).
  String get shape {
    if (durationS < 0.35) return 'impulsive';
    if (durationS < 1.5) return 'short';
    return 'sustained';
  }

  Map<String, dynamic> toJson() => {
        'start_s': startS,
        'duration_s': durationS,
        'peak_db': peakDb,
        'mean_db': meanDb,
        'zcr': zcr,
        'centroid_hz': centroidHz,
        'shape': shape,
      };
}

class AudioAnalyzer {
  static Int16List bytesToPcm(Uint8List bytes) {
    final n = bytes.length ~/ 2;
    final bd = ByteData.sublistView(bytes, 0, n * 2);
    final out = Int16List(n);
    for (var i = 0; i < n; i++) {
      out[i] = bd.getInt16(i * 2, Endian.little);
    }
    return out;
  }

  static double toDb(double amp) => amp <= 1e-9 ? -120 : 20 * math.log(amp) / math.ln10;

  static AudioFrameStats frameStats(Int16List s, [int start = 0, int? end]) {
    final e = end ?? s.length;
    if (e - start <= 0) return const AudioFrameStats(-120, -120, 0);
    var ss = 0.0, peak = 0, zc = 0;
    for (var i = start; i < e; i++) {
      final v = s[i];
      ss += v.toDouble() * v;
      final a = v.abs();
      if (a > peak) peak = a;
      if (i > start && ((s[i - 1] >= 0) != (v >= 0))) zc++;
    }
    final rms = math.sqrt(ss / (e - start)) / 32768.0;
    return AudioFrameStats(toDb(rms), toDb(peak / 32768.0), zc / (e - start));
  }

  /// In-place iterative radix-2 FFT. Length must be a power of two.
  static void fft(Float64List re, Float64List im) {
    final n = re.length;
    for (var i = 1, j = 0; i < n; i++) {
      var bit = n >> 1;
      for (; (j & bit) != 0; bit >>= 1) {
        j ^= bit;
      }
      j ^= bit;
      if (i < j) {
        final tr = re[i];
        re[i] = re[j];
        re[j] = tr;
        final ti = im[i];
        im[i] = im[j];
        im[j] = ti;
      }
    }
    for (var len = 2; len <= n; len <<= 1) {
      final ang = -2 * math.pi / len;
      final wr = math.cos(ang), wi = math.sin(ang);
      for (var i = 0; i < n; i += len) {
        var cr = 1.0, ci = 0.0;
        for (var k = 0; k < len ~/ 2; k++) {
          final ur = re[i + k], ui = im[i + k];
          final xr = re[i + k + len ~/ 2], xi = im[i + k + len ~/ 2];
          final vr = xr * cr - xi * ci;
          final vi = xr * ci + xi * cr;
          re[i + k] = ur + vr;
          im[i + k] = ui + vi;
          re[i + k + len ~/ 2] = ur - vr;
          im[i + k + len ~/ 2] = ui - vi;
          final ncr = cr * wr - ci * wi;
          ci = cr * wi + ci * wr;
          cr = ncr;
        }
      }
    }
  }

  static double spectralCentroid(Int16List s, int start, int sampleRate, {int n = 512}) {
    final re = Float64List(n), im = Float64List(n);
    for (var i = 0; i < n; i++) {
      final idx = start + i;
      final w = 0.5 - 0.5 * math.cos(2 * math.pi * i / (n - 1)); // Hann
      re[i] = idx < s.length ? s[idx].toDouble() * w : 0.0;
    }
    fft(re, im);
    var numer = 0.0, den = 0.0;
    for (var k = 1; k < n ~/ 2; k++) {
      final mag = math.sqrt(re[k] * re[k] + im[k] * im[k]);
      numer += mag * k * sampleRate / n;
      den += mag;
    }
    return den == 0 ? 0 : numer / den;
  }

  /// Segment events whose frame level exceeds the noise floor by
  /// [marginDb] for at least [minFrames] frames.
  static List<AcousticEvent> detectEvents(Int16List s, int sampleRate,
      {double frameMs = 32, double marginDb = 12, int minFrames = 2, double floorPercentile = 0.2}) {
    final fl = (sampleRate * frameMs / 1000).round();
    if (fl <= 0 || s.length < fl * 4) return const [];
    final frames = <AudioFrameStats>[];
    for (var i = 0; i + fl <= s.length; i += fl) {
      frames.add(frameStats(s, i, i + fl));
    }
    final sorted = frames.map((f) => f.rmsDb).toList()..sort();
    final fi = math.min(sorted.length - 1, math.max(0, (sorted.length * floorPercentile).floor()));
    final floor = sorted[fi];
    final thr = floor + marginDb;
    final events = <AcousticEvent>[];
    var i = 0;
    while (i < frames.length) {
      if (frames[i].rmsDb > thr) {
        final st = i;
        while (i < frames.length && frames[i].rmsDb > thr - 3) {
          i++;
        }
        final len = i - st;
        if (len >= minFrames) {
          var peak = -120.0, sumDb = 0.0, zcr = 0.0;
          for (var k = st; k < i; k++) {
            peak = math.max(peak, frames[k].peakDb);
            sumDb += frames[k].rmsDb;
            zcr += frames[k].zcr;
          }
          final loudest = List.generate(len, (k) => st + k)
              .reduce((a, b) => frames[a].rmsDb >= frames[b].rmsDb ? a : b);
          events.add(AcousticEvent(
            st * fl / sampleRate,
            len * fl / sampleRate,
            peak,
            sumDb / len,
            zcr / len,
            spectralCentroid(s, loudest * fl, sampleRate),
          ));
        }
      } else {
        i++;
      }
    }
    return events;
  }

  /// Minimal PCM16 mono WAV writer.
  static Uint8List wav(Int16List pcm, int sampleRate) {
    final dataLen = pcm.length * 2;
    final b = ByteData(44 + dataLen);
    void str(int o, String s) {
      for (var i = 0; i < s.length; i++) {
        b.setUint8(o + i, s.codeUnitAt(i));
      }
    }

    str(0, 'RIFF');
    b.setUint32(4, 36 + dataLen, Endian.little);
    str(8, 'WAVE');
    str(12, 'fmt ');
    b.setUint32(16, 16, Endian.little);
    b.setUint16(20, 1, Endian.little);
    b.setUint16(22, 1, Endian.little);
    b.setUint32(24, sampleRate, Endian.little);
    b.setUint32(28, sampleRate * 2, Endian.little);
    b.setUint16(32, 2, Endian.little);
    b.setUint16(34, 16, Endian.little);
    str(36, 'data');
    b.setUint32(40, dataLen, Endian.little);
    for (var i = 0; i < pcm.length; i++) {
      b.setInt16(44 + i * 2, pcm[i], Endian.little);
    }
    return b.buffer.asUint8List();
  }

  /// Reads a PCM16 WAV (mono, or stereo mixed to mono). Throws FormatException otherwise.
  static (Int16List, int) readWav(Uint8List bytes) {
    final bd = ByteData.sublistView(bytes);
    String tag(int o) => String.fromCharCodes(bytes.sublist(o, o + 4));
    if (bytes.length < 44 || tag(0) != 'RIFF' || tag(8) != 'WAVE') throw const FormatException('not a WAV file');
    var off = 12;
    int? ch, rate, bits, fmt, dOff, dLen;
    while (off + 8 <= bytes.length) {
      final id = tag(off);
      final len = bd.getUint32(off + 4, Endian.little);
      if (id == 'fmt ') {
        fmt = bd.getUint16(off + 8, Endian.little);
        ch = bd.getUint16(off + 10, Endian.little);
        rate = bd.getUint32(off + 12, Endian.little);
        bits = bd.getUint16(off + 22, Endian.little);
      } else if (id == 'data') {
        dOff = off + 8;
        dLen = len < bytes.length - dOff ? len : bytes.length - dOff;
        break;
      }
      off += 8 + len + (len & 1);
    }
    if (fmt != 1 || bits != 16 || ch == null || ch < 1 || rate == null || dOff == null || dLen == null) {
      throw const FormatException('only PCM 16-bit WAV is supported');
    }
    final frames = dLen ~/ (2 * ch);
    final out = Int16List(frames);
    for (var i = 0; i < frames; i++) {
      var sum = 0;
      for (var c = 0; c < ch; c++) {
        sum += bd.getInt16(dOff + (i * ch + c) * 2, Endian.little);
      }
      out[i] = sum ~/ ch;
    }
    return (out, rate);
  }
}
