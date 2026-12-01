/// Frame utilities for camera clips and on-device models (pure Dart).
library frames;

import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// Converts an Android YUV_420_888 frame (three planes) to an RGB image.
/// [uvPixelStride] is 1 for I420 and 2 for NV21/NV12-style interleaving.
img.Image yuv420ToImage({
  required int width,
  required int height,
  required Uint8List y,
  required Uint8List u,
  required Uint8List v,
  required int yRowStride,
  required int uvRowStride,
  required int uvPixelStride,
}) {
  final out = img.Image(width: width, height: height);
  for (var row = 0; row < height; row++) {
    final uvRow = (row >> 1) * uvRowStride;
    for (var col = 0; col < width; col++) {
      final yi = row * yRowStride + col;
      final uvi = uvRow + (col >> 1) * uvPixelStride;
      final yy = yi < y.length ? y[yi] : 0;
      final uu = (uvi < u.length ? u[uvi] : 128) - 128;
      final vv = (uvi < v.length ? v[uvi] : 128) - 128;
      final r = (yy + 1.402 * vv).round().clamp(0, 255);
      final g = (yy - 0.344136 * uu - 0.714136 * vv).round().clamp(0, 255);
      final b = (yy + 1.772 * uu).round().clamp(0, 255);
      out.setPixelRgb(col, row, r, g, b);
    }
  }
  return out;
}

/// JPEG for upload: longest side limited to [maxSide] px.
Uint8List toJpeg(img.Image im, {int maxSide = 1024, int quality = 85}) {
  final longest = im.width > im.height ? im.width : im.height;
  final scaled = longest > maxSide
      ? (im.width >= im.height ? img.copyResize(im, width: maxSide) : img.copyResize(im, height: maxSide))
      : im;
  return Uint8List.fromList(img.encodeJpg(scaled, quality: quality));
}

/// Model input tensor [1, h, w, 3] as nested lists, normalised per [norm]:
/// '0_1' → x/255, '-1_1' → x/127.5 − 1, 'uint8' → raw 0..255 ints.
List<List<List<List<num>>>> imageToTensor(img.Image src, int h, int w, String norm) {
  final im = img.copyResize(src, width: w, height: h);
  num f(num c) => switch (norm) {
        '-1_1' => c / 127.5 - 1,
        'uint8' => c.toInt(),
        _ => c / 255.0,
      };
  return [
    [
      for (var yy = 0; yy < h; yy++)
        [
          for (var xx = 0; xx < w; xx++)
            () {
              final p = im.getPixel(xx, yy);
              return <num>[f(p.r), f(p.g), f(p.b)];
            }()
        ]
    ]
  ];
}

/// Labels file: plain text (one per line) or CSV with a header whose last
/// column is the display name (e.g. YAMNet's yamnet_class_map.csv).
List<String> parseLabels(String text) {
  final lines = text.split(RegExp(r'\r?\n')).map((l) => l.trim()).where((l) => l.isNotEmpty).toList();
  if (lines.isEmpty) return const [];
  final isCsv = lines.first.contains(',') && lines.first.toLowerCase().contains('name');
  if (!isCsv) return lines;
  final out = <String>[];
  for (final l in lines.skip(1)) {
    final cells = <String>[];
    final buf = StringBuffer();
    var q = false;
    for (var i = 0; i < l.length; i++) {
      final ch = l[i];
      if (ch == '"') {
        q = !q;
      } else if (ch == ',' && !q) {
        cells.add(buf.toString());
        buf.clear();
      } else {
        buf.write(ch);
      }
    }
    cells.add(buf.toString());
    out.add(cells.last.trim());
  }
  return out;
}

/// Indices of the [k] largest scores, best first.
List<int> topK(List<double> scores, int k) {
  final idx = List<int>.generate(scores.length, (i) => i)..sort((a, b) => scores[b].compareTo(scores[a]));
  return idx.take(k).toList();
}
