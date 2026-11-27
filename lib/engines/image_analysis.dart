import 'dart:math' as math;
import 'dart:typed_data';

/// Real, model-free image measurements on a luminance (grey) plane:
///  - brightness (mean), contrast (std dev)
///  - sharpness (variance of the Laplacian)
///  - exposure clipping (dark / bright pixel fractions)
///  - motion between frames (mean absolute difference, changed-pixel ratio)
/// These quantify *image quality* and *scene activity*. They do not detect
/// diseases. Disease detection requires a trained, validated model (see
/// ModelRegistry) — none is bundled with v1.0.0.
class GreyImage {
  final int width;
  final int height;
  final Uint8List data; // row-major, width*height
  GreyImage(this.width, this.height, this.data);

  /// Down-sample a plane with row stride (e.g. Y plane of YUV420).
  factory GreyImage.fromPlane(Uint8List plane, int width, int height, int stride, {int step = 4}) {
    final w = width ~/ step;
    final h = height ~/ step;
    final out = Uint8List(w * h);
    for (var y = 0; y < h; y++) {
      final row = y * step * stride;
      for (var x = 0; x < w; x++) {
        final idx = row + x * step;
        out[y * w + x] = idx < plane.length ? plane[idx] : 0;
      }
    }
    return GreyImage(w, h, out);
  }
}

class QualityReport {
  final double brightness; // 0..255
  final double contrast;
  final double sharpness; // Laplacian variance
  final double darkFraction;
  final double brightFraction;
  final List<String> issues; // codes: too_dark, too_bright, blurry, low_contrast
  const QualityReport(this.brightness, this.contrast, this.sharpness,
      this.darkFraction, this.brightFraction, this.issues);

  bool get usable => issues.isEmpty;

  Map<String, dynamic> toJson() => {
        'brightness': brightness,
        'contrast': contrast,
        'sharpness': sharpness,
        'dark_fraction': darkFraction,
        'bright_fraction': brightFraction,
        'issues': issues,
      };
}

class QualityThresholds {
  final double minBrightness;
  final double maxBrightness;
  final double minContrast;
  final double minSharpness;
  final double maxClipFraction;
  const QualityThresholds({
    this.minBrightness = 50,
    this.maxBrightness = 205,
    this.minContrast = 20,
    this.minSharpness = 60,
    this.maxClipFraction = 0.25,
  });
}

class ImageAnalyzer {
  static QualityReport quality(GreyImage img, [QualityThresholds t = const QualityThresholds()]) {
    final n = img.data.length;
    if (n == 0 || img.width < 3 || img.height < 3) {
      return const QualityReport(0, 0, 0, 0, 0, ['empty']);
    }
    var sum = 0.0, dark = 0, bright = 0;
    for (final v in img.data) {
      sum += v;
      if (v < 16) dark++;
      if (v > 240) bright++;
    }
    final mean = sum / n;
    var ss = 0.0;
    for (final v in img.data) {
      final dv = v.toDouble() - mean;
      ss += dv * dv;
    }
    final std = math.sqrt(ss / n);
    // Laplacian 4-neighbour
    final w = img.width, h = img.height, d = img.data;
    var ls = 0.0, ls2 = 0.0, cnt = 0;
    for (var y = 1; y < h - 1; y++) {
      for (var x = 1; x < w - 1; x++) {
        final i = y * w + x;
        final lap = (d[i - 1] + d[i + 1] + d[i - w] + d[i + w] - 4 * d[i]).toDouble();
        ls += lap;
        ls2 += lap * lap;
        cnt++;
      }
    }
    final lm = ls / cnt;
    final lapVar = ls2 / cnt - lm * lm;
    final issues = <String>[];
    if (mean < t.minBrightness) issues.add('too_dark');
    if (mean > t.maxBrightness) issues.add('too_bright');
    if (std < t.minContrast) issues.add('low_contrast');
    if (lapVar < t.minSharpness) issues.add('blurry');
    if (dark / n > t.maxClipFraction) issues.add('underexposed_areas');
    if (bright / n > t.maxClipFraction) issues.add('overexposed_areas');
    return QualityReport(mean, std, lapVar, dark / n, bright / n, issues);
  }
}

class MotionSample {
  final DateTime ts;
  final double meanAbsDiff;
  final double changedRatio; // fraction of pixels with |diff| > threshold
  const MotionSample(this.ts, this.meanAbsDiff, this.changedRatio);
}

/// Frame-differencing motion meter with an inactivity detector.
class MotionDetector {
  final int pixelThreshold;
  GreyImage? _prev;
  final List<MotionSample> history = [];
  final int maxHistory;

