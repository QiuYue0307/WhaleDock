import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whaledock/theme.dart';

double _lum(Color c) {
  double f(double x) =>
      x <= 0.03928 ? x / 12.92 : math.pow((x + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * f(c.red / 255.0) +
      0.7152 * f(c.green / 255.0) +
      0.0722 * f(c.blue / 255.0);
}

double _ratio(Color a, Color b) {
  final la = _lum(a);
  final lb = _lum(b);
  final hi = math.max(la, lb);
  final lo = math.min(la, lb);
  return (hi + 0.05) / (lo + 0.05);
}

void main() {
  const lightBg = Color(0xFFF5F8FF);
  const darkBg = Color(0xFF0F131A);
  const white = Color(0xFFFFFFFF);

  test('六套强调色在浅色下与底色、白字的对比度达标', () {
    for (final a in whaleAccents) {
      expect(
        _ratio(a.color, lightBg),
        greaterThanOrEqualTo(3.0),
        reason: '${a.id} 对浅底',
      );
      expect(
        _ratio(a.color, white),
        greaterThanOrEqualTo(3.0),
        reason: '${a.id} 白字',
      );
    }
  });

  test('六套强调色在深色下与底色的对比度达标', () {
    for (final a in whaleAccents) {
      expect(
        _ratio(a.dark, darkBg),
        greaterThanOrEqualTo(3.0),
        reason: '${a.id} 对深底',
      );
    }
  });
}
