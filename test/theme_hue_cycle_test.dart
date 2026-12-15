import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:tieba_frosted/ui/hue_cycle.dart';
import 'package:tieba_frosted/ui/routes.dart';
import 'package:tieba_frosted/ui/scroll_activity.dart';
import 'package:tieba_frosted/ui/theme.dart';

import 'support/app_boot.dart';

void main() {
  setUp(() {
    systemMonetLightSeed = null;
    systemMonetDarkSeed = null;
  });

  group('色相循环取色', () {
    final base = DateTime(2026, 12, 12, 12, 0, 0);

    test('按 600ms 一格量化，跨过 36 秒回到同一格', () {
      final step = hueCycleStepAt(base);
      expect(
        hueCycleStepAt(base.add(const Duration(milliseconds: 599))),
        step,
        reason: '同一拍里取色必须稳定，否则每一帧都会换一次主题',
      );
      expect(
        hueCycleStepAt(base.add(const Duration(milliseconds: 600))),
        (step + 1) % hueCycleSteps,
      );
      expect(
        hueCycleStepAt(base.add(const Duration(milliseconds: hueCyclePeriodMs))),
        step,
      );
    });

    test('一格 6°，一圈 60 格且每格颜色都不一样', () {
      expect(hueCycleSteps, 60);
      expect(hueCyclePeriodMs, hueCycleSteps * hueCycleStepMs);
      final light = {
        for (var i = 0; i < hueCycleSteps; i++) hueCycleArgb(i, dark: false),
      };
      expect(light.length, hueCycleSteps);
      expect(hueCycleArgb(hueCycleSteps, dark: false), hueCycleArgb(0, dark: false));
    });

    test('取出来的都是不透明色，深浅色两套不同', () {
      for (var i = 0; i < hueCycleSteps; i++) {
        final argb = hueCycleArgb(i, dark: false);
        expect(argb & 0xFF000000, 0xFF000000);
        expect(hueCycleArgb(i, dark: true), isNot(argb));
      }
    });

    test('accentArgbAt 遇到色相循环就换算成当前那一格', () {
      final now = base.add(const Duration(milliseconds: 1250));
      expect(
        accentArgbAt(accentHueCycle, dark: false, now: now),
        hueCycleArgb(hueCycleStepAt(now), dark: false),
      );
      expect(
        accentArgbAt(accentHueCycle, dark: true, now: now),
        hueCycleArgb(hueCycleStepAt(now), dark: true),
      );
    });

    test('显式颜色原样返回，Monet 取不到时退回贴吧蓝', () {
      expect(accentArgbAt(0xFF30D158, dark: false), 0xFF30D158);
      expect(accentArgbAt(0x0030D158, dark: false), 0xFF30D158, reason: '补齐 alpha');
      expect(accentArgbAt(0, dark: false), defaultAccent.toARGB32());
      systemMonetDarkSeed = const Color(0xFFD0BCFF);
      expect(accentArgbAt(0, dark: true), 0xFFD0BCFF);
    });
  });

  group('颜色文本', () {
    test('hex 输出固定 6 位大写并丢掉 alpha', () {
      expect(argbToHex(0xFF30D158), '#30D158');
      expect(argbToHex(0x0030D158), '#30D158');
      expect(argbToHex(0xFF0A0B0C), '#0A0B0C');
    });

    test('hex 解析容忍各种写法，非法输入返回 null', () {
      expect(parseArgbHex('#30D158'), 0xFF30D158);
      expect(parseArgbHex('30d158'), 0xFF30D158);
      expect(parseArgbHex('  #30D158  '), 0xFF30D158);
      expect(parseArgbHex('0x30D158'), 0xFF30D158);
      expect(parseArgbHex('#3c5'), 0xFF33CC55);
      expect(parseArgbHex('#FF30D158'), 0xFF30D158, reason: '连着 alpha 粘进来也只取色');
      expect(parseArgbHex(''), isNull);
      expect(parseArgbHex('#12345'), isNull);
      expect(parseArgbHex('#GGGGGG'), isNull);
      expect(parseArgbHex('#12 34 56'), isNull);
    });

    test('HSV 与 ARGB 互转能回到原色', () {
      for (final argb in [
        0xFF4E9EF5,
        0xFF30D158,
        0xFFFF375F,
        0xFFBF5AF2,
        0xFF000000,
        0xFFFFFFFF,
        0xFF808080,
      ]) {
        final hsv = hsvFromArgb(argb);
        final back = argbFromHsv(hsv.hue, hsv.saturation, hsv.value);
        expect(back, argb, reason: '往返 $argb');
      }
    });

    test('色相越界会被规整到一圈之内', () {
      expect(argbFromHsv(360, 0.82, 0.88), argbFromHsv(0, 0.82, 0.88));
      expect(argbFromHsv(-120, 0.82, 0.88), argbFromHsv(240, 0.82, 0.88));
    });
  });

  group('色相节拍器', () {
    testWidgets('安静时每 600ms 走一拍', (tester) async {
      final driver = HueCycleDriver(paused: () => false);
      var notified = 0;
      driver.addListener(() => notified++);

      driver.start();
      expect(driver.running, isTrue);
      await tester.pump(const Duration(milliseconds: 600));
      expect(driver.ticks, 1);
      expect(notified, 1);

      await tester.pump(const Duration(milliseconds: 1200));
      expect(driver.ticks, 3);
      expect(notified, 3);

      driver.stop();
      await tester.pump(const Duration(milliseconds: 1200));
      expect(driver.ticks, 3, reason: '停掉之后不再走');
    });

    testWidgets('滚动期间整拍跳过，滚完接着走', (tester) async {
      var paused = true;
      final driver = HueCycleDriver(paused: () => paused);
      driver.start();

      await tester.pump(const Duration(milliseconds: 3000));
      expect(driver.ticks, 0);
      expect(driver.stalledSteps, 5);

      paused = false;
      await tester.pump(const Duration(milliseconds: 600));
      expect(driver.ticks, 1);
      expect(driver.stalledSteps, 0);
      driver.dispose();
    });

    testWidgets('暂停信号卡死时兜底放行一拍', (tester) async {
      var recovered = 0;
      final driver = HueCycleDriver(
        paused: () => true,
        recover: () => recovered++,
        maxStalledSteps: 3,
      );
      driver.start();

      await tester.pump(const Duration(milliseconds: 1200));
      expect(driver.ticks, 0);
      expect(recovered, 0);

      // 第 3 拍：认定暂停信号丢了，先清掉再照常走。
      await tester.pump(const Duration(milliseconds: 600));
      expect(recovered, 1);
      expect(driver.ticks, 1);
      driver.dispose();
    });
  });

  group('滚动开关', () {
    testWidgets('拖动期间亮着，松手后熄灭', (tester) async {
      final gate = ScrollActivityGate();
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: ScrollActivityListener(
            gate: gate,
            child: ListView.builder(
              itemCount: 60,
              itemBuilder: (_, i) => SizedBox(height: 100, child: Text('第 $i 行')),
            ),
          ),
        ),
      );
      expect(gate.isScrolling, isFalse);

      final gesture = await tester.startGesture(
        tester.getCenter(find.byType(ListView)),
      );
      await gesture.moveBy(const Offset(0, -120));
      await tester.pump();
      expect(gate.isScrolling, isTrue);

      await gesture.up();
      await tester.pumpAndSettle();
      expect(gate.isScrolling, isFalse);

      // 内外两层同时滚动时，先结束的那层不该把另一层当成已经停了。
      gate
        ..begin()
        ..begin();
      gate.end();
      expect(gate.isScrolling, isTrue);
      gate.reset();
      expect(gate.isScrolling, isFalse);
    });
  });

  group('应用里的色相循环', () {
    testWidgets('循环时不做主题过渡，色相按拍前进', (tester) async {
      await bootFrostedApp(tester, prefs: {'accent_color': accentHueCycle});

      expect(
        tester.widget<ThemeCrossFade>(find.byType(ThemeCrossFade)).enabled,
        isFalse,
        reason: '每 600ms 截一次屏叠在滚动内容上就是拖影',
      );

      final before = primaryOf(tester, find.text('首页'));
      await tester.pump(const Duration(milliseconds: 600));
      final after = primaryOf(tester, find.text('首页'));
      expect(after, isNot(before), reason: '一拍换一格色相');
    });

    testWidgets('不循环时仍保留一次性的主题过渡', (tester) async {
      await bootFrostedApp(tester, prefs: {'accent_color': 0xFF30D158});
      expect(
        tester.widget<ThemeCrossFade>(find.byType(ThemeCrossFade)).enabled,
        isTrue,
      );
    });

    testWidgets('滑动期间色相不动，松手后继续', (tester) async {
      await bootFrostedApp(tester, prefs: {'accent_color': accentHueCycle});

      openSettingsTheme(tester.element(find.text('首页')));
      await tester.pumpAndSettle();

      final list = find.byType(ListView).first;
      final before = primaryOf(tester, find.text('主题模式'));

      final gesture = await tester.startGesture(tester.getCenter(list));
      await gesture.moveBy(const Offset(0, -160));
      await tester.pump();
      // 手指按着滚了三拍：整棵树不重建，色相停在原地。
      await tester.pump(const Duration(milliseconds: 1800));
      expect(primaryOf(tester, find.text('主题模式')), before);

      await gesture.up();
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 600));
      expect(primaryOf(tester, find.text('主题模式')), isNot(before));
    });
  });
}