  MotionDetector({this.pixelThreshold = 25, this.maxHistory = 3600});

  MotionSample? push(GreyImage img, DateTime ts) {
    final prev = _prev;
    _prev = img;
    if (prev == null || prev.data.length != img.data.length) return null;
    var sum = 0, changed = 0;
    for (var i = 0; i < img.data.length; i++) {
      final diff = (img.data[i] - prev.data[i]).abs();
      sum += diff;
      if (diff > pixelThreshold) changed++;
    }
    final s = MotionSample(ts, sum / img.data.length, changed / img.data.length);
    history.add(s);
    if (history.length > maxHistory) history.removeAt(0);
    return s;
  }

  /// Mean changed-ratio over the last [window].
  double? activity(Duration window, DateTime now) {
    final from = now.subtract(window);
    final xs = history.where((s) => s.ts.isAfter(from)).map((s) => s.changedRatio).toList();
    if (xs.isEmpty) return null;
    return xs.reduce((a, b) => a + b) / xs.length;
  }

  /// True when activity stayed below [minRatio] for the whole [window] and
  /// enough samples exist to judge.
  bool inactive(Duration window, DateTime now, {double minRatio = 0.002, int minSamples = 20}) {
    final from = now.subtract(window);
    final xs = history.where((s) => s.ts.isAfter(from)).toList();
    if (xs.length < minSamples) return false;
    return xs.every((s) => s.changedRatio < minRatio);
  }

  void reset() {
    _prev = null;
    history.clear();
  }
}

class FrequencyEstimate {
  final double hz;
  final double prominence; // peak power / mean power in band
  final double durationS;
  const FrequencyEstimate(this.hz, this.prominence, this.durationS);
  double get perMinute => hz * 60;
  /// Heuristic reliability gate; the UI labels results experimental.
  bool get reliable => prominence >= 3 && durationS >= 15;
}

/// Dominant periodicity of a (possibly unevenly sampled) brightness signal
/// from a region of interest — used for an *experimental* breathing-rate
/// estimate. Samples are resampled to [fs] Hz by linear interpolation, the
/// mean is removed and a direct DFT is evaluated over [fMin, fMax].
class PeriodicityAnalyzer {
  static FrequencyEstimate? dominant(List<DateTime> ts, List<double> v,
      {double fs = 10, double fMin = 0.4, double fMax = 5.0, double stepHz = 0.02}) {
    if (ts.length < 20 || ts.length != v.length) return null;
    final t0 = ts.first;
    final t = [for (final x in ts) x.difference(t0).inMicroseconds / 1e6];
    final dur = t.last;
    if (dur < 5) return null;
    final n = (dur * fs).floor();
    final y = List<double>.filled(n, 0);
    var j = 0;
    for (var i = 0; i < n; i++) {
      final ti = i / fs;
      while (j < t.length - 2 && t[j + 1] < ti) {
        j++;
      }
      final span = t[j + 1] - t[j];
      final a = span <= 0 ? 0.0 : (ti - t[j]) / span;
      y[i] = v[j] + (v[j + 1] - v[j]) * a.clamp(0.0, 1.0);
    }
    final m = y.reduce((a, b) => a + b) / n;
    for (var i = 0; i < n; i++) {
      y[i] -= m;
    }
    var bestF = 0.0, bestP = 0.0, sumP = 0.0;
    var cnt = 0;
    for (var f = fMin; f <= fMax; f += stepHz) {
      var re = 0.0, im = 0.0;
      for (var i = 0; i < n; i++) {
        final ang = 2 * math.pi * f * i / fs;
        re += y[i] * math.cos(ang);
        im -= y[i] * math.sin(ang);
      }
      final pw = re * re + im * im;
      sumP += pw;
      cnt++;
      if (pw > bestP) {
        bestP = pw;
        bestF = f;
      }
    }
    if (cnt == 0 || sumP == 0) return null;
    return FrequencyEstimate(bestF, bestP / (sumP / cnt), dur);
  }

  /// Mean luminance in a centred ROI covering [fraction] of each side.
  static double roiMean(GreyImage img, {double fraction = 0.4}) {
    final w = img.width, h = img.height;
    final x0 = (w * (1 - fraction) / 2).floor(), x1 = (w * (1 + fraction) / 2).floor();
    final y0 = (h * (1 - fraction) / 2).floor(), y1 = (h * (1 + fraction) / 2).floor();
    var s = 0, c = 0;
    for (var y = y0; y < y1; y++) {
      for (var x = x0; x < x1; x++) {
        s += img.data[y * w + x];
        c++;
      }
    }
    return c == 0 ? 0 : s / c;
  }
}
