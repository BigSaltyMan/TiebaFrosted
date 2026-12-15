import 'package:flutter/foundation.dart';

/// 一键签到在系统通知栏上的「一帧」：标题、正文，以及进度条的取值。
///
/// 通知栏只有一条（固定 id 原地刷新），所以这里的每个字段都是给同一条通知用的；
/// [OkSignNotifier] 只负责把它画出去，判断进度该不该显示的活都在这里。
///
/// 三个阶段：
/// - [OkSignProgress.starting]：还没拿到关注贴吧列表，画一条**不确定**进度条
///   （系统自带的滚动条），别让用户看到一条 0% 的死条；
/// - [OkSignProgress.step]：拿到了总数，按「第几个 / 共几个」画**确定**进度条；
/// - [OkSignProgress.finished]：收尾，进度条撤掉、通知可以滑走。
@immutable
class OkSignProgress {
  const OkSignProgress._({
    required this.title,
    required this.body,
    this.current = 0,
    this.total = 0,
    this.indeterminate = false,
    this.finished = false,
  });

  /// 刚开始：关注列表还没到手。
  factory OkSignProgress.starting({String headline = '一键签到'}) =>
      OkSignProgress._(
        title: headline,
        body: '正在获取关注贴吧列表…',
        indeterminate: true,
      );

  /// 进行到第 [current] 个（共 [total] 个），当前在 [forum] 吧、状态 [status]。
  ///
  /// [total] 不为正时退回不确定进度条——批量签到那一步只知道「有多少个待签」，
  /// 却还没有逐吧计数，硬画百分比只会一直是 0%。
  factory OkSignProgress.step({
    String headline = '一键签到',
    required int current,
    required int total,
    String forum = '',
    String status = '',
  }) {
    final safeTotal = total < 0 ? 0 : total;
    var safeCurrent = current < 0 ? 0 : current;
    if (safeTotal > 0 && safeCurrent > safeTotal) safeCurrent = safeTotal;
    final detail = [
      forum.trim(),
      status.trim(),
    ].where((part) => part.isNotEmpty).join(' · ');
    return OkSignProgress._(
      title: safeTotal > 0 ? '$headline $safeCurrent/$safeTotal' : headline,
      body: detail.isEmpty ? '正在签到…' : detail,
      current: safeCurrent,
      total: safeTotal,
      indeterminate: safeTotal <= 0,
    );
  }

  /// 收尾：进度条撤掉，通知可以被滑走。失败也走这里，只是标题不同。
  factory OkSignProgress.finished({
    required String title,
    required String body,
  }) => OkSignProgress._(title: title, body: body, finished: true);

  final String title;
  final String body;
  final int current;
  final int total;

  /// 总数未知：画不确定进度条。
  final bool indeterminate;

  /// 已经结束：不再画进度条。
  final bool finished;

  /// 这条通知要不要带进度条。
  bool get hasBar => !finished && (indeterminate || total > 0);

  /// 带的是「确定」进度条（能看出走了多少），而不是滚动的进度条。
  bool get determinate => hasBar && !indeterminate && total > 0;

  /// 进度条的最大值：确定进度直接用「共几个」，不做百分比取整，走得平滑。
  int get maxProgress => determinate ? total : 0;

  int get progress => determinate ? current.clamp(0, total) : 0;

  /// 0–1 的完成度，Windows 的进度条按它画；不确定进度返回 null。
  double? get fraction => determinate ? progress / maxProgress : null;

  /// 百分比，界面上显示「3/12（25%）」用。
  int get percent =>
      determinate ? ((progress / maxProgress) * 100).round().clamp(0, 100) : 0;

  /// `3/12`；没有总数时是空串。
  String get countLabel => total > 0 ? '$current/$total' : '';

  bool sameAs(OkSignProgress other) =>
      title == other.title &&
      body == other.body &&
      current == other.current &&
      total == other.total &&
      indeterminate == other.indeterminate &&
      finished == other.finished;
}
