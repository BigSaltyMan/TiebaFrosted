import 'dart:async';
import 'dart:ui' show Color;

import 'package:flutter_test/flutter_test.dart';
import 'package:tieba_frosted/data/oksign_notifier.dart';

/// 记账用的通知替身：把画出去的每一帧按顺序收起来。
class _Recorder {
  _Recorder({this.delay = Duration.zero});

  final Duration delay;
  final List<OkSignProgress> frames = [];

  Future<void> sink(
    OkSignProgress progress, {
    Color? accent,
    bool requestPermission = true,
  }) async {
    if (delay > Duration.zero) await Future<void>.delayed(delay);
    frames.add(progress);
  }

  List<String> get titles => [for (final f in frames) f.title];
  List<String> get counts => [for (final f in frames) f.countLabel];
}

void main() {
  group('进度帧', () {
    test('刚开始：转圈的不确定进度条，不摆 0% 的假进度', () {
      final frame = OkSignProgress.starting();
      expect(frame.title, '一键签到');
      expect(frame.body, contains('正在获取关注贴吧列表'));
      expect(frame.indeterminate, isTrue);
      expect(frame.hasBar, isTrue, reason: '还没拿到总数也要有进度条（滚动的）');
      expect(frame.determinate, isFalse);
      expect(frame.maxProgress, 0);
      expect(frame.fraction, isNull);
    });

    test('签到中：标题带 3/12，进度条按真实计数走（不经百分比取整）', () {
      final frame = OkSignProgress.step(
        current: 3,
        total: 12,
        forum: '口袋妖怪',
        status: '签到中...',
      );
      expect(frame.title, '一键签到 3/12');
      expect(frame.body, '口袋妖怪 · 签到中...');
      expect(frame.determinate, isTrue);
      expect(frame.hasBar, isTrue);
      expect(frame.maxProgress, 12);
      expect(frame.progress, 3);
      expect(frame.percent, 25);
      expect(frame.fraction, closeTo(0.25, 1e-9));
      expect(frame.countLabel, '3/12');
    });

    test('还没有总数时退回不确定进度条', () {
      final frame = OkSignProgress.step(current: 0, total: 0, forum: '批量');
      expect(frame.indeterminate, isTrue);
      expect(frame.title, '一键签到');
      expect(frame.body, '批量');
      expect(frame.hasBar, isTrue);
      expect(frame.countLabel, isEmpty);
    });

    test('计数越界会被夹在 0..total', () {
      expect(
        OkSignProgress.step(current: 15, total: 12).progress,
        12,
        reason: '多签的那几个不该把进度条顶出 100%',
      );
      expect(OkSignProgress.step(current: -3, total: 12).progress, 0);
      expect(OkSignProgress.step(current: 1, total: -1).total, 0);
    });

    test('收尾：进度条撤掉、通知可滑走', () {
      final frame = OkSignProgress.finished(
        title: '签到完成',
        body: '共 12 吧：成功 10，已签跳过 2，失败 0',
      );
      expect(frame.finished, isTrue);
      expect(frame.hasBar, isFalse);
      expect(frame.determinate, isFalse);
      expect(frame.title, '签到完成');
    });

    test('同一轮里换吧算新的一帧', () {
      final a = OkSignProgress.step(current: 1, total: 3, forum: 'A');
      final b = OkSignProgress.step(current: 1, total: 3, forum: 'B');
      expect(a.sameAs(b), isFalse);
      expect(a.sameAs(OkSignProgress.step(current: 1, total: 3, forum: 'A')), isTrue);
    });
  });

  group('通知栏绘制', () {
    test('按调用顺序落地，回退与重复帧不会把进度条拉回去', () async {
      final recorder = _Recorder();
      final notifier = OkSignNotifier(sink: recorder.sink);

      await notifier.report(OkSignProgress.starting());
      await notifier.report(
        OkSignProgress.step(current: 1, total: 3, forum: 'A', status: '签到中'),
      );
      await notifier.report(
        OkSignProgress.step(current: 3, total: 3, forum: 'C', status: '成功'),
      );
      // 这两帧都该丢掉：一个退回 2/3，一个与上一帧重复。
      await notifier.report(
        OkSignProgress.step(current: 2, total: 3, forum: 'B', status: '签到中'),
      );
      await notifier.report(
        OkSignProgress.step(current: 3, total: 3, forum: 'C', status: '成功'),
      );
      await notifier.report(
        OkSignProgress.finished(title: '签到完成', body: '共 3 吧'),
      );

      expect(recorder.counts, ['', '1/3', '3/3', '']);
      expect(recorder.titles, ['一键签到', '一键签到 1/3', '一键签到 3/3', '签到完成']);
      expect(recorder.frames.last.hasBar, isFalse);
    });

    test('连发（不 await）也按顺序落地，最后一帧不会被吞掉', () async {
      final recorder = _Recorder(delay: const Duration(milliseconds: 1));
      final notifier = OkSignNotifier(sink: recorder.sink);

      // 等价于 onProgress 里那一串 unawaited(report(...))。
      unawaited(notifier.report(OkSignProgress.starting()));
      for (var i = 1; i <= 4; i++) {
        unawaited(
          notifier.report(
            OkSignProgress.step(current: i, total: 4, forum: '吧$i'),
          ),
        );
      }
      await notifier.report(
        OkSignProgress.finished(title: '签到完成', body: '共 4 吧'),
      );

      expect(recorder.counts, ['', '1/4', '2/4', '3/4', '4/4', '']);
      expect(recorder.frames.last.title, '签到完成');
    });

    test('一轮结束后重新开始：新的 1/3 照样发得出去', () async {
      final recorder = _Recorder();
      final notifier = OkSignNotifier(sink: recorder.sink);

      await notifier.report(
        OkSignProgress.step(current: 3, total: 3, forum: 'A'),
      );
      await notifier.report(
        OkSignProgress.finished(title: '签到完成', body: '共 3 吧'),
      );
      await notifier.report(OkSignProgress.starting());
      await notifier.report(
        OkSignProgress.step(current: 1, total: 3, forum: 'B'),
      );

      expect(recorder.counts, ['3/3', '', '', '1/3']);
    });

    test('通知画失败也不会把后面的帧堵死', () async {
      final recorder = _Recorder();
      var failed = false;
      final notifier = OkSignNotifier(
        sink: (progress, {accent, requestPermission = true}) async {
          if (!failed) {
            failed = true;
            throw StateError('通知栏炸了');
          }
          recorder.frames.add(progress);
        },
      );

      await notifier.report(OkSignProgress.starting());
      await notifier.report(
        OkSignProgress.step(current: 1, total: 2, forum: 'A'),
      );
      await notifier.report(
        OkSignProgress.finished(title: '签到完成', body: '共 2 吧'),
      );

      expect(recorder.counts, ['1/2', '']);
    });
  });
}
