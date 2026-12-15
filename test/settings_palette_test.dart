import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tieba_frosted/ui/routes.dart';
import 'package:tieba_frosted/ui/theme.dart';

import 'support/app_boot.dart';

Future<FrostedSettings> bootSettings([
  Map<String, Object> prefs = const {},
]) async {
  SharedPreferences.setMockInitialValues(prefs);
  final sp = await SharedPreferences.getInstance();
  return FrostedSettings(sp);
}

/// 调色页上的十六进制框就是草稿色的唯一展示，读它比对草稿。
String hexOnPage(WidgetTester tester) => tester
    .widget<TextField>(find.byKey(const ValueKey('palette-hex-field')))
    .controller!
    .text;

/// 从主壳进「外观 → 自定义调色盘」。
Future<void> openPalette(WidgetTester tester) async {
  openSettingsTheme(tester.element(find.text('首页')));
  await tester.pumpAndSettle();
  await tester.tap(find.text('自定义调色盘'));
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('调色盘存储', () {
    test('去重、补 alpha、丢掉哨兵值', () async {
      final settings = await bootSettings();
      expect(settings.accentPalette, isEmpty);

      expect(await settings.addAccentPaletteColor(0xFF30D158), isTrue);
      expect(
        await settings.addAccentPaletteColor(0x30D158),
        isFalse,
        reason: '不带 alpha 的同一个颜色也算重复',
      );
      expect(settings.accentPalette, [0xFF30D158]);

      // 新收藏的排最前，回头最容易点到。
      expect(await settings.addAccentPaletteColor(0xFF4E9EF5), isTrue);
      expect(settings.accentPalette, [0xFF4E9EF5, 0xFF30D158]);

      await settings.setAccentPalette([0, -1, 0xFF4E9EF5]);
      expect(settings.accentPalette, [0xFF4E9EF5], reason: 'Monet / 色相循环不是颜色');
    });

    test('封顶 12 色，满员后最早的那个被挤掉', () async {
      final settings = await bootSettings();
      for (var i = 1; i <= 13; i++) {
        await settings.addAccentPaletteColor(0xFF000000 | i);
      }
      expect(settings.accentPalette.length, maxAccentPaletteColors);
      expect(settings.accentPalette.first, 0xFF000000 | 13);
      expect(settings.accentPalette.contains(0xFF000000 | 1), isFalse);
    });

    test('收藏落盘，冷启动读得回来', () async {
      final settings = await bootSettings();
      await settings.addAccentPaletteColor(0xFFBF5AF2);
      await settings.addAccentPaletteColor(0xFFFF9F0A);

      final reopened = FrostedSettings(await SharedPreferences.getInstance());
      expect(reopened.accentPalette, [0xFFFF9F0A, 0xFFBF5AF2]);

      await reopened.removeAccentPaletteColor(0xFFFF9F0A);
      expect(reopened.accentPalette, [0xFFBF5AF2]);
      await reopened.clearAccentPalette();
      expect(reopened.accentPalette, isEmpty);
      expect(
        (await SharedPreferences.getInstance()).getStringList('accent_palette'),
        isEmpty,
      );
    });

    test('收藏不会顺手改掉正在用的强调色', () async {
      final settings = await bootSettings({'accent_color': 0xFF30D158});
      await settings.addAccentPaletteColor(0xFFBF5AF2);
      expect(settings.accentColor, 0xFF30D158);
    });
  });

  group('自定义调色盘页', () {
    testWidgets('从外观页进来，草稿色就是当前强调色', (tester) async {
      await bootFrostedApp(tester, prefs: {'accent_color': 0xFF30D158});
      await openPalette(tester);

      expect(find.byKey(const ValueKey('palette-hue-slider')), findsOneWidget);
      expect(hexOnPage(tester), '#30D158');
      expect(find.text('还没有收藏的颜色。调好一个色之后点上面的「收藏到调色盘」，'
          '以后一点就能换回来。'), findsOneWidget);
    });

    testWidgets('拖滑杆改草稿，应用后整套主题换过去', (tester) async {
      final settings = await bootFrostedApp(tester);
      await openPalette(tester);
      expect(hexOnPage(tester), argbToHex(defaultAccent.toARGB32()));

      await tester.drag(
        find.byKey(const ValueKey('palette-saturation-slider')),
        const Offset(-80, 0),
      );
      await tester.pumpAndSettle();
      final draft = hexOnPage(tester);
      expect(draft, isNot(argbToHex(defaultAccent.toARGB32())));
      expect(settings.accentColor, 0, reason: '拖滑杆只改草稿，不碰主题');

      await tester.tap(find.byKey(const ValueKey('palette-apply-button')));
      await tester.pumpAndSettle();
      expect(settings.accentColor, parseArgbHex(draft));
      expect(find.text('已应用'), findsOneWidget);

      // 应用之后主题确实换成了这个色。
      expect(
        Theme.of(tester.element(find.text('已应用'))).colorScheme.primary,
        isNot(const Color(0xFF4E9EF5)),
      );
    });

    testWidgets('收藏 / 长按移除 / 清空', (tester) async {
      final settings = await bootFrostedApp(tester);
      await openPalette(tester);
      final draft = parseArgbHex(hexOnPage(tester))!;

      await tester.tap(find.byKey(const ValueKey('palette-save-button')));
      await tester.pumpAndSettle();
      expect(settings.accentPalette, [draft]);
      expect(find.byKey(ValueKey('palette-saved-$draft')), findsOneWidget);
      expect(find.text('已收藏'), findsOneWidget);
      expect(
        (await SharedPreferences.getInstance()).getStringList('accent_palette'),
        ['$draft'],
      );

      await tester.longPress(find.byKey(ValueKey('palette-saved-$draft')));
      await tester.pumpAndSettle();
      expect(settings.accentPalette, isEmpty);
      expect(find.byKey(ValueKey('palette-saved-$draft')), findsNothing);

      // 再收两个色，用页头的「清空收藏」一次清掉。
      await tester.tap(find.byKey(const ValueKey('palette-preset-${0xFFBF5AF2}')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('palette-save-button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('palette-preset-${0xFFFF9F0A}')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('palette-save-button')));
      await tester.pumpAndSettle();
      expect(settings.accentPalette.length, 2);

      await tester.tap(find.text('清空收藏'));
      await tester.pumpAndSettle();
      expect(settings.accentPalette, isEmpty);
    });

    testWidgets('手输十六进制：套用改草稿，非法输入给提示', (tester) async {
      final settings = await bootFrostedApp(tester);
      await openPalette(tester);

      await tester.enterText(
        find.byKey(const ValueKey('palette-hex-field')),
        '30d158',
      );
      await tester.tap(find.text('套用'));
      await tester.pumpAndSettle();
      expect(hexOnPage(tester), '#30D158');
      expect(settings.accentColor, 0, reason: '套用只改草稿');

      await tester.tap(find.byKey(const ValueKey('palette-apply-button')));
      await tester.pumpAndSettle();
      expect(settings.accentColor, 0xFF30D158);

      await tester.enterText(
        find.byKey(const ValueKey('palette-hex-field')),
        '#12345',
      );
      await tester.tap(find.text('套用'));
      await tester.pumpAndSettle();
      expect(find.textContaining('请输入 #RRGGBB'), findsOneWidget);
      expect(settings.accentColor, 0xFF30D158, reason: '非法输入不该动任何东西');
    });

    testWidgets('收藏过的颜色会出现在强调色弹窗里，并能一键跳进调色盘', (tester) async {
      await bootFrostedApp(
        tester,
        prefs: {
          'accent_color': 0xFF30D158,
          'accent_palette': ['${0xFFBF5AF2}'],
        },
      );

      openSettingsTheme(tester.element(find.text('首页')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('主题强调色'));
      await tester.pumpAndSettle();

      expect(find.text('自定义 #BF5AF2'), findsOneWidget);
      expect(find.text('打开自定义调色盘'), findsOneWidget);

      await tester.tap(find.text('打开自定义调色盘'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('palette-hue-slider')), findsOneWidget);
    });

    testWidgets('平板形态（1097×617）上这一页照样铺得开', (tester) async {
      await bootFrostedApp(tester, size: const Size(1097, 617));

      openSettingsTheme(tester.element(find.text('首页')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('自定义调色盘'));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('palette-hue-slider')), findsOneWidget);
      expect(find.byKey(const ValueKey('palette-apply-button')), findsOneWidget);
      expect(tester.takeException(), isNull, reason: '没有溢出或布局异常');
    });
  });
}
