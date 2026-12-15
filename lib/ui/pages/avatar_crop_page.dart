import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:prism_ui/prism_ui.dart';

import '../widgets/common.dart';
import '../widgets/profile_header.dart' show ZeroAppBar;

/// 头像取景框：相册选完图先在这里调，双指缩放 / 拖动定位，取景框是正方形。
///
/// 与 TiebaLite 的 uCrop 一致：不是让用户随便裁，而是固定一个正方形取景区，
/// 图片在框内自由缩放平移，确认后按取景区输出 1080×1080 交给上传。
class AvatarCropPage extends StatefulWidget {
  const AvatarCropPage({super.key, required this.source});

  final File source;

  /// 输出边长：贴吧列表与个人页展示的就是这张，1080 足够在 3x 屏上清晰。
  static const int outputSide = 1080;

  @override
  State<AvatarCropPage> createState() => _AvatarCropPageState();
}

class _AvatarCropPageState extends State<AvatarCropPage> {
  static const _minZoom = 1.0;
  static const _maxZoom = 4.0;

  ui.Image? _image;
  bool _loading = true;
  bool _busy = false;
  double _zoom = 1;
  Offset _offset = Offset.zero;

  double _startZoom = 1;
  Offset _startOffset = Offset.zero;
  Offset _startFocal = Offset.zero;
  Size _viewport = Size.zero;

  @override
  void initState() {
    super.initState();
    unawaited(_decode());
  }

  @override
  void dispose() {
    _image?.dispose();
    super.dispose();
  }

  Future<void> _decode() async {
    ui.Codec? codec;
    try {
      final bytes = await widget.source.readAsBytes();
      final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      codec = await ui.instantiateImageCodecWithSize(
        buffer,
        getTargetSize: (int width, int height) => width >= height
            ? const ui.TargetImageSize(width: 2048)
            : const ui.TargetImageSize(height: 2048),
      );
      final frame = await codec.getNextFrame();
      if (!mounted) {
        frame.image.dispose();
        return;
      }
      setState(() {
        _image = frame.image;
        _loading = false;
      });
    } on Object {
      if (mounted) setState(() => _loading = false);
    } finally {
      codec?.dispose();
    }
  }

  /// 取景区：截图区里居中、比短边略小的正方形。
  Rect _frameOf(Size viewport) {
    final side = math.max(0.0, math.min(viewport.width, viewport.height) - 48);
    return Rect.fromCenter(
      center: viewport.center(Offset.zero),
      width: side,
      height: side,
    );
  }

  /// 图片铺满取景区所需的基础缩放（TiebaLite 的取景框也是先铺满再让用户微调）。
  double _baseScaleOf(Size viewport) {
    final image = _image;
    if (image == null) return 1;
    final side = _frameOf(viewport).width;
    if (side <= 0 || image.width <= 0 || image.height <= 0) return 1;
    return math.max(side / image.width, side / image.height);
  }

  Rect _imageRectOf(Size viewport) {
    final image = _image;
    if (image == null) return Rect.zero;
    final scale = _baseScaleOf(viewport) * _zoom;
    return Rect.fromCenter(
      center: viewport.center(Offset.zero) + _offset,
      width: image.width * scale,
      height: image.height * scale,
    );
  }

  /// 约束平移：任何时候图片都要盖住取景区，不能露出黑边。
  Offset _clampOffset(Offset offset, Size viewport) {
    final image = _image;
    if (image == null) return Offset.zero;
    final frame = _frameOf(viewport);
    final scale = _baseScaleOf(viewport) * _zoom;
    final width = image.width * scale;
    final height = image.height * scale;
    final center = viewport.center(Offset.zero) + offset;
    var dx = offset.dx;
    var dy = offset.dy;
    final left = center.dx - width / 2;
    final right = center.dx + width / 2;
    final top = center.dy - height / 2;
    final bottom = center.dy + height / 2;
    if (left > frame.left) dx -= left - frame.left;
    if (right < frame.right) dx += frame.right - right;
    if (top > frame.top) dy -= top - frame.top;
    if (bottom < frame.bottom) dy += frame.bottom - bottom;
    return Offset(dx, dy);
  }

  void _handleScaleStart(ScaleStartDetails details) {
    _startZoom = _zoom;
    _startOffset = _offset;
    _startFocal = details.localFocalPoint;
  }

