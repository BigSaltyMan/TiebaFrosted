import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tieba_frosted/data/local_db.dart';
import 'package:tieba_frosted/data/settings.dart';
import 'package:tieba_frosted/ui/chrome.dart';
import 'package:tieba_frosted/ui/localizations.dart';
import 'package:tieba_frosted/core/device.dart';
import 'package:tieba_frosted/data/cookie_vault.dart';
import 'package:tieba_frosted/data/im_center.dart';
import 'package:tieba_frosted/data/notice_center.dart';
import 'package:tieba_frosted/data/models.dart';
import 'package:tieba_frosted/data/repo.dart';
import 'package:tieba_frosted/data/store.dart';
import 'package:tieba_frosted/data/tab_cache.dart';
import 'package:tieba_frosted/ui/pages/search_page.dart';
import 'package:tieba_frosted/ui/pages/notifications_page.dart';
import 'package:tieba_frosted/ui/pages/thread_store_page.dart';
import 'package:tieba_frosted/ui/pages/thread_page.dart';
import 'package:tieba_frosted/ui/theme.dart';

const _size = Size(412, 915);
const _padding = EdgeInsets.only(top: 44, bottom: 24);

Future<Widget> _buildHost(Widget page, _Repo repo) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final settings = FrostedSettings(prefs);
  final chrome = ChromeController();
  final db = LocalDb.inMemory();
  final store = FrostedStore(db: db, prefs: prefs, cookies: CookieVault());
  await db.upsertAccount(
    const AccountRecord(uid: '1001', name: 'tester', bduss: 'test'),
  );
  await store.init();
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<FrostedSettings>.value(value: settings),
      ChangeNotifierProvider<ChromeController>.value(value: chrome),
      Provider<TiebaRepo>.value(value: repo),
      ChangeNotifierProvider<ImCenter>(
        create: (_) => ImCenter(
          repo: repo,
          store: store,
          db: db,
          device: TiebaDevice.ephemeral(),
          autoConnect: false,
          enableProfileEnrichment: false,
        ),
      ),
      ChangeNotifierProvider<NoticeCenter>(
        create: (_) =>
            NoticeCenter(repo: repo, settings: settings, store: store),
      ),
      ChangeNotifierProvider<FrostedStore>.value(value: store),
      Provider<LocalDb>.value(value: db),
    ],
    child: MediaQuery(
      data: const MediaQueryData(
        size: _size,
        padding: _padding,
        viewPadding: _padding,
      ),
      child: PrismApp(
        theme: frostedTheme(
          brightness: Brightness.dark,
          accentArgb: defaultAccent.toARGB32(),
          style: settings.colorStyle,
        ),
        liquidGlass: null,
        localizationsDelegates: FrostedUiLocalizations.delegates,
        supportedLocales: const [Locale('zh', 'CN')],
        locale: const Locale('zh', 'CN'),
        builder: (context, inner) => ViewScope(
          size: _size,
          isMobile: true,
          child: BottomInsetScope(
            inset: NavigationDock.insetOf(context),
            child: inner ?? const SizedBox.shrink(),
          ),
        ),
        home: page,
      ),
    ),
  );
}

class _Repo extends Fake implements TiebaRepo {
  final offsets = <int>[];
  var replies = Completer<({List<NotificationItem> items, bool hasMore})>();
  int replyRequests = 0;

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
  }) async => ThreadPageResult(
    thread: TiebaThread(id: threadId, title: '长帖'),
    forum: const TiebaForum(),
    page: const TiebaPageInfo(),
    firstFloorPost: const TiebaPost(id: 101, floor: 1),
    posts: List.generate(50, (i) => TiebaPost(id: 102 + i, floor: i + 2)),
  );

  @override
  bool get isLoggedIn => true;

  @override
  Future<({List<NotificationItem> items, bool hasMore})> getReplyMe({
    int page = 1,
  }) {
    replyRequests++;
    return replies.future;
  }

  @override
  Future<List<ThreadStoreItem>> getThreadStore({
    int pageSize = 20,
    int offset = 0,
  }) async {
    offsets.add(offset);
    if (offset > 0) {
      return [
        const ThreadStoreItem(
          threadId: 21,
          title: '第二页的教程',
          forumName: 'Flutter',
        ),
      ];
    }
    return List.generate(
      20,
      (i) => ThreadStoreItem(threadId: i + 1, title: '其他帖子 $i'),
    );
  }

  @override
  Future<({SearchForumItem? exact, List<SearchForumItem> fuzzy})> searchForum(
    String keyword,
  ) async => (exact: null, fuzzy: <SearchForumItem>[]);

  @override
  Future<SearchSugResult> getSearchSuggestions(String keyword) async =>
      SearchSugResult(suggestions: ['联想：$keyword']);
}

