import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tieba_frosted/ui/pages/avatar_crop_page.dart';

/// 左红右蓝的 400×200 测试图：取景框正好压在中间时，输出应当左红右蓝各一半。
Future<ui.Image> _twoToneImage() async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas
    ..drawRect(
      const Rect.fromLTWH(0, 0, 200, 200),
      Paint()..color = const Color(0xFFFF0000),
    )
    ..drawRect(
      const Rect.fromLTWH(200, 0, 200, 200),
      Paint()..color = const Color(0xFF0000FF),
    );
  final picture = recorder.endRecording();
  final image = await picture.toImage(400, 200);
  picture.dispose();
  return image;
}

Future<ui.Image> _decode(List<int> bytes) async {
  final codec = await ui.instantiateImageCodec(Uint8List.fromList(bytes));
  final frame = await codec.getNextFrame();
  codec.dispose();
  return frame.image;
}

Color _pixelAt(ByteData data, ui.Image image, int x, int y) {
  final offset = (y * image.width + x) * 4;
  return Color.fromARGB(
    data.getUint8(offset + 3),
    data.getUint8(offset),
    data.getUint8(offset + 1),
    data.getUint8(offset + 2),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('取景框换回原图坐标：盖满时取中间的正方形', () {
    final source = avatarCropSourceRect(
      imageSize: const Size(400, 200),
      // 200×200 的取景框，图片按 1:1 盖满并居中
      frame: const Rect.fromLTWH(0, 0, 200, 200),
      imageRect: const Rect.fromLTWH(-100, 0, 400, 200),
    );
    expect(source, const Rect.fromLTWH(100, 0, 200, 200));
  });

  test('放大后取景框变小，原图坐标跟着收窄', () {
    final source = avatarCropSourceRect(
      imageSize: const Size(400, 200),
      frame: const Rect.fromLTWH(0, 0, 200, 200),
      // 放大到 2 倍：显示 800×400，仍以取景框中心为准
      imageRect: const Rect.fromLTWH(-300, -100, 800, 400),
    );
    expect(source.width, closeTo(100, 0.01));
    expect(source.height, closeTo(100, 0.01));
    expect(source.center.dx, closeTo(200, 0.01));
    expect(source.center.dy, closeTo(100, 0.01));
  });

  test('取景框越界时裁到图片范围内，不会读出黑边', () {
    final source = avatarCropSourceRect(
      imageSize: const Size(400, 200),
      frame: const Rect.fromLTWH(0, 0, 400, 400),
      imageRect: const Rect.fromLTWH(0, 0, 400, 200),
    );
    expect(source, const Rect.fromLTWH(0, 0, 400, 200));
  });

  test('输出固定 1080×1080，内容与取景框一致', () async {
    final image = await _twoToneImage();
    addTearDown(image.dispose);
    final bytes = await encodeCroppedAvatar(
      image: image,
      frame: const Rect.fromLTWH(0, 0, 200, 200),
      imageRect: const Rect.fromLTWH(-100, 0, 400, 200),
    );
    expect(bytes, isNotNull);

    final cropped = await _decode(bytes!);
    addTearDown(cropped.dispose);
    expect(cropped.width, AvatarCropPage.outputSide);
    expect(cropped.height, AvatarCropPage.outputSide);

    final data = (await cropped.toByteData(
      format: ui.ImageByteFormat.rawRgba,
    ))!;
    // 原图正中是红蓝交界，输出的中线两侧应当是红与蓝。
    final left = _pixelAt(data, cropped, 80, 540);
    final right = _pixelAt(data, cropped, 1000, 540);
    expect(left.r, greaterThan(0.7));
    expect(left.b, lessThan(0.3));
    expect(right.b, greaterThan(0.7));
    expect(right.r, lessThan(0.3));
  });
}
