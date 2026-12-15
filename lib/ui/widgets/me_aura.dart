import 'dart:ui' show ImageFilter;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';

import '../../data/settings.dart';
import '../theme.dart';
import 'avatar_palette.dart';

/// 「我的」页顶部的一层弥散光晕：由头像主色派生的多层大半径径向渐变，
/// 从状态栏一路铺到个人资料卡片底部，再向下自然衰减、融回页面底色。
///
/// 只画颜色、不画底色：页面本身仍然是 `SurfaceLevel.page` 的浅灰/深灰，
/// 这样光晕滚走之后，下面的分组卡片落在干净的底色上。
///
/// 它铺满父级给的盒子（页面横向给到整屏、纵向给到资料卡下沿再留一段），
/// 所以光晕的高度天然跟着资料卡走，不需要额外测量。
class MeAura extends StatelessWidget {
  const MeAura({super.key, required this.palette, this.strength = 1});

  /// 光晕的取色来源，通常就是头像主色。
  final AvatarPalette palette;

  /// 整体浓度，1 为设计值；测试或省电模式可以调低。
  final double strength;

  /// 光晕在资料卡下方继续衰减的余量：卡片下沿再往下这么多，颜色收干净。
  static const double tailExtent = 108;

  @override
  Widget build(BuildContext context) {
    final dark = context.scheme.brightness == Brightness.dark;
    final blur = context.select<FrostedSettings, bool>((s) => s.blurEffects);
    final layers = atmosphereLayers(palette, dark: dark, strength: strength);

    Widget band = CustomPaint(
      painter: _AuraPainter(
        layers,
        wash: _horizontalWash(palette, dark: dark, strength: strength),
      ),
      size: Size.infinite,
      isComplex: true,
      willChange: false,
    );
    if (blur) {
      // 一层模糊收掉径向渐变的色阶断层：模糊是静态一层，外面套了
      // RepaintBoundary，只在换色时重算一次，滚动不会逐帧回读背景。
      band = ImageFiltered(
        imageFilter: ImageFilter.blur(
          sigmaX: 22,
          sigmaY: 22,
          tileMode: TileMode.decal,
        ),
        child: band,
      );
    }

    return IgnorePointer(
      child: RepaintBoundary(
        child: ClipRect(
          child: ShaderMask(
            blendMode: BlendMode.dstIn,
            shaderCallback: _decayShader,
            child: band,
          ),
        ),
      ),
    );
  }

  /// 纵向衰减：从屏幕上沿到资料卡下沿保持满浓度，再往下收回页面底色。
  ///
  /// 盒子本身就是「屏幕顶 → 卡片下沿 + 收尾」，所以这里不需要再做出淡入：
  /// 上沿正好压在屏幕边上，切边看不见，状态栏那一片才是效果图里最浓的一段。
  static Shader _decayShader(Rect bounds) => const LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [
      Color(0xFFFFFFFF),
      Color(0xFFFFFFFF),
      Color(0x8CFFFFFF),
      Color(0x00FFFFFF),
    ],
    stops: [0, 0.66, 0.84, 1],
  ).createShader(bounds);
}

/// 一层光晕：归一化圆心 + 相对宽/高的半径 + 颜色。
///
/// 横竖两个半径分开给：顶部光晕是一条横着铺开的带子，用正圆会让它在
/// 纵向早早就衰减掉，卡片背后反而没有颜色。
@immutable
class AuraLayer {
  const AuraLayer({
    required this.x,
    required this.y,
    required this.rx,
    required this.ry,
    required this.color,
  });

  final double x;
  final double y;
  final double rx;
  final double ry;
  final Color color;
}

