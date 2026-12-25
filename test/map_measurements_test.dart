import 'package:flutter_test/flutter_test.dart';
import 'package:orchard_atlas/domain/landscape.dart';
import 'package:orchard_atlas/domain/models.dart';
import 'package:orchard_atlas/domain/map_measurements.dart';

void main() {
  final a = Coordinates(0, 0),
      b = Coordinates(0, .001),
      c = Coordinates(.001, .001),
      d = Coordinates(.001, 0);
  test('A bent row includes both legs and no closing edge', () {
    expect(rowMeters([a, b, c]), closeTo(222.39, .01));
    expect(distanceLabel(30.48), '100 ft · 30.5 m');
    expect(draftMeasurement(SectionKind.row, [a]), isNull);
  });
  test('Closed area supports concavity, reverse order and latitude', () {
    final rectangle = [a, b, c, d];
    final cutout = [a, b, Coordinates(.0005, .0005), c, d];
    final area = areaSquareMeters(rectangle);
    expect(area, closeTo(12364.35, .1));
    expect(areaSquareMeters(cutout), closeTo(.75 * area, .01));
    expect(
      areaSquareMeters(cutout.reversed.toList()),
      closeTo(.75 * area, .01),
    );
    expect(
      areaSquareMeters([
        for (final p in rectangle) Coordinates(60 + p.latitude, p.longitude),
      ]),
      closeTo(area * .5, .2),
    );
    expect(measure(SectionKind.area, rectangle), contains('3.06 ac'));
    expect(draftMeasurement(SectionKind.area, [a, b]), isNull);
    expect(
      draftMeasurement(SectionKind.area, [a, c, b, d]),
      contains('Adjust'),
    );
  });
  test('Scale follows camera latitude and fractional zoom', () {
    final equator = mapMetersPerPixel(0, 19.5);
    expect(mapMetersPerPixel(60, 19.5), closeTo(equator / 2, 1e-8));
    expect(mapMetersPerPixel(0, 20.5), closeTo(equator / 2, 1e-8));
    expect(scaleBar(.3048).width, closeTo(100, .01));
    expect(sketchMetersPerPixel(0, .001, 100), closeTo(1.11195, .001));
  });
}