  void _handleScaleUpdate(ScaleUpdateDetails details) {
    final viewport = _viewport;
    if (viewport.isEmpty) return;
    final nextZoom = (_startZoom * details.scale).clamp(_minZoom, _maxZoom);
    final moved = _startOffset + (details.localFocalPoint - _startFocal);
    setState(() {
      _zoom = nextZoom;
      _offset = _clampOffset(moved, viewport);
    });
  }

  Future<void> _confirm() async {
    final image = _image;
    final viewport = _viewport;
    if (image == null || viewport.isEmpty || _busy) return;
    setState(() => _busy = true);
    try {
      final data = await encodeCroppedAvatar(
        image: image,
        frame: _frameOf(viewport),
        imageRect: _imageRectOf(viewport),
      );
      if (data == null) throw StateError('头像编码失败');
      final dir = await getTemporaryDirectory();
      final file = File(
        p.join(
          dir.path,
          'tieba_avatar_${DateTime.now().microsecondsSinceEpoch}.png',
        ),
      );
      await file.writeAsBytes(data, flush: true);
      if (!mounted) return;
      Navigator.of(context).pop(file);
    } on Object {
      if (!mounted) return;
      setState(() => _busy = false);
      showFrostedToast(context, '取景失败，换一张图试试', level: BannerLevel.error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      // 取景界面是深色底，状态栏图标要跟着转成浅色，否则时间和电量看不见。
      value: SystemUiOverlayStyle.light.copyWith(
        statusBarColor: const Color(0x00000000),
      ),
      child: PrismScaffold(
        bar: const ZeroAppBar(),
        backgroundColor: const Color(0xFF0D0E12),
        body: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(6, 6, 6, 4),
                child: Row(
                  children: [
                    _TextAction(
                      label: '取消',
                      onPressed: _busy
                          ? null
                          : () => Navigator.of(context).maybePop(),
                    ),
                    const Spacer(),
                    Text(
                      '更换头像',
                      style: AppTextStyle.headline
                          .of(context)
                          .copyWith(color: const Color(0xFFFFFFFF)),
                    ),
                    const Spacer(),
                    _TextAction(
                      label: _busy ? '处理中' : '完成',
                      emphasized: true,
                      onPressed: _busy || _loading ? null : _confirm,
                    ),
                  ],
                ),
              ),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    _viewport = constraints.biggest;
                    if (_image != null) {
                      // 视口尺寸变化（旋转、分屏）时把旧偏移重新夹一次，避免露边。
                      _offset = _clampOffset(_offset, _viewport);
                    }
                    return GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onScaleStart: _handleScaleStart,
                      onScaleUpdate: _handleScaleUpdate,
                      child: _loading
                          ? const Center(
                              child: ActivityIndicator(
                                size: 26,
                                color: Color(0xFFFFFFFF),
                              ),
                            )
                          : _image == null
                          ? Center(
                              child: Text(
                                '这张图打不开，换一张试试',
                                style: AppTextStyle.subheadline
                                    .of(context)
                                    .copyWith(color: scheme.onSurfaceVariant),
                              ),
                            )
                          : CustomPaint(
                              painter: _CropPainter(
                                image: _image!,
                                frame: _frameOf(_viewport),
                                imageRect: _imageRectOf(_viewport),
                              ),
                              size: Size.infinite,
                            ),
                    );
                  },
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 8, 24, 18),
                child: Text(
                  '双指缩放、拖动调整取景，方框内的部分会作为头像',
                  textAlign: TextAlign.center,
                  style: AppTextStyle.footnote
                      .of(context)
                      .copyWith(
                        color: const Color(0xFFFFFFFF).withValues(alpha: 0.62),
                      ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TextAction extends StatelessWidget {
  const _TextAction({
    required this.label,
    required this.onPressed,
    this.emphasized = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool emphasized;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    final color = emphasized
        ? (enabled
              ? context.colorScheme.primary
              : context.colorScheme.primary.withValues(alpha: 0.4))
        : const Color(0xFFFFFFFF).withValues(alpha: enabled ? 0.88 : 0.35);
    return PressSurface(
      fill: const Color(0x00000000),
      shape: AppShape.sm,
      onPressed: onPressed,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Text(
          label,
          style: AppTextStyle.body
              .of(context)
              .copyWith(
                color: color,
                fontWeight: emphasized ? FontWeight.w600 : FontWeight.w400,
              ),
        ),
      ),
    );
  }
}

/// 画取景界面：压暗的底 + 铺满取景区的图片 + 方框外的遮罩与四角标记。
/// 取景区在图片坐标里的位置：图片按 [imageRect] 铺在屏幕上，只有 [frame]
/// 那一块会被输出，按显示比例换回原图坐标再夹进图片范围。
Rect avatarCropSourceRect({
  required Size imageSize,
  required Rect frame,
  required Rect imageRect,
}) {
  final scale = imageSize.width <= 0 ? 0.0 : imageRect.width / imageSize.width;
  if (scale <= 0) return Rect.zero;
  return Rect.fromLTWH(
    (frame.left - imageRect.left) / scale,
    (frame.top - imageRect.top) / scale,
    frame.width / scale,
    frame.height / scale,
  ).intersect(Offset.zero & imageSize);
}

/// 把取景区裁出来并编码成 PNG（纯计算，不碰文件系统，测试可直接验尺寸）。
Future<Uint8List?> encodeCroppedAvatar({
  required ui.Image image,
  required Rect frame,
  required Rect imageRect,
}) async {
  final source = avatarCropSourceRect(
    imageSize: Size(image.width.toDouble(), image.height.toDouble()),
    frame: frame,
    imageRect: imageRect,
  );
  if (source.isEmpty) return null;
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawImageRect(
    image,
    source,
    const Rect.fromLTWH(
      0,
      0,
      AvatarCropPage.outputSide * 1.0,
      AvatarCropPage.outputSide * 1.0,
    ),
    Paint()..filterQuality = FilterQuality.high,
  );
  final picture = recorder.endRecording();
  ui.Image? cropped;
  try {
    cropped = await picture.toImage(
      AvatarCropPage.outputSide,
      AvatarCropPage.outputSide,
    );
    final data = await cropped.toByteData(format: ui.ImageByteFormat.png);
    return data?.buffer.asUint8List();
  } finally {
    cropped?.dispose();
    picture.dispose();
  }
}

class _CropPainter extends CustomPainter {
  const _CropPainter({
    required this.image,
    required this.frame,
    required this.imageRect,
  });

  final ui.Image image;
  final Rect frame;
  final Rect imageRect;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    // 图片只在取景区里可见，方框外先压一层暗色。
    canvas
      ..save()
      ..clipRect(frame)
      ..drawImageRect(
        image,
        Offset.zero & Size(image.width.toDouble(), image.height.toDouble()),
        imageRect,
        Paint()..filterQuality = FilterQuality.medium,
      )
      ..restore();

    final outside = Path()
      ..addRect(Offset.zero & size)
      ..addRRect(RRect.fromRectAndRadius(frame, const Radius.circular(20)))
      ..fillType = PathFillType.evenOdd;
    canvas.drawPath(outside, Paint()..color = const Color(0xFF0D0E12));

    // 描边、角标都先描一层淡黑再压白色：取景图很亮时白线才不会糊进图片里。
    final shape = RRect.fromRectAndRadius(frame, const Radius.circular(20));
    canvas
      ..drawRRect(
        shape,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3.4
          ..color = const Color(0xFF000000).withValues(alpha: 0.26),
      )
      ..drawRRect(
        shape,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4
          ..color = const Color(0xFFFFFFFF).withValues(alpha: 0.92),
      );

    // 四角加粗标记：压在方框边线上，从圆角切点往内延伸，读起来是同一个框。
    const arm = 22.0;
    const radius = 20.0;
    final under = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5.0
      ..strokeCap = StrokeCap.round
      ..color = const Color(0xFF000000).withValues(alpha: 0.26);
    final tick = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.8
      ..strokeCap = StrokeCap.round
      ..color = const Color(0xFFFFFFFF);

    void cornerMark(Offset corner, double dx, double dy) {
      final horizontal = [
        corner + Offset(dx * radius, 0),
        corner + Offset(dx * (radius + arm), 0),
      ];
      final vertical = [
        corner + Offset(0, dy * radius),
        corner + Offset(0, dy * (radius + arm)),
      ];
      canvas
        ..drawLine(horizontal[0], horizontal[1], under)
        ..drawLine(vertical[0], vertical[1], under)
        ..drawLine(horizontal[0], horizontal[1], tick)
        ..drawLine(vertical[0], vertical[1], tick);
    }

    cornerMark(frame.topLeft, 1, 1);
    cornerMark(frame.topRight, -1, 1);
    cornerMark(frame.bottomLeft, 1, -1);
    cornerMark(frame.bottomRight, -1, -1);
  }

  @override
  bool shouldRepaint(covariant _CropPainter oldDelegate) =>
      !identical(oldDelegate.image, image) ||
      oldDelegate.frame != frame ||
      oldDelegate.imageRect != imageRect;
}
