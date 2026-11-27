import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tieba_frosted/core/emoticons.dart';
import 'package:tieba_frosted/ui/widgets/remote_image.dart';

void main() {
  group('TiebaEmoticons 新版黄豆表情资源与映射', () {
    test('所有内置打包 ID 对应的 PNG 资源文件均存在且非空', () {
      expect(TiebaEmoticons.bundledIds.length, 127);
      for (final id in TiebaEmoticons.bundledIds) {
        final assetPath = TiebaEmoticons.assetPathForId(id);
        expect(assetPath, 'assets/emoticons/$id.png');
        final file = File(assetPath!);
        expect(file.existsSync(), isTrue, reason: '缺失资源文件: $assetPath');
        expect(file.lengthSync(), greaterThan(100));
      }
    });

    test('面板中的全部表情都能解析到新版内置资源', () {
      for (final emo in TiebaEmoticons.all) {
        expect(emo.assetPath, isNotNull, reason: '${emo.name} (${emo.id})');
        expect(File(emo.assetPath!).existsSync(), isTrue);
      }
    });

    test('兼容无编号的 image_emoticon 与两代生气 ID', () {
      expect(
        TiebaEmoticons.assetPathForId('image_emoticon'),
        'assets/emoticons/image_emoticon1.png',
      );
      expect(TiebaEmoticons.nameForId('image_emoticon'), '呵呵');
      expect(TiebaEmoticons.nameForId('image_emoticon31'), '生气');
      expect(TiebaEmoticons.nameForId('image_emoticon61'), '生气');
      expect(
        TiebaEmoticons.assetPathForId('image_emoticon31'),
        'assets/emoticons/image_emoticon31.png',
      );
      expect(
        TiebaEmoticons.assetPathForId('image_emoticon61'),
        'assets/emoticons/image_emoticon61.png',
      );
    });

    test('新一批表情映射准确且未收录 ID 回退远程地址', () {
      expect(TiebaEmoticons.idForName('滑稽'), 'image_emoticon25');
      expect(TiebaEmoticons.idForName('暗中观察'), 'image_emoticon85');
      expect(TiebaEmoticons.idForName('吃瓜'), 'image_emoticon86');
      expect(TiebaEmoticons.idForName('喝酒'), 'image_emoticon87');
      expect(TiebaEmoticons.idForName('噗'), 'image_emoticon89');
      expect(TiebaEmoticons.assetPathForId('image_emoticon999'), isNull);
      expect(
        TiebaEmoticons.urlForId('image_emoticon999'),
        'https://tb2.bdstatic.com/tb/editor/images/client/image_emoticon999.png',
      );
    });

    testWidgets('TiebaEmoticonImage 优先使用本地 AssetImage 渲染新版表情', (
      tester,
    ) async {
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: TiebaEmoticonImage(
            assetPath: TiebaEmoticons.assetPathForId('image_emoticon25'),
            url: TiebaEmoticons.urlForId('image_emoticon25'),
            size: 24,
            fallbackName: '滑稽',
            fallbackStyle: const TextStyle(fontSize: 16),
          ),
        ),
      );
      final img = tester.widget<Image>(find.byType(Image));
      expect(img.image, isA<AssetImage>());
      expect(
        (img.image as AssetImage).assetName,
        'assets/emoticons/image_emoticon25.png',
      );
    });
  });
}