/// 由头像主色排出的一整套光晕层，亮色/暗色各一组浓度。
///
/// 顺序即叠加顺序：先铺最远最淡的一层底色，再叠接近头像、更浓的一层，
/// 让「取色光晕」在视觉上有上浅下深的纵深，而不是一块均匀的色块。
List<AuraLayer> atmosphereLayers(
  AvatarPalette palette, {
  required bool dark,
  double strength = 1,
}) {
  double a(double base) => (base * strength).clamp(0.0, 1.0);
  final light = const Color(0xFFFFFFFF);
  final lift = dark ? const Color(0xFFE9E4FF) : light;
  return [
    // 底层主光：整条横向铺开的取色，只做「底」，浓度交给后面几层叠。
    AuraLayer(
      x: 0.46,
      y: 0.16,
      rx: 0.95,
      ry: 0.95,
      color: palette.variant(
        saturation: dark ? 0.58 : 0.50,
        value: dark ? 0.90 : 0.97,
        alpha: a(dark ? 0.42 : 0.50),
      ),
    ),
    // 最上沿再压一层：状态栏那一段要比卡片上方更深。
    AuraLayer(
      x: 0.58,
      y: -0.12,
      rx: 0.98,
      ry: 0.36,
      color: palette.variant(
        saturation: dark ? 0.62 : 0.56,
        value: dark ? 0.88 : 0.94,
        alpha: a(dark ? 0.36 : 0.34),
      ),
    ),
    // 右侧加深：色相偏冷、彩度更高，和左边拉开一档。
    AuraLayer(
      x: 1.04,
      y: 0.30,
      rx: 0.62,
      ry: 0.78,
      color: palette.variant(
        hueShift: 22,
        saturation: dark ? 0.62 : 0.54,
        value: dark ? 0.86 : 0.93,
        alpha: a(dark ? 0.46 : 0.52),
      ),
    ),
    // 头像这一侧提亮：同色系里最淡的一段，让左右形成柔和的明暗过渡。
    AuraLayer(
      x: 0.06,
      y: 0.48,
      rx: 0.46,
      ry: 0.72,
      color: lift.withValues(alpha: a(dark ? 0.06 : 0.46)),
    ),
    // 卡片背后的浅色回光：卡片透出来的是这一层，而不是最浓的那一层。
    AuraLayer(
      x: 0.44,
      y: 0.54,
      rx: 0.62,
      ry: 0.50,
      color: lift.withValues(alpha: a(dark ? 0.05 : 0.34)),
    ),
  ];
}

/// 横向 wash 的四个停靠色：左端提亮、右端加深，中间交给透明过渡。
List<Color> _horizontalWash(
  AvatarPalette palette, {
  required bool dark,
  double strength = 1,
}) {
  double a(double base) => (base * strength).clamp(0.0, 1.0);
  const white = Color(0xFFFFFFFF);
  final deep = palette.variant(
    hueShift: 22,
    saturation: dark ? 0.62 : 0.54,
    value: dark ? 0.84 : 0.90,
  );
  return [
    white.withValues(alpha: a(dark ? 0.06 : 0.34)),
    white.withValues(alpha: a(dark ? 0.02 : 0.10)),
    const Color(0x00FFFFFF),
    deep.withValues(alpha: a(dark ? 0.18 : 0.22)),
  ];
}

class _AuraPainter extends CustomPainter {
  const _AuraPainter(this.layers, {required this.wash});

  final List<AuraLayer> layers;

  /// 横向的最后一道 wash：左边提亮、右边加深，把几团径向渐变的左右差别
  /// 压成一条顺滑的过渡，避免中间出现「两团颜色交界」的痕迹。
  final List<Color> wash;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    // 必须裁到自己的盒子里：渐变是按归一化半径铺的，不裁的话绘制范围会
    // 整个溢出到页面其它区域（光晕变成整屏色块）。
    canvas.clipRect(Offset.zero & size);
    for (final layer in layers) {
      final rx = size.width * layer.rx;
      final ry = size.height * layer.ry;
      if (rx <= 0 || ry <= 0) continue;
      final base = layer.color;
      if (base.a <= 0) continue;
      final paint = Paint()
        ..shader = RadialGradient(
          colors: [
            base,
            base.withValues(alpha: base.a * 0.78),
            base.withValues(alpha: base.a * 0.46),
            base.withValues(alpha: base.a * 0.20),
            base.withValues(alpha: 0),
          ],
          stops: const [0, 0.26, 0.52, 0.78, 1],
        ).createShader(const Rect.fromLTRB(-1, -1, 1, 1));
      // 把单位圆按 rx/ry 拉成椭圆，再落到归一化圆心上：横竖衰减各走各的。
      canvas
        ..save()
        ..translate(size.width * layer.x, size.height * layer.y)
        ..scale(rx, ry)
        ..drawCircle(Offset.zero, 1, paint)
        ..restore();
    }
    // 横向 wash 只叠颜色不改形，底部由遮罩统一收口。
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          colors: wash,
          stops: const [0, 0.30, 0.58, 1],
        ).createShader(Offset.zero & size),
    );
  }

  @override
  bool shouldRepaint(covariant _AuraPainter oldDelegate) =>
      !identical(oldDelegate.layers, layers) ||
      !listEquals(oldDelegate.wash, wash);
}
