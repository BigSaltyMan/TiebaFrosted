import 'package:dio/dio.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tieba_frosted/core/device.dart';
import 'package:tieba_frosted/core/html_text.dart';
import 'package:tieba_frosted/data/api.dart';
import 'package:tieba_frosted/data/cookie_vault.dart';
import 'package:tieba_frosted/data/local_db.dart';
import 'package:tieba_frosted/data/media_saver.dart';
import 'package:tieba_frosted/data/models.dart';
import 'package:tieba_frosted/data/repo.dart';
import 'package:tieba_frosted/data/settings.dart';
import 'package:tieba_frosted/data/store.dart';
import 'package:tieba_frosted/ui/localizations.dart';
import 'package:tieba_frosted/ui/pages/thread_page.dart';
import 'package:tieba_frosted/ui/theme.dart';
import 'package:tieba_frosted/ui/widgets/refresh.dart';

/// 一个「真实一点」的帖子：楼层按正序编号分页，倒序只是把页内顺序翻过来，
/// 主楼只在第 1 页的响应里带回来。
///
/// 这正是线上服务端的形状，也是「倒序进贴看不到主楼」的根因：末页那次请求没有
/// 主楼，主楼只能靠第 1 页留下。
class _PagedThreadRepo extends TiebaRepo {
  _PagedThreadRepo({
    required super.api,
    required super.store,
    required super.settings,
    required super.db,
    required super.mediaSaver,
  });

  final List<({int page, int sort})> requests = [];
  int totalPages = 3;
  static const repliesPerPage = 8;

  /// 这些页码的请求直接失败，用来验失败态。
  final Set<int> failPages = {};

  @override
  Future<ThreadPageResult> getThreadPage({
    required int threadId,
    int page = 1,
    int postId = 0,
    bool seeLz = false,
    int sortType = 0,
    bool back = false,
    int forumId = 0,
    int lastPid = 0,
    bool mark = false,
    int jumpFloorNum = 0,
  }) async {
    requests.add((page: page, sort: sortType));
    if (failPages.contains(page)) throw StateError('第 $page 页加载失败');
    final firstFloor = TiebaPost(
      id: 1,
      floor: 1,
      time: 1764000000,
      authorId: 100,
      author: const TiebaUser(id: 100, name: 'lz', nameShow: '楼主'),
      content: [
        RichTextNode(
          List.generate(
            14,
            (i) => '主楼正文第 ${i + 1} 行，用来把评论区推到首屏以下。',
          ).join('\n'),
        ),
      ],
    );
    // 第 P 页装的是第 (P-1)*8+2 … (P-1)*8+9 楼；倒序只把页内顺序翻成从新到旧。
    final floors = [
      for (var i = 0; i < repliesPerPage; i++)
        (page - 1) * repliesPerPage + i + 2,
    ];
    if (sortType == 1) floors.sort((a, b) => b.compareTo(a));
    final replies = [
      for (final floor in floors)
        TiebaPost(
          id: floor,
          floor: floor,
          time: 1764000000 + floor * 60,
          authorId: 200 + floor,
          author: TiebaUser(
            id: 200 + floor,
            name: 'u$floor',
            nameShow: '吧友$floor',
          ),
          content: [RichTextNode('第 $page 页 · $floor 楼')],
        ),
    ];
    return ThreadPageResult(
      thread: const TiebaThread(
        id: 888,
        threadId: 888,
        title: '倒序测试帖',
        forumId: 1,
        forumName: '测试',
        replyNum: 24,
      ),
      forum: const TiebaForum(id: 1, name: '测试'),
      page: TiebaPageInfo(
        currentPage: page,
        totalPage: totalPages,
        hasMore: page < totalPages,
      ),
      firstFloorPost: page == 1 ? firstFloor : null,
      posts: page == 1 ? [firstFloor, ...replies] : replies,
      sortType: sortType,
    );
  }
}

class _Harness {
  _Harness(this.repo, this.settings, this.store);
  final _PagedThreadRepo repo;
  final FrostedSettings settings;
  final FrostedStore store;
}

Future<_Harness> _pumpThreadPage(
  WidgetTester tester, {
  Map<String, Object> prefs = const {},
  Set<int> failPages = const {},
}) async {
  SharedPreferences.setMockInitialValues(prefs);
  final sp = await SharedPreferences.getInstance();
  final settings = FrostedSettings(sp);
  final db = LocalDb.inMemory();
  final store = FrostedStore(db: db, prefs: sp, cookies: CookieVault());
  await store.init();
  final api = TiebaApi(
    device: TiebaDevice.ephemeral(),
    credentialProvider: () =>
        (bduss: '', stoken: '', tbs: '', uid: '', zid: '', webCookie: ''),
  );
  final repo = _PagedThreadRepo(
    api: api,
    store: store,
    settings: settings,
    db: db,
    mediaSaver: MediaSaver(Dio()),
  );
  repo.failPages.addAll(failPages);

  const viewport = Size(400, 800);
  await tester.binding.setSurfaceSize(viewport);
  addTearDown(() => tester.binding.setSurfaceSize(null));

  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<FrostedSettings>.value(value: settings),
        ChangeNotifierProvider<FrostedStore>.value(value: store),
        Provider<TiebaRepo>.value(value: repo),
      ],
      child: PrismApp(
        theme: frostedTheme(
          brightness: Brightness.light,
          accentArgb: defaultAccent.toARGB32(),
        ),
        localizationsDelegates: FrostedUiLocalizations.delegates,
        supportedLocales: const [Locale('zh', 'CN')],
        locale: const Locale('zh', 'CN'),
        builder: (context, child) => ViewScope(
          size: viewport,
          isMobile: true,
          child: child ?? const SizedBox.shrink(),
        ),
        home: const ThreadPage(threadId: 888, forumName: '测试'),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return _Harness(repo, settings, store);
}

