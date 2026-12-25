import 'package:flutter/material.dart';

import '../domain/map_measurements.dart';

class MapScale extends StatelessWidget {
  const MapScale(this.metersPerPixel, {super.key});
  final double metersPerPixel;
  @override
  Widget build(BuildContext context) {
    if (!metersPerPixel.isFinite || metersPerPixel <= 0) {
      return const SizedBox.shrink();
    }
    final bar = scaleBar(metersPerPixel);
    const edge = BorderSide(width: 2, color: Colors.white);
    return IgnorePointer(
      child: Semantics(
        label: 'Approximate map scale',
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: const Color(0xdd17241f),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  bar.label,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: Colors.white,
                  ),
                ),
                Container(
                  height: 6,
                  width: bar.width,
                  decoration: const BoxDecoration(
                    border: Border(bottom: edge, left: edge, right: edge),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
