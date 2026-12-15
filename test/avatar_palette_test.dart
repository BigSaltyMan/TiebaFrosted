import 'dart:typed_data';

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tieba_frosted/ui/theme.dart';
import 'package:tieba_frosted/ui/widgets/avatar_palette.dart';
import 'package:tieba_frosted/ui/widgets/me_aura.dart';

/// 生成一张 [width]×[height] 的 RGBA 图，颜色由 [pixel] 决定。
Uint8List _rgba(int width, int height, Color Function(int x, int y) pixel) {
  final bytes = Uint8List(width * height * 4);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final color = pixel(x, y);
      final o = (y * width + x) * 4;
      bytes[o] = (color.r * 255).round();
      bytes[o + 1] = (color.g * 255).round();
      bytes[o + 2] = (color.b * 255).round();
      bytes[o + 3] = (color.a * 255).round();
    }
  }
  return bytes;
}

void main() {
  group('头像主色提取', () {
    test('整片同色时取其本身', () {
      const magenta = Color(0xFFFF00FF);
      final rgba = _rgba(16, 16, (_, _) => magenta);
      final picked = dominantColorFromRgba(rgba, 16, 16);
      expect(picked, isNotNull);
      final hsv = hsvFromArgb(picked!.toARGB32());
      expect(hsv.hue, closeTo(300, 8));
      expect(hsv.saturation, greaterThan(0.6));
    });

    test('灰度头像没有主色，返回 null 交给主题色兜底', () {
      final rgba = _rgba(16, 16, (x, _) {
        final v = x.isEven ? 0.55 : 0.85;
        return Color.from(alpha: 1, red: v, green: v, blue: v);
      });
      expect(dominantColorFromRgba(rgba, 16, 16), isNull);
    });

    test('大片白色背景 + 一小块紫色发色时，选中的是紫色', () {
      const purple = Color(0xFF7B4FD8);
      final rgba = _rgba(16, 16, (x, y) {
        if (x >= 5 && x <= 9 && y >= 4 && y <= 8) return purple;
        return const Color(0xFFFFFFFF);
      });
      final picked = dominantColorFromRgba(rgba, 16, 16);
      expect(picked, isNotNull);
      final hsv = hsvFromArgb(picked!.toARGB32());
      expect(hsv.hue, closeTo(hsvFromArgb(purple.toARGB32()).hue, 6));
    });

    test('全透明像素不参与取色', () {
      final rgba = _rgba(8, 8, (_, _) => const Color(0x00FF00FF));
      expect(dominantColorFromRgba(rgba, 8, 8), isNull);
    });

    test('同色被色相分桶切开时仍能合并出主色', () {
      // 两条相邻的品红/紫，权重各占一半，横跨 270° 与 285° 的分界。
      final rgba = _rgba(16, 16, (x, _) {
        return x.isEven ? const Color(0xFFB0009B) : const Color(0xFF8E12C4);
      });
      final picked = dominantColorFromRgba(rgba, 16, 16);
      expect(picked, isNotNull);
      expect(hsvFromArgb(picked!.toARGB32()).saturation, greaterThan(0.6));
    });

    test('空图或尺寸非法时安全返回 null', () {
      expect(dominantColorFromRgba(Uint8List(0), 0, 0), isNull);
      expect(dominantColorFromRgba(Uint8List(4), -1, 4), isNull);
    });
  });

  group('AvatarPalette', () {
    test('没有取到色时回退到主题强调色', () {
      const fallback = Color(0xFF4E9EF5);
      expect(AvatarPalette.fromSeed(null, fallback: fallback).seed, fallback);
    });

    test('variant 只动色相/彩度/明度，不改变可用性', () {
      const palette = AvatarPalette(Color(0xFF7B4FD8));
      final warm = palette.variant(hueShift: 24, saturation: 0.5, alpha: 0.4);
      expect(warm.a, closeTo(0.4, 0.01));
      final hsv = hsvFromArgb(warm.toARGB32());
      expect(hsv.hue, closeTo(hsvFromArgb(0xFF7B4FD8).hue + 24, 2));
      expect(hsv.saturation, closeTo(0.5, 0.02));
    });
  });

  group('顶部弥散光晕', () {
    test('亮色/暗色各排出五层，强度为 0 时整组透明', () {
      const palette = AvatarPalette(Color(0xFF7B4FD8));
      final light = atmosphereLayers(palette, dark: false);
      final dark = atmosphereLayers(palette, dark: true);
      expect(light, hasLength(5));
      expect(dark, hasLength(5));
      expect(
        atmosphereLayers(
          palette,
          dark: false,
          strength: 0,
        ).every((layer) => layer.color.a == 0),
        isTrue,
      );
    });

    test('左侧是提亮的白、右侧是加深的取色，左右因此有明暗', () {
      const palette = AvatarPalette(Color(0xFF7B4FD8));
      final layers = atmosphereLayers(palette, dark: false);
      final leftLift = layers[3].color;
      final rightDeep = layers[2].color;
      expect(hsvFromArgb(leftLift.toARGB32()).saturation, lessThan(0.1));
      expect(hsvFromArgb(rightDeep.toARGB32()).saturation, greaterThan(0.3));
      expect(rightDeep.a, greaterThan(leftLift.a));
    });

    test('光晕取的是头像色的色相，不是固定紫色', () {
      const warm = AvatarPalette(Color(0xFFE06B2D));
      final layer = atmosphereLayers(warm, dark: false).first;
      final hue = hsvFromArgb(layer.color.toARGB32()).hue;
      expect(hue, closeTo(hsvFromArgb(0xFFE06B2D).hue, 4));
    });
  });
}
