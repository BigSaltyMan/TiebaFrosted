import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import '../../data/image_cache.dart';
import '../theme.dart';
import 'remote_image.dart';

/// 头像取样解码宽度：32px 足够分辨头发/服装的主色调，解码与逐像素扫描
/// 都只有一千次量级，页面上取一次色不会影响滚动。
const int avatarSampleWidth = 32;

/// 色相分桶数：24 桶即每桶 15°，正好卡在「同一个主色被边界劈成两半」的粒度上，
/// 取到最重的桶后再与左右邻桶合并，主色不会因为色相刚好压在分界上而变淡。
const int _hueBins = 24;

/// 从 RGBA 像素里挑出头像主色调。
///
/// 判定规则：
/// - 丢弃透明像素（表情包头像常带透明边）；
/// - 丢弃近灰、近黑、近白（`saturation < 0.14` 或 `value` 两端）——白衣服、
///   高光、描边线都不是「主色」；
/// - 以 `饱和度² × 明度` 加权：彩度越高越可能是发色/主题色，肤色与浅色背景
///   权重天然被压下去；
/// - 按 15° 色相分桶累加，取最重的桶并与左右邻桶合并后做加权平均。
///
/// 整张图都是灰度时返回 `null`，由调用方回退到主题强调色。
Color? dominantColorFromRgba(Uint8List rgba, int width, int height) {
  if (width <= 0 || height <= 0) return null;
  final pixels = math.min(width * height, rgba.length ~/ 4);
  if (pixels <= 0) return null;

  final weights = Float64List(_hueBins);
  final reds = Float64List(_hueBins);
  final greens = Float64List(_hueBins);
  final blues = Float64List(_hueBins);
  var total = 0.0;

  for (var i = 0; i < pixels; i++) {
    final o = i * 4;
    if (rgba[o + 3] < 128) continue;
    final r = rgba[o];
    final g = rgba[o + 1];
    final b = rgba[o + 2];
    final hsv = hsvFromArgb(0xFF000000 | (r << 16) | (g << 8) | b);
    if (hsv.saturation < 0.14) continue;
    // 亮但几乎没彩度的像素（白衣服、浅色光斑）不算主色；
    // 高彩度的高亮像素（纯洋红 v=1）仍然是主色，不能一刀切按明度砍掉。
    if (hsv.value < 0.12) continue;
    if (hsv.value > 0.94 && hsv.saturation < 0.30) continue;
    final weight = hsv.saturation * hsv.saturation * hsv.value;
    if (weight <= 0) continue;
    final bin = hsv.hue ~/ (360 ~/ _hueBins) % _hueBins;
    weights[bin] += weight;
    reds[bin] += r * weight;
    greens[bin] += g * weight;
    blues[bin] += b * weight;
    total += weight;
  }
  // 全是灰/黑的头像：权重加起来几乎为零，直接交给主题色兜底。
  if (total < 1e-4) return null;

  var best = 0;
  for (var i = 1; i < _hueBins; i++) {
    if (weights[i] > weights[best]) best = i;
  }

  var merged = 0.0;
  var r = 0.0;
  var g = 0.0;
  var b = 0.0;
  for (final offset in const [-1, 0, 1]) {
    final index = (best + offset + _hueBins) % _hueBins;
    merged += weights[index];
    r += reds[index];
    g += greens[index];
    b += blues[index];
  }
  if (merged <= 0) return null;

  final color = Color.fromARGB(
    255,
    (r / merged).round().clamp(0, 255),
    (g / merged).round().clamp(0, 255),
    (b / merged).round().clamp(0, 255),
  );
  // 邻桶合并后再验一次彩度：整图偏灰时这个均值会被拉回灰，认得出来就认输。
  return hsvFromArgb(color.toARGB32()).saturation < 0.12 ? null : color;
}

/// 头像主色以及由它派生的变体，供弥散光晕、玻璃底色与头像柔光复用。
@immutable
class AvatarPalette {
  const AvatarPalette(this.seed);

