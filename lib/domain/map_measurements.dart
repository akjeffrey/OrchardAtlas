import 'dart:math' as math;

import 'landscape.dart';
import 'models.dart';

const _radius = 6371008.8;
const _rad = math.pi / 180;
const _foot = 0.3048;
const _acre = 43560 * _foot * _foot;

/// Ground distance along every segment, without closing the row.
double rowMeters(List<Coordinates> points) {
  var length = 0.0;
  for (var i = 1; i < points.length; i++) {
    final a = points[i - 1], b = points[i];
    final y = math.sin((b.latitude - a.latitude) * _rad / 2);
    final x = math.sin((b.longitude - a.longitude) * _rad / 2);
    final h =
        y * y +
        math.cos(a.latitude * _rad) * math.cos(b.latitude * _rad) * x * x;
    length += 2 * _radius * math.asin(math.sqrt(h.clamp(0, 1)));
  }
  return length;
}

/// Spherical trapezoids, including the closing edge. Subtracting the
/// reference latitude keeps small plots accurate and supports concave shapes.
double areaSquareMeters(List<Coordinates> points) {
  if (points.length < 3) return 0;
  final origin = math.sin(points.first.latitude * _rad);
  var sum = 0.0;
  var a = points.last;
  for (final b in points) {
    sum +=
        (b.longitude - a.longitude) *
        _rad *
        ((math.sin(a.latitude * _rad) - origin) +
            (math.sin(b.latitude * _rad) - origin));
    a = b;
  }
  return sum.abs() * _radius * _radius / 2;
}

String _number(double value) {
  if (value > 0 && value < 0.01) return '<0.01';
  if (value >= 100) return value.round().toString();
  return value
      .toStringAsFixed(value >= 10 ? 1 : 2)
      .replaceFirst(RegExp(r'\.?0+$'), '');
}

String distanceLabel(double meters) {
  final ft = meters / _foot;
  final imperial = ft >= 5280
      ? '${_number(ft / 5280)} mi'
      : '${_number(ft)} ft';
  final metric = meters >= 1000
      ? '${_number(meters / 1000)} km'
      : '${_number(meters)} m';
  return '$imperial · $metric';
}

String measure(SectionKind kind, List<Coordinates> points) {
  if (kind == SectionKind.row) {
    return 'Length ≈ ${distanceLabel(rowMeters(points))}';
  }
  final m = areaSquareMeters(points);
  return 'Area ≈ ${_number(m / (_foot * _foot))} ft² · ${_number(m)} m²${m >= _acre / 100 ? " · ${_number(m / _acre)} ac" : ""}';
}

String? draftMeasurement(SectionKind kind, List<Coordinates> points) {
  if (points.length < (kind == SectionKind.row ? 2 : 3)) return null;
  try {
    validateGeometry(kind, points);
    return measure(kind, points);
  } on ArgumentError {
    return 'Adjust vertices to measure';
  }
}

extension SectionMeasurement on OrchardSection {
  String get measurement => measure(kind, vertices);
}

// Google Maps uses a 256 logical pixel Mercator tile at zoom zero.
double mapMetersPerPixel(double latitude, double zoom) =>
    2 *
    math.pi *
    6378137 *
    math.cos(latitude.clamp(-85.051129, 85.051129) * _rad) /
    (256 * math.pow(2, zoom));

double sketchMetersPerPixel(
  double latitude,
  double longitudeSpan,
  double width,
) => _radius * math.cos(latitude * _rad) * longitudeSpan * _rad / width;

({double width, String label}) scaleBar(double metersPerPixel) {
  final limit = metersPerPixel * 112;
  final unit = limit >= 1609.344 ? 1609.344 : _foot;
  final base =
      math.pow(10, (math.log(limit / unit) / math.ln10).floor()).toDouble() *
      unit;
  final length =
      base *
      (limit >= 5 * base
          ? 5
          : limit >= 2 * base
          ? 2
          : 1);
  return (width: length / metersPerPixel, label: distanceLabel(length));
}