ScrollableState _scrollable(WidgetTester tester) =>
    tester.state<ScrollableState>(
      find.descendant(
        of: find.byType(CustomScrollView),
        matching: find.byType(Scrollable),
      ),
    );

Future<void> _pullToRefresh(WidgetTester tester) async {
  await tester.widget<FrostedRefresh>(find.byType(FrostedRefresh)).onRefresh();
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('默认倒序进贴：先取主楼，停在主帖而不是评论区', (tester) async {
    final harness = await _pumpThreadPage(
      tester,
      prefs: {'comment_default_sort': 1},
    );

    // 第 1 页拿主楼与总页数，再落到末页（最新回复）。
    expect(harness.repo.requests, [(page: 1, sort: 1), (page: 3, sort: 1)]);
    // 主楼在：倒序也不该一进贴就只剩评论。
    expect(find.textContaining('主楼正文第 1 行'), findsOneWidget);
    // 从主帖开始看：滚动停在顶部，主楼就贴在页面上沿。
    expect(_scrollable(tester).position.pixels, 0);
    expect(
      tester.getRect(find.textContaining('主楼正文第 1 行')).top,
      lessThan(200),
    );
  });

  testWidgets('倒序刷新：取到最新的一批评论，并从这批评论开始看', (tester) async {
    final harness = await _pumpThreadPage(
      tester,
      prefs: {'comment_default_sort': 1},
    );
    // 刷新前先滚开一段，确认刷新后是「跳到评论开头」而不是原地不动。
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -200));
    await tester.pumpAndSettle();

    // 期间帖子又多了一页评论：刷新应该落到新的末页，而不是旧的第 3 页。
    harness.repo.totalPages = 4;
    final before = harness.repo.requests.length;
    await _pullToRefresh(tester);

    // 刷新先问总页数（顺带刷新主楼），再取新的末页；之后若还在评论区底部，
    // 页面会按倒序继续往回补更早的页，那是持续阅读，不影响视口落在新评论开头。
    final added = harness.repo.requests.skip(before).toList();
    expect(
      added.take(2).toList(),
      [(page: 1, sort: 1), (page: 4, sort: 1)],
      reason: '刷新先问总页数（顺带刷新主楼），再取末页',
    );
    expect(added.every((r) => r.sort == 1), isTrue, reason: '刷新不该丢掉倒序');

    // 最新一条（第 4 页 · 33 楼）在：倒序页内从新到旧，它排在这批评论的最上面。
    final newest = find.text('第 4 页 · 33 楼');
    final second = find.text('第 4 页 · 32 楼');
    expect(newest, findsOneWidget);
    expect(tester.getRect(newest).top, lessThan(tester.getRect(second).top));
    // 视口落在评论区：不再是主楼顶部。
    expect(_scrollable(tester).position.pixels, greaterThan(0));
    // 刷新出的这批评论紧贴在视口上沿之下。
    expect(tester.getRect(newest).top, lessThan(260));
  });

  testWidgets('倒序进贴评论请求失败：主楼还在，给的是重试而不是「还没有回复」', (
    tester,
  ) async {
    final harness = await _pumpThreadPage(
      tester,
      prefs: {'comment_default_sort': 1},
      failPages: {3},
    );

    // 主楼拿到了，末页那次失败 —— 不能把失败说成「还没有回复」。
    expect(find.textContaining('主楼正文第 1 行'), findsOneWidget);
    // 失败提示挂在主楼下面，滚到底才从底栏底下露出来。
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -1200));
    await tester.pumpAndSettle();
    expect(find.text('加载评论失败'), findsOneWidget);
    expect(find.text('还没有回复'), findsNothing);
    expect(find.textContaining('第 3 页加载失败'), findsOneWidget);

    harness.repo.failPages.clear();
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();

    expect(find.text('加载评论失败'), findsNothing);
    expect(find.text('第 3 页 · 25 楼'), findsOneWidget);
  });

  testWidgets('正序刷新仍是第一页，且不会把人甩到评论区', (tester) async {
    final harness = await _pumpThreadPage(tester);

    expect(harness.repo.requests, [(page: 1, sort: 0)]);
    await _pullToRefresh(tester);

    expect(harness.repo.requests.last, (page: 1, sort: 0));
    expect(_scrollable(tester).position.pixels, 0);
    expect(find.textContaining('主楼正文第 1 行'), findsOneWidget);
  });
}