  /// 头像里挑出来的主色（已保证有足够的彩度）；没有取到色时用主题强调色。
  final Color seed;

  static AvatarPalette fromSeed(Color? seed, {required Color fallback}) =>
      AvatarPalette(seed ?? fallback);

  /// 在主色上做一次色相/彩度/明度微调，得到光晕的一层或玻璃的一档底色。
  Color variant({
    double hueShift = 0,
    double? saturation,
    double? value,
    double alpha = 1,
  }) {
    final hsv = hsvFromArgb(seed.toARGB32());
    final color = Color(
      argbFromHsv(
        hsv.hue + hueShift,
        (saturation ?? hsv.saturation).clamp(0.0, 1.0),
        (value ?? hsv.value).clamp(0.0, 1.0),
      ),
    );
    return alpha >= 1 ? color : color.withValues(alpha: alpha);
  }

  @override
  bool operator ==(Object other) =>
      other is AvatarPalette && other.seed == seed;

  @override
  int get hashCode => seed.hashCode;
}

/// 头像取色的进程内 LRU：同一张头像只解码、只扫一遍，并在并发的取色请求之间合并。
class AvatarPaletteCache {
  AvatarPaletteCache({this.maxEntries = 32});

  static final AvatarPaletteCache instance = AvatarPaletteCache();

  final int maxEntries;
  final LinkedHashMap<String, Color> _colors = LinkedHashMap<String, Color>();
  final Map<String, Future<Color?>> _inFlight = {};

  /// 已经取到的颜色（命中时刷新 LRU 位置），用于首帧直接铺色、不闪一下主题色。
  Color? peek(String rawUrl) {
    final url = tiebaAvatarUrl(rawUrl);
    if (url.isEmpty) return null;
    final hit = _colors.remove(url);
    if (hit != null) _colors[url] = hit;
    return hit;
  }

  /// 取头像主色；取不到（网络失败、灰度头像、解码失败）时返回 `null`。
  Future<Color?> colorFor(String rawUrl) {
    final url = tiebaAvatarUrl(rawUrl);
    if (url.isEmpty) return Future<Color?>.value();
    final hit = peek(url);
    if (hit != null) return SynchronousFuture<Color?>(hit);
    final running = _inFlight[url];
    if (running != null) return running;

    final future = _extract(url).then<Color?>((color) {
      if (color != null) _put(url, color);
      return color;
    });
    _inFlight[url] = future;
    future.whenComplete(() {
      if (identical(_inFlight[url], future)) _inFlight.remove(url);
    });
    return future;
  }

  void _put(String url, Color color) {
    _colors.remove(url);
    _colors[url] = color;
    while (_colors.length > maxEntries) {
      _colors.remove(_colors.keys.first);
    }
  }

  /// 测试用：直接写入一条取色结果，免得测试真的去下载并解码一张头像。
  @visibleForTesting
  void debugSeed(String rawUrl, Color color) =>
      _put(tiebaAvatarUrl(rawUrl), color);

  /// 清空缓存（换账号、清图片缓存后重新取色）。
  void clear() {
    _colors.clear();
    _inFlight.clear();
  }

  Future<Color?> _extract(String url) async {
    try {
      final bytes = await TiebaImageCache.instance.getBytes(url);
      if (bytes.isEmpty) return null;
      final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      // 解码器接管 buffer 的所有权，这里不能再 dispose。
      final codec = await ui.instantiateImageCodecWithSize(
        buffer,
        getTargetSize: (int _, int _) =>
            const ui.TargetImageSize(width: avatarSampleWidth),
      );
      try {
        final frame = await codec.getNextFrame();
        final image = frame.image;
        try {
          final data = await image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          );
          if (data == null) return null;
          return dominantColorFromRgba(
            data.buffer.asUint8List(),
            image.width,
            image.height,
          );
        } finally {
          image.dispose();
        }
      } finally {
        codec.dispose();
      }
    } on Object {
      // 头像下不来就当没取到色，页面退回主题色，不打断渲染。
      return null;
    }
  }
}