class _NavigationRepo extends _Repo {
  final pages = <int>[];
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
    pages.add(page);
    final floors = switch (page) {
      1 => [1, 2],
      2 => [310, 312],
      _ => [320, 325],
    };
    return ThreadPageResult(
      thread: TiebaThread(id: threadId),
      forum: const TiebaForum(),
      page: TiebaPageInfo(currentPage: page, totalPage: 3),
      firstFloorPost: const TiebaPost(id: 1, floor: 1),
      posts: [for (final floor in floors) TiebaPost(id: floor, floor: floor)],
    );
  }

  @override
  Future<SubPostsPageResult> getSubPosts({
    required int threadId,
    required int postId,
    int subPostId = 0,
    int page = 1,
    int forumId = 0,
  }) async {
    return SubPostsPageResult(
      page: const TiebaPageInfo(currentPage: 2, totalPage: 2),
      post: const TiebaPost(id: 320, floor: 320),
      subPosts: List.generate(
        30,
        (i) => TiebaSubPost(
          id: 1000 + i,
          author: TiebaUser(name: '吧友$i'),
        ),
      ),
    );
  }
}

void main() {
  testWidgets('缺失楼层跨页选最近可见楼层', (tester) async {
    final repo = _NavigationRepo();
    await tester.pumpWidget(
      await _buildHost(const ThreadPage(threadId: 1), repo),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('更多'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('跳到指定楼层'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText), '318');
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('post-320')), findsOneWidget);
  });
  testWidgets('深链会打开并滚动到原本在屏幕外的楼中楼', (tester) async {
    await tester.pumpWidget(
      await _buildHost(
        const ThreadPage(
          threadId: 1,
          initialPostId: 320,
          initialSubPostId: 1028,
        ),
        _NavigationRepo(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('320楼的回复'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('sub-1028')).hitTestable(),
      findsOneWidget,
    );
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
  });
  testWidgets('目标楼中楼不存在时留在所属楼层', (tester) async {
    await tester.pumpWidget(
      await _buildHost(
        const ThreadPage(
          threadId: 1,
          initialPostId: 320,
          initialSubPostId: 9999,
        ),
        _NavigationRepo(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('post-320')), findsOneWidget);
    expect(find.text('320楼的回复'), findsNothing);
  });
  testWidgets('滚动长帖后历史保存可见楼层的帖子 ID', (tester) async {
    await tester.pumpWidget(
      await _buildHost(const ThreadPage(threadId: 1), _Repo()),
    );
    await tester.pumpAndSettle();
    final db = tester.element(find.byType(ThreadPage)).read<LocalDb>();
    await db.upsertHistory(
      const HistoryRecord(type: 2, itemId: '1', title: '长帖', timestamp: 1),
    );
    await tester.pump();
    await tester.drag(
      find.byType(CustomScrollView).first,
      const Offset(0, -550),
    );
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 300));
    final row = (await db.getHistory()).single;
    expect(row.floor, greaterThan(2));
    expect(row.postId, row.floor + 100);
  });

  testWidgets('已提交搜索后直接改词也能看到新联想', (tester) async {
    await tester.pumpWidget(
      await _buildHost(const SearchPage(initialQuery: '耳机'), _Repo()),
    );
    await tester.pump();
    await tester.enterText(find.byType(EditableText), '耳机断连');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(find.text('联想：耳机断连'), findsOneWidget);
  });

  testWidgets('标题筛选能找到第二页的收藏', (tester) async {
    final repo = _Repo();
    await tester.pumpWidget(await _buildHost(const ThreadStorePage(), repo));
    await tester.pump();
    await tester.tap(find.byTooltip('搜索收藏'));
    await tester.pump();
    await tester.enterText(find.byType(EditableText), '教程');
    await tester.pump();
    expect(repo.offsets, [0, 20]);
    expect(find.text('第二页的教程'), findsOneWidget);
    expect(find.text('其他帖子 0'), findsNothing);
  });

  testWidgets('按吧名能筛到尚未加载的收藏', (tester) async {
    final repo = _Repo();
    await tester.pumpWidget(await _buildHost(const ThreadStorePage(), repo));
    await tester.pumpAndSettle();
    await tester.tap(find.text('筛吧'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText), 'flutter');
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect(repo.offsets, [0, 20]);
    expect(find.text('第二页的教程'), findsOneWidget);
    expect(find.text('其他帖子 0'), findsNothing);
  });

  testWidgets('消息缓存先显示，查新完成后显示服务器返回的回复', (tester) async {
    final cache = TabSnapshotCache.instance;
    cache.configureForTesting(() async => null);
    const cached = NotificationItem(
      threadId: 1,
      postId: 1,
      title: '旧帖',
      forumName: 'frosted',
      content: '昨天的回复',
    );
    const fresh = NotificationItem(
      threadId: 1,
      postId: 2,
      title: '新帖',
      forumName: 'frosted',
      content: '今天的回复',
    );
    await cache.saveNotifications(
      '1001',
      tab: 0,
      items: [cached],
      hasMore: false,
    );
    final repo = _Repo();
    await tester.pumpWidget(await _buildHost(const NotificationsPage(), repo));
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.text('昨天的回复'), findsOneWidget);
    expect(repo.replyRequests, 1);
    repo.replies.complete((items: [fresh, cached], hasMore: false));
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.text('今天的回复'), findsOneWidget);
  });
  testWidgets('读旧消息时切回该页，点提示才跳到新消息', (tester) async {
    final cache = TabSnapshotCache.instance;
    cache.configureForTesting(() async => null);
    final older = List.generate(
      18,
      (i) => NotificationItem(
        threadId: 1,
        postId: i + 1,
        title: '帖子',
        content: '旧回复 $i',
      ),
    );
    final repo = _Repo();
    final active = ValueNotifier(true);
    addTearDown(active.dispose);
    final page = ValueListenableBuilder<bool>(
      valueListenable: active,
      builder: (_, value, child) => NotificationsPage(active: value),
    );
    await tester.pumpWidget(await _buildHost(page, repo));
    await tester.pump();
    repo.replies.complete((items: older, hasMore: false));
    await tester.pump();
    await tester.drag(find.byType(ListView).first, const Offset(0, -420));
    await tester.pumpAndSettle();
    final scroll = tester
        .widget<ListView>(find.byType(ListView).first)
        .controller!;
    final savedOffset = scroll.offset;
    expect(savedOffset, greaterThan(0));
    active.value = false;
    await tester.pump();
    repo.replies = Completer();
    active.value = true;
    await tester.pump();
    const fresh = NotificationItem(
      threadId: 1,
      postId: 99,
      title: '新帖',
      content: '新到的回复',
    );
    repo.replies.complete((items: [fresh, ...older], hasMore: false));
    await tester.pump();
    await tester.pumpAndSettle();
    expect(scroll.offset, savedOffset);
    final prompt = find.text('有 1 条新消息 · 查看');
    expect(prompt, findsOneWidget);
    await tester.tap(prompt);
    await tester.pump();
    expect(scroll.offset, 0);
    expect(find.text('新到的回复'), findsOneWidget);
  });
}
