import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../core/html_text.dart';
import '../../data/local_db.dart';
import '../../data/models.dart';
import '../../data/native_channels.dart';
import '../../data/repo.dart';
import '../../data/settings.dart';
import '../../data/store.dart';
import '../chrome.dart';
import '../routes.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/copy_dialog.dart';
import '../widgets/glyphs.dart';
import '../widgets/post_tile.dart';
import '../widgets/press_scale.dart';
import '../widgets/refresh.dart';
import '../widgets/remote_image.dart';
import '../widgets/segmented_capsule.dart';
import '../widgets/skeleton.dart';

/// 帖子详情页（核心）：主楼 + 楼层列表 + 只看楼主 + 排序切换 + 投票 + 收藏/点赞 + 底部回复栏。
class ThreadPage extends StatefulWidget {
  const ThreadPage({
    super.key,
    required this.threadId,
    this.forumId = 0,
    this.forumName = '',
    this.forumAvatar = '',
    this.initialPostId,
    this.initialSubPostId,
    this.initialTitle = '',
    this.fromStore = false,
    this.focusReplies = false,
  });

  final int threadId;
  final int forumId;
  final String forumName;

  /// 上一页已知的吧头像，进来就能画出来，不必等帖内接口返回。
  final String forumAvatar;
  final int? initialPostId;
  final int? initialSubPostId;
  final String initialTitle;
  final bool fromStore;

  /// 首屏加载完直接滚到回复区（信息流点「评论」进来时用）。
  final bool focusReplies;

  @override
  State<ThreadPage> createState() => _ThreadPageState();
}

class _ThreadPageState extends State<ThreadPage> {
  final ScrollController _scroll = ScrollController();
  final GlobalKey _floorListKey = GlobalKey();
  bool _positionScheduled = false;
  int _lastReadPost = 0;
  int _lastReadFloor = 0;
  Timer? _savePositionTimer;
  late final LocalDb _historyDb;
  final GlobalKey _repliesKey = GlobalKey();
  final GlobalKey _jumpPostKey = GlobalKey();

  TiebaThread _thread = const TiebaThread(id: 0);
  TiebaForum _forum = const TiebaForum();

  /// 本页自己的顶栏/底栏收起状态。
  ///
  /// 不复用全局 [ChromeController]：那样滚动详情页会把主壳底栏一起藏掉，
  /// 返回时还得靠 dispose 复位，容易留下脏状态。
  bool _barHidden = false;
  TiebaPageInfo _pageInfo = const TiebaPageInfo();
  TiebaPost? _firstFloor;
  List<TiebaPost> _posts = [];
  String _tbs = '';

  int _sortType = 0; // 0=正序, 1=倒序, 2=热门
  bool _seeLz = false;
  int _currentPage = 1;

  /// 从消息/链接进来时要定位的楼层 id，渲染后滚到它。
  int _jumpPostId = 0;

  /// 当前已加载的最小页码。跳楼进来时可能不是第 1 页，这时要在楼层上方
  /// 提供「加载之前的楼层」。
  int _lowestPage = 1;
  bool _loadingPrev = false;

  /// 只自动定位一次，之后用户自己滚。
  bool _focusedReplies = false;
  bool _loading = true;
  bool _loadingMore = false;
  String? _error;

  /// 加载下一页失败时的原因：给底部一个「点击重试」，别让用户以为楼层到底了。
  String? _loadMoreError;

  @override
  void initState() {
    super.initState();
    _thread = TiebaThread(
      id: widget.threadId,
      threadId: widget.threadId,
      title: widget.initialTitle,
      forumId: widget.forumId,
      forumName: widget.forumName,
    );
    _forum = TiebaForum(id: widget.forumId, name: widget.forumName);
    _historyDb = context.read<LocalDb>();
    _scroll.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_initialLoad());
    });
  }

  /// 首屏：带楼层 id 进来时先把 pid 换成楼层号，再定位到楼层所在页。
  ///
  /// pb/page 的 `pid` 只是「从这条之后开始」的游标，`jumpfloor` 对后面的页
  /// 也不生效，所以先用楼层接口把 pid 解析成楼层号，再按楼层号二分出页码。
  Future<void> _initialLoad() async {
    final pid = widget.initialPostId ?? 0;
    final spid = widget.initialSubPostId ?? 0;
    if (pid <= 0 && spid <= 0) {
      await _load(page: 1, reset: true);
      return;
    }
    SubPostsPageResult? conversation;
    Object? failure;
    try {
      conversation = await context.read<TiebaRepo>().getSubPosts(
        threadId: widget.threadId,
        postId: pid,
        subPostId: spid,
      );
    } on Object catch (error) {
      failure = error;
    }
    if (!mounted) return;
    var parent = conversation?.post;
    if (parent == null && pid > 0 && spid > 0) {
      // 子回复被删除时，单独查询父楼仍有机会定位到原讨论的位置。
      try {
        parent = (await context.read<TiebaRepo>().getSubPosts(
          threadId: widget.threadId,
          postId: pid,
        )).post;
      } on Object {
        // 无法解析楼层号时按 pid 打开帖子。
      }
      if (!mounted) return;
    }
    if (parent != null && parent.floor > 0) {
      await _jumpToFloor(parent.floor);
    } else {
      _jumpPostId = pid;
      await _load(page: 1, postId: pid, reset: true);
    }
    if (!mounted || spid <= 0 || ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    if (failure != null) {
      showFrostedToast(
        context,
        '加载目标回复失败：${cleanError(failure)}',
        level: BannerLevel.error,
      );
      return;
    }
    final parentId = parent?.id ?? pid;
    if (parentId <= 0 ||
        conversation == null ||
        !conversation.subPosts.any((s) => s.id == spid)) {
      showFrostedToast(context, '未找到这条楼中楼回复，可能已删除或不可见');
      return;
    }
    await openSubPosts(
      context,
      threadId: widget.threadId,
      postId: parentId,
      subPostId: spid,
      forumId: _effectiveForumId,
      forumName: _effectiveForumName,
      lzUserId: _lzUserId,
      tbs: _tbs,
      initialPost: parent,
      initialResult: conversation,
    );
  }

  int _floorRequest = 0;
  int _listRevision = 0;
  Future<void> _jumpToFloor(int floor) async {
    final request = ++_floorRequest;
    final repo = context.read<TiebaRepo>();
    Future<ThreadPageResult> fetch(int page) => repo.getThreadPage(
      threadId: widget.threadId,
      page: page,
      forumId: _effectiveForumId,
      mark: widget.fromStore,
    );
    try {
      final first = await fetch(1);
      if (!mounted || request != _floorRequest) return;
      TiebaPost? nearest;
      var bestPage = 1;
      var bestResult = first;
      void consider(TiebaPost post, int page, ThreadPageResult result) {
        if (post.floor <= 0 || post.id <= 0) return;
        final distance = (post.floor - floor).abs();
        final previous = nearest;
        if (previous == null ||
            distance < (previous.floor - floor).abs() ||
            (distance == (previous.floor - floor).abs() &&
                post.floor < previous.floor)) {
          nearest = post;
          bestPage = page;
          bestResult = result;
        }
      }

      for (final post in [
        if (first.firstFloorPost != null) first.firstFloorPost!,
        ...first.posts,
      ]) {
        consider(post, 1, first);
      }
      final firstCoversFloor = first.posts.any((p) => p.floor >= floor);
      final ranges = [
        if (!firstCoversFloor) (2, first.page.effectiveTotalPage),
      ];
      while (nearest?.floor != floor && ranges.isNotEmpty) {
        final (low, high) = ranges.removeLast();
        if (low > high) continue;
        final mid = (low + high) ~/ 2;
        final result = await fetch(mid);
        if (!mounted || request != _floorRequest) return;
        final floors = result.posts.where((p) => p.floor > 1).toList()
          ..sort((a, b) => a.floor.compareTo(b.floor));
        for (final post in floors) {
          consider(post, mid, result);
        }
        if (floors.isEmpty || floor < floors.first.floor) {
          ranges.add((low, mid - 1));
        }
        if (floors.isEmpty || floor > floors.last.floor) {
          ranges.add((mid + 1, high));
        }
      }
      final target = nearest;
      if (target == null) {
        await _load(page: 1, reset: true, preloaded: first);
        if (mounted) showFrostedToast(context, '没有可定位的楼层');
        return;
      }
      final changedFilter = _seeLz || _sortType != 0;
      _seeLz = false;
      _sortType = 0;
      _jumpPostId = target.floor == 1 ? 0 : target.id;
      await _load(
        page: bestPage,
        reset: true,
        jumpFloorNum: target.floor,
        preloaded: bestResult,
      );
      if (!mounted || request != _floorRequest) return;
      if (target.floor == 1 && _scroll.hasClients) _scroll.jumpTo(0);
      if (target.floor != floor) {
        showFrostedToast(context, '未找到 $floor 楼，已定位到最近可见的 ${target.floor} 楼');
      } else if (changedFilter) {
        showFrostedToast(context, '已按正序显示全部楼层');
      }
    } on Object catch (e) {
      if (!mounted || request != _floorRequest) return;
      setState(() {
        _loading = false;
        _error = cleanError(e);
      });
      showFrostedToast(
        context,
        '楼层定位失败：${cleanError(e)}',
        level: BannerLevel.error,
      );
    }
  }

  Future<void> _revealJumpPost() async {
    if (!mounted || !_posts.any((p) => p.id == _jumpPostId)) return;
    final id = _jumpPostId;
    _scrollToReplies();
    await revealLazyReply(
      _scroll,
      _jumpPostKey,
      active: () => mounted && _jumpPostId == id,
    );
  }

  /// 首屏渲染后把回复区顶到可视区顶部。
  ///
  /// 用 [_repliesKey] 的偏移量而不是估算高度：主楼长短差别很大，估算会飘。
  void _scrollToReplies() {
    final ctx = _repliesKey.currentContext;
    if (ctx == null || !_scroll.hasClients) return;
    final box = ctx.findRenderObject();
    if (box is! RenderBox) return;
    final target = _scroll.offset + box.localToGlobal(Offset.zero).dy -
        pageTopInset(context) - 8;
    _scroll.jumpTo(target.clamp(0.0, _scroll.position.maxScrollExtent));
  }

  @override
  void dispose() {
    _flushReadingPosition();
    _scroll.dispose();
    super.dispose();
  }

  bool get _isDesc => _sortType == 1;

  /// 倒序是从最后一页往前翻，所以「还有没有下一批」得看剩下几页可以往回走，
  /// 而不是服务端在正序意义下报的 hasMore。
  bool get _hasMoreInDirection =>
      _isDesc ? _currentPage > 1 : _pageInfo.hasMoreAfter(_currentPage);

  void _flushReadingPosition() {
    if (_savePositionTimer == null) return;
    _savePositionTimer!.cancel();
    _saveReadingPosition();
  }

  void _saveReadingPosition() {
    _savePositionTimer = null;
    unawaited(
      _historyDb.saveReadingPosition(
        widget.threadId,
        _lastReadPost,
        _lastReadFloor,
      ),
    );
  }

  void _scheduleReadingPosition() {
    if (_positionScheduled) return;
    _positionScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _positionScheduled = false;
      if (!mounted || !_scroll.hasClients) return;
      final list = _floorListKey.currentContext?.findRenderObject();
      if (list is! RenderSliverMultiBoxAdaptor) return;
      // 只检查已经构建的楼层。奇数下标是楼层之间的间隔。
      final top = pageTopInset(context);
      for (
        var child = list.firstChild;
        child != null;
        child = list.childAfter(child)
      ) {
        final index = list.indexOf(child);
        if (index.isOdd || !child.hasSize || index ~/ 2 >= _posts.length) {
          continue;
        }
        final y = child.localToGlobal(Offset.zero).dy;
        if (y > MediaQuery.sizeOf(context).height - pageBottomInset(context)) {
          break;
        }
        if (y + child.size.height <= top) continue;
        final post = _posts[index ~/ 2];
        if (post.id > 0 && post.floor > 0 && post.id != _lastReadPost) {
          _lastReadPost = post.id;
          _lastReadFloor = post.floor;
          _savePositionTimer ??= Timer(
            const Duration(milliseconds: 250),
            _saveReadingPosition,
          );
        }
        break;
      }
    });
  }

  void _onScroll() {
    _scheduleReadingPosition();
    if (!_scroll.hasClients) return;
    if (_scroll.offset < _scroll.position.maxScrollExtent - 360) return;
    if (_loading || _loadingMore || _loadMoreError != null) return;
    if (!_hasMoreInDirection) return;
    unawaited(
      _load(page: _isDesc ? _currentPage - 1 : _currentPage + 1, reset: false),
    );
  }

  /// 往上补一页更早的楼层（跳楼进来时用）。
  Future<void> _loadPreviousFloors() async {
    if (_loadingPrev || _lowestPage <= 1) return;
    final revision = _listRevision;
    final targetPage = _lowestPage - 1;
    setState(() => _loadingPrev = true);
    try {
      final res = await context.read<TiebaRepo>().getThreadPage(
        threadId: widget.threadId,
        page: targetPage,
        seeLz: _seeLz,
        sortType: _sortType,
        forumId: _forum.id > 0 ? _forum.id : widget.forumId,
        mark: widget.fromStore,
      );
      if (!mounted || revision != _listRevision) return;
      final older = res.posts.where((p) => p.floor != 1).toList();
      setState(() {
        final seen = _posts.map((p) => p.id).toSet();
        _posts = [
          for (final p in older)
            if (seen.add(p.id)) p,
          ..._posts,
        ];
        _lowestPage = targetPage;
        _loadingPrev = false;
      });
      // 前面插了一页，重新把定位楼层滚回可视区，别让读者丢失位置。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_revealJumpPost());
      });
    } on Object catch (e) {
      if (!mounted || revision != _listRevision) return;
      setState(() => _loadingPrev = false);
      showFrostedToast(context, cleanError(e), level: BannerLevel.error);
    }
  }

  Future<void> _load({
    required int page,
    int postId = 0,
    int jumpFloorNum = 0,
    ThreadPageResult? preloaded,
    required bool reset,
  }) async {
    if (reset && preloaded == null) {
      ++_floorRequest;
      if (postId <= 0) _jumpPostId = 0;
    }
    final revision = reset ? ++_listRevision : _listRevision;
    if (reset) {
      setState(() {
        _loadingPrev = false;
        _loading = _posts.isEmpty;
        _error = null;
        _loadMoreError = null;
      });
    } else {
      setState(() {
        _loadingMore = true;
        _loadMoreError = null;
      });
    }

    try {
      final res =
          preloaded ??
          await context.read<TiebaRepo>().getThreadPage(
            threadId: widget.threadId,
            page: page,
            postId: postId,
            seeLz: _seeLz,
            sortType: _sortType,
            forumId: _forum.id > 0 ? _forum.id : widget.forumId,
            mark: widget.fromStore,
            jumpFloorNum: jumpFloorNum,
          );
      if (!mounted || revision != _listRevision) return;
      final replies = res.posts.where((p) => p.floor != 1).toList();
      setState(() {
        if (res.thread.effectiveId > 0) _thread = res.thread;
        if (res.forum.name.isNotEmpty) _forum = res.forum;
        _pageInfo = res.page;
        if (res.tbs.isNotEmpty) _tbs = res.tbs;
        if (res.firstFloorPost != null) _firstFloor = res.firstFloorPost;
        if (reset) {
          _posts = replies;
        } else {
          final seen = _posts.map((p) => p.id).toSet();
          _posts = [
            ..._posts,
            for (final p in replies)
              if (seen.add(p.id)) p,
          ];
        }
        _currentPage = jumpFloorNum > 0
            ? page
            : reset
            ? (res.page.currentPage > 0 ? res.page.currentPage : page)
            // 翻页时至少推进到刚请求的那一页，免得服务端回显旧页码后重复请求同一页。
            : (res.page.currentPage > page ? res.page.currentPage : page);
        if (reset) {
          // 跳楼进来时可能落在中间某页，记住最早加载到哪一页。
          _lowestPage = jumpFloorNum > 0 ? page : 1;
        }
        _loading = false;
        _loadingMore = false;
      });
      if (reset && widget.focusReplies && !_focusedReplies) {
        _focusedReplies = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _scrollToReplies();
        });
      } else if (reset && _jumpPostId > 0) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _revealJumpPost();
        });
      }
    } on Object catch (e) {
      if (!mounted || revision != _listRevision) return;
      setState(() {
        _error = cleanError(e);
        if (!reset) _loadMoreError = _error;
        _loading = false;
        _loadingMore = false;
      });
    }
  }

  int get _lzUserId => _firstFloor?.author.id ?? _thread.author.id;
  int get _effectiveForumId => _forum.id > 0 ? _forum.id : _thread.forumId;
  String get _effectiveForumName =>
      _forum.name.isNotEmpty ? _forum.name : _thread.forumName;

  int get _myUid => int.tryParse(context.read<FrostedStore>().uid) ?? 0;

  /// 我在本帖所在的吧是不是吧务。只有我自己的楼层带上吧务标时才认，
  /// 没在吧里发过言就看不出来，那种情况只给「举报」，删帖走吧务后台。
  bool get _iAmBawu {
    final uid = _myUid;
    return uid > 0 && _posts.any((p) => p.authorId == uid && p.author.isBawu);
  }

  bool get _threadMine => _myUid > 0 && _lzUserId == _myUid;

  /// 举报 / 删帖时用的 tbs：优先用帖子页下发的，退回账号里的。
  String? get _tbsOverride => _tbs.isEmpty ? null : _tbs;

  Future<void> _report({required int postId}) async {
    try {
      final url = await context.read<TiebaRepo>().reportUrl(postId: postId);
      if (!mounted) return;
      if (url.isEmpty) {
        showFrostedToast(context, '举报页暂不可用', level: BannerLevel.error);
        return;
      }
      await openWeb(context, url, title: '举报');
    } on Object catch (e) {
      if (mounted) {
        showFrostedToast(context, cleanError(e), level: BannerLevel.error);
      }
    }
  }

  Future<void> _deletePost(TiebaPost post, {required bool mine}) async {
    final ok = await showFrostedConfirm(
      context,
      title: '删除这条回复？',
      message: mine ? '删除后无法恢复' : '以吧务身份删除这条回复',
      confirmText: '删除',
      destructive: true,
    );
    if (ok != true || !mounted) return;
    try {
      await context.read<TiebaRepo>().deletePost(
        forumId: _effectiveForumId,
        forumName: _effectiveForumName,
        threadId: widget.threadId,
        postId: post.id,
        mine: mine,
        tbsOverride: _tbsOverride,
      );
      if (!mounted) return;
      setState(() => _posts.removeWhere((p) => p.id == post.id));
      showFrostedToast(context, '已删除');
    } on Object catch (e) {
      if (mounted) {
        showFrostedToast(context, cleanError(e), level: BannerLevel.error);
      }
    }
  }

  Future<void> _deleteThread({required bool mine}) async {
    final ok = await showFrostedConfirm(
      context,
      title: '删除主题帖？',
      message: mine ? '删除后无法恢复' : '以吧务身份删除整个主题帖',
      confirmText: '删除',
      destructive: true,
    );
    if (ok != true || !mounted) return;
    try {
      await context.read<TiebaRepo>().deleteThread(
        forumId: _effectiveForumId,
        forumName: _effectiveForumName,
        threadId: widget.threadId,
        mine: mine,
        tbsOverride: _tbsOverride,
      );
      if (!mounted) return;
      showFrostedToast(context, '已删除');
      Navigator.of(context).maybePop();
    } on Object catch (e) {
      if (mounted) {
        showFrostedToast(context, cleanError(e), level: BannerLevel.error);
      }
    }
  }

  /// 吧头像优先取帖内拉到的 `TiebaForum`，其次用上一页带过来的，最后退回帖子自带的
  /// `forumAvatar`；全空时胶囊显示占位块。
  String get _effectiveForumAvatar {
    if (_forum.avatar.isNotEmpty) return _forum.avatar;
    if (widget.forumAvatar.isNotEmpty) return widget.forumAvatar;
    return _thread.forumAvatar;
  }

  Future<void> _toggleCollect() async {
    if (!await ensureLoggedIn(context, reason: '登录后即可收藏帖子')) return;
    if (!mounted) return;
    final nextCollect = !_thread.isCollected;
    final prev = _thread;
    setState(() {
      _thread = _thread.copyWith(collectStatus: nextCollect ? 1 : 0);
    });
    HapticFeedback.lightImpact();
    try {
      await context.read<TiebaRepo>().toggleThreadStore(
        threadId: widget.threadId,
        postId: _firstFloor?.id ?? _thread.firstPostId,
        forumId: _effectiveForumId,
        collect: nextCollect,
      );
      if (mounted) {
        showFrostedToast(context, nextCollect ? '已收藏' : '已取消收藏');
      }
    } on Object catch (e) {
      if (!mounted) return;
      setState(() => _thread = prev);
      unawaited(handleWriteFailure(context, e));
    }
  }

  Future<void> _togglePostAgree(TiebaPost post, {required bool isFirst}) async {
    if (!await ensureLoggedIn(context, reason: '登录后即可点赞')) return;
    if (!mounted) return;
    final nextAgree = !post.agree.isAgreed;
    final updated = post.copyWith(agree: post.agree.toggleAgree());
    setState(() {
      if (isFirst) {
        _firstFloor = updated;
      } else {
        final idx = _posts.indexWhere((p) => p.id == post.id);
        if (idx >= 0) _posts[idx] = updated;
      }
    });
    try {
      await context.read<TiebaRepo>().opAgree(
        threadId: widget.threadId,
        postId: post.id,
        agree: nextAgree,
        objType: isFirst ? 3 : 1,
      );
    } on Object catch (e) {
      if (!mounted) return;
      setState(() {
        if (isFirst) {
          _firstFloor = post;
        } else {
          final idx = _posts.indexWhere((p) => p.id == post.id);
          if (idx >= 0) _posts[idx] = post;
        }
      });
      showFrostedToast(context, cleanError(e), level: BannerLevel.error);
    }
  }

  Future<void> _openReplyEditor({TiebaPost? quotePost}) async {
    if (!await ensureLoggedIn(context, reason: '登录后即可回复帖子')) return;
    if (!mounted) return;
    final ok = await openReply(
      context,
      forumId: _effectiveForumId,
      forumName: _effectiveForumName,
      threadId: widget.threadId,
      quotePostId: quotePost?.id,
      replyUid: quotePost?.author.id,
      replyUserName: quotePost?.author.displayName,
      tbs: _tbs,
    );
    if (ok == true && mounted) {
      unawaited(_load(page: _currentPage, reset: true));
    }
  }

  Future<void> _showThreadActions() async {
    final picked = await showFrostedChoices<String>(
      context,
      title: '帖子操作',
      choices: [
        FrostedChoice(
          value: 'lz',
          label: _seeLz ? '查看全部楼层' : '只看楼主',
          selected: _seeLz,
        ),
        const FrostedChoice(value: 'floor', label: '跳到指定楼层'),
        const FrostedChoice(value: 'jump', label: '跳页'),
        if (_effectiveForumName.isNotEmpty)
          FrostedChoice(value: 'forum', label: '进入 $_effectiveForumName吧'),
        const FrostedChoice(value: 'copy_text', label: '复制'),
        const FrostedChoice(value: 'copy', label: '复制链接'),
        const FrostedChoice(value: 'share', label: '分享帖子'),
        const FrostedChoice(value: 'report', label: '举报帖子'),
        if (_threadMine)
          const FrostedChoice(
            value: 'delete_thread',
            label: '删除我的主题帖',
            destructive: true,
          )
        else if (_iAmBawu)
          const FrostedChoice(
            value: 'delete_thread_bawu',
            label: '吧务删除主题帖',
            destructive: true,
          ),
      ],
    );
    if (picked == null || !mounted) return;
    final url = 'https://tieba.baidu.com/p/${widget.threadId}';
    switch (picked) {
      case 'lz':
        setState(() {
          _seeLz = !_seeLz;
          _posts = [];
        });
        unawaited(_load(page: 1, reset: true));
      case 'floor':
        final raw = await showFrostedInputDialog(
          context,
          title: '跳到指定楼层',
          hint: '输入楼层号，例如 318',
        );
        if (raw == null || !mounted) return;
        final floor = int.tryParse(raw.trim());
        if (floor == null || floor < 1) {
          showFrostedToast(context, '请输入大于 0 的整数楼层号');
          return;
        }
        await _jumpToFloor(floor);
      case 'jump':
        final total = _pageInfo.effectiveTotalPage;
        final raw = await showFrostedInputDialog(
          context,
          title: '跳转到指定页 (1 - $total)',
          initial: '$_currentPage',
          hint: '输入页码',
        );
        final target = int.tryParse(raw ?? '');
        if (target != null && target >= 1 && target <= total && mounted) {
          setState(() => _posts = []);
          unawaited(_load(page: target, reset: true));
        }
      case 'forum':
        await openForum(context, _effectiveForumName);
      case 'copy_text':
        await showCopyTextDialog(
          context,
          [
            _thread.displayTitle,
            if (_firstFloor != null) richTextToPlainText(_firstFloor!.content),
          ].where((e) => e.isNotEmpty).join('\n'),
        );
      case 'copy':
        await Clipboard.setData(ClipboardData(text: url));
        if (mounted) showFrostedToast(context, '已复制链接');
      case 'share':
        await NativeChannels.shareText(
          '${_thread.displayTitle}\n$url',
          subject: _thread.displayTitle,
        );
      case 'report':
        final postId = _thread.firstPostId > 0
            ? _thread.firstPostId
            : (_firstFloor?.id ?? 0);
        if (postId <= 0) {
          showFrostedToast(context, '还拿不到主题帖楼层', level: BannerLevel.error);
          return;
        }
        await _report(postId: postId);
      case 'delete_thread':
        await _deleteThread(mine: true);
      case 'delete_thread_bawu':
        await _deleteThread(mine: false);
    }
  }

  Future<void> _showPostActions(TiebaPost post) async {
    final mine = _myUid > 0 && post.authorId == _myUid;
    final isOp = post.floor == 1;
    final picked = await showFrostedChoices<String>(
      context,
      title: '${post.floor}楼 · ${post.author.displayName}',
      choices: [
        const FrostedChoice(value: 'reply', label: '回复此楼'),
        // 主楼没有楼中楼，别给一个点进去空空如也的入口。
        if (!isOp) const FrostedChoice(value: 'subposts', label: '查看楼中楼'),
        const FrostedChoice(value: 'author', label: '查看作者主页'),
        const FrostedChoice(value: 'copy_text', label: '复制'),
        const FrostedChoice(value: 'copy', label: '复制楼层链接'),
        const FrostedChoice(value: 'report', label: '举报此楼'),
        if (mine && !isOp)
          const FrostedChoice(
            value: 'delete',
            label: '删除我的回复',
            destructive: true,
          )
        else if (mine && isOp)
          const FrostedChoice(
            value: 'delete_thread',
            label: '删除我的主题帖',
            destructive: true,
          )
        else if (_iAmBawu)
          FrostedChoice(
            value: 'delete_bawu',
            label: isOp ? '吧务删除主题帖' : '吧务删除此楼',
            destructive: true,
          ),
      ],
    );
    if (picked == null || !mounted) return;
    switch (picked) {
      case 'reply':
        await _openReplyEditor(quotePost: post);
      case 'subposts':
        await openSubPosts(
          context,
          threadId: widget.threadId,
          postId: post.id,
          forumId: _effectiveForumId,
          forumName: _effectiveForumName,
          lzUserId: _lzUserId,
          tbs: _tbs,
          initialPost: post,
        );
      case 'author':
        if (post.author.id > 0) {
          await openUserProfile(
            context,
            uid: post.author.id,
            portrait: post.author.portrait,
            initialName: post.author.displayName,
          );
        }
      case 'copy_text':
        // 首楼的标题并进了正文首行，复制时按「标题 + 正文」拼回去。
        await _copyPost(post);
      case 'copy':
        final link = 'https://tieba.baidu.com/p/${widget.threadId}?pid=${post.id}';
        await Clipboard.setData(ClipboardData(text: link));
        if (mounted) showFrostedToast(context, '已复制楼层链接');
      case 'report':
        await _report(postId: post.id);
      case 'delete':
        await _deletePost(post, mine: true);
      case 'delete_thread':
        await _deleteThread(mine: true);
      case 'delete_bawu':
        if (isOp) {
          await _deleteThread(mine: false);
        } else {
          await _deletePost(post, mine: false);
        }
    }
  }

  /// 与 TiebaLite 一致：首楼复制「标题 + 正文」，其余楼层只复制正文。
  String _copyTextOf(TiebaPost post) {
    final body = richTextToPlainText(post.content);
    if (post.floor != 1) return body;
    return [
      _thread.displayTitle,
      body,
    ].where((e) => e.isNotEmpty).join('\n');
  }

  /// 打开「复制」面板：正文可长按框选，也可以一键复制全部。
  Future<void> _copyPost(TiebaPost post) =>
      showCopyTextDialog(context, _copyTextOf(post));

  /// 下一页没加载出来时给一个可点的胶囊，别让用户以为楼层就到这里。
  Widget _buildLoadMoreRetry(BuildContext context, ColorScheme scheme) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Center(
        child: PressScale(
          scale: 0.98,
          child: FrostedTapSurface(
            onPressed: () {
              final next = _isDesc ? _currentPage - 1 : _currentPage + 1;
              if (next < 1) return;
              unawaited(_load(page: next, reset: false));
            },
            pill: true,
            fill: context.surfaceLevel.next.colorOf(scheme),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  GlyphIcon(
                    FrostedGlyphs.refresh,
                    size: 14,
                    color: scheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    '加载失败，点击重试',
                    style: AppTextStyle.footnote
                        .of(context)
                        .copyWith(color: scheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 跳楼进来后，在楼层上方提示「还能往上加载更早的楼层」。
  Widget _buildLoadPreviousFloors(BuildContext context, ColorScheme scheme) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
      child: PressScale(
        scale: 0.98,
        enabled: !_loadingPrev,
        child: FrostedTapSurface(
          onPressed: _loadingPrev ? null : _loadPreviousFloors,
          pill: true,
          fill: context.surfaceLevel.next.colorOf(scheme),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (_loadingPrev)
                  const ActivityIndicator(size: 14)
                else
                  Transform.flip(
                    flipY: true,
                    child: GlyphIcon(
                      Glyphs.chevronDown,
                      size: 14,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                const SizedBox(width: 6),
                Text(
                  _loadingPrev ? '正在加载之前的楼层…' : '点击加载之前的楼层',
                  style: AppTextStyle.footnote
                      .of(context)
                      .copyWith(color: scheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 帖内动作：只看楼主 / 收藏 / 更多。顶栏与回复区顶栏共用同一份。
  List<Widget> _threadActions(ColorScheme scheme) => [
    PressScale(
      scale: 0.92,
      child: IconButton(
        onPressed: () {
          setState(() {
            _seeLz = !_seeLz;
            _posts = [];
          });
          unawaited(_load(page: 1, reset: true));
        },
        tooltip: _seeLz ? '查看全部' : '只看楼主',
        icon: GlyphIcon(
          FrostedGlyphs.person,
          size: 20,
          color: _seeLz ? scheme.primary : scheme.onSurface,
          fill: _seeLz ? 1 : 0,
        ),
      ),
    ),
    PressScale(
      scale: 0.92,
      child: IconButton(
        onPressed: _toggleCollect,
        tooltip: _thread.isCollected ? '取消收藏' : '收藏',
        icon: context.disableAnimations
            ? GlyphIcon(
                FrostedGlyphs.bookmark,
                size: 20,
                color: _thread.isCollected
                    ? scheme.primary
                    : scheme.onSurface,
                fill: _thread.isCollected ? 1 : 0,
              )
            : IconTheme(
                data: IconThemeData(
                  size: 20,
                  color: _thread.isCollected
                      ? scheme.primary
                      : scheme.onSurface,
                ),
                child: AnimatedGlyph(
                  glyph: FrostedGlyphs.bookmark,
                  filled: _thread.isCollected,
                ),
              ),
      ),
    ),
    PressScale(
      scale: 0.92,
      child: IconButton(
        onPressed: _showThreadActions,
        tooltip: '更多',
        icon: const GlyphIcon(FrostedGlyphs.more, size: 20),
      ),
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final settings = context.watch<FrostedSettings>();
    final title = _effectiveForumName.isNotEmpty
        ? '$_effectiveForumName吧'
        : '帖子详情';

    return PopScope<void>(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) _flushReadingPosition();
      },
      child: FrostedPage(
        title: title,
        centerTitle: true,
        hidden: _barHidden,
        footHidden: _barHidden,
        titleWidget: _ForumTitlePill(
          forumName: _effectiveForumName,
          avatar: _effectiveForumAvatar,
          fallback: title,
          onTap: _effectiveForumName.isEmpty
              ? null
              : () => openForum(
                  context,
                  _effectiveForumName,
                  initialAvatar: _effectiveForumAvatar,
                ),
        ),
        // 收藏 / 只看楼主 / 更多 已下移到回复区那一行；「隐藏回复」时回复区整块不渲染，
        // 动作仍留在顶栏，否则帖内就没有入口了。
        actions: settings.hideReply ? _threadActions(scheme) : const [],
        foot: _BottomReplyBar(
          replyCount: _thread.replyNum,
          currentPage: _currentPage,
          totalPage: _pageInfo.effectiveTotalPage,
          onReplyTap: () => _openReplyEditor(),
          onPageTap: _showThreadActions,
        ),
        body: ChromeScrollListener(
          enabled: settings.autoHideBars,
          onHiddenChanged: (hidden) {
            if (mounted && hidden != _barHidden) {
              setState(() => _barHidden = hidden);
            }
          },
          child: FrostedRefresh(
            topInset: pageTopInset(context),
            onRefresh: () => _load(page: 1, reset: true),
            child: _buildBody(context, scheme, settings),
          ),
        ),
      ),
    );
  }

  Widget _buildBody(
    BuildContext context,
    ColorScheme scheme,
    FrostedSettings settings,
  ) {
    final top = pageTopInset(context);
    if (_loading && _firstFloor == null && _posts.isEmpty) {
      return FeedSkeletonList(topInset: top, count: 4);
    }
    if (_error != null && _firstFloor == null && _posts.isEmpty) {
      return FrostedEmpty(
        title: '加载帖子失败',
        message: _error,
        icon: FrostedGlyphs.forum,
        action: FilledButton(
          onPressed: () => _load(page: 1, reset: true),
          child: const Text('重试'),
        ),
      );
    }

    final bottomPad = MediaQuery.paddingOf(context).bottom + 96;
    return CustomScrollView(
      controller: _scroll,
      slivers: [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(14, top + 8, 14, 0),
          sliver: SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (_firstFloor != null) ...[
                  PostTile(
                    key: ValueKey('post-1-${_firstFloor!.id}'),
                    post: _firstFloor!,
                    lzUserId: _lzUserId,
                    isFirstFloor: true,
                    replyCount: _thread.replyNum,
                    // 标题并进主楼正文首行，不再单独占一块。
                    leadingTitle: _thread.displayTitle,
                    onAuthorTap: _firstFloor!.author.id > 0
                        ? () => openUserProfile(
                            context,
                            uid: _firstFloor!.author.id,
                            portrait: _firstFloor!.author.portrait,
                            initialName: _firstFloor!.author.displayName,
                          )
                        : null,
                    onAgreeTap: () =>
                        _togglePostAgree(_firstFloor!, isFirst: true),
                    onReplyTap: () => _openReplyEditor(),
                    // 主楼也走同一套楼层菜单，否则「复制 / 举报」只有楼层能用。
                    onCopyTap: () => _copyPost(_firstFloor!),
                    onMoreTap: () => _showPostActions(_firstFloor!),
                    onLinkTap: (url) => openTiebaUrl(context, url),
                    onAtTap: (uid, name) =>
                        openUserProfile(context, uid: uid, initialName: name),
                    onImageTap: (imgs, i) =>
                        openImageViewer(context, images: imgs, initialIndex: i),
                    onVideoTap: (v) =>
                        openVideoPlayer(context, videoUrl: v.videoUrl),
                  ),
                  const SizedBox(height: 12),
                ],
                if (_thread.poll != null &&
                    _thread.poll!.options.isNotEmpty) ...[
                  _PollCard(
                    poll: _thread.poll!,
                    onVote: (optionIds) async {
                      if (!await ensureLoggedIn(
                        context,
                        reason: '登录后即可参与投票',
                      )) {
                        return;
                      }
                      if (!context.mounted) return;
                      final repo = context.read<TiebaRepo>();
                      try {
                        await repo.votePoll(
                          forumId: _effectiveForumId,
                          threadId: widget.threadId,
                          optionIds: optionIds,
                        );
                        if (context.mounted) {
                          showFrostedToast(context, '投票成功');
                          unawaited(_load(page: 1, reset: true));
                        }
                      } on Object catch (e) {
                        if (context.mounted) {
                          showFrostedToast(
                            context,
                            cleanError(e),
                            level: BannerLevel.error,
                          );
                        }
                      }
                    },
                  ),
                  const SizedBox(height: 12),
                ],
                if (!settings.hideReply) ...[
                  Row(
                    key: _repliesKey,
                    children: [
                      ..._threadActions(scheme),
                      const Spacer(),
                      SizedBox(
                        width: 176,
                        child: FrostedSegmentedControl<int>(
                          value: _sortType,
                          onChanged: (v) {
                            if (v == _sortType) return;
                            setState(() {
                              _sortType = v;
                              _posts = [];
                            });
                            if (_scroll.hasClients) _scroll.jumpTo(0);
                            // 倒序从最后一页进，直接就是最新回复；正序/热门从第一页。
                            final last = _pageInfo.effectiveTotalPage;
                            final target = v == 1 && last > 0 ? last : 1;
                            unawaited(_load(page: target, reset: true));
                          },
                          segments: const [
                            (0, '正序'),
                            (1, '倒序'),
                            (2, '热门'),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                ],
              ],
            ),
          ),
        ),
        if (!settings.hideReply) ...[
          if (_posts.isEmpty && !_loading)
            const SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: 14, vertical: 36),
                child: FrostedEmpty(
                  title: '还没有回复',
                  message: '来做第一个评论的吧友吧',
                  icon: FrostedGlyphs.comment,
                ),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              sliver: SliverList.separated(
                key: _floorListKey,
                itemCount: _posts.length,
                separatorBuilder: (_, _) => SizedBox(
                  height: settings.commentStyle == CommentStyle.merged
                      ? 18
                      : 10,
                ),
                itemBuilder: (context, i) {
                  final post = _posts[i];
                  final tile = PostTile(
                    key: ValueKey('post-${post.id}'),
                    post: post,
                    lzUserId: _lzUserId,
                    onAuthorTap: post.author.id > 0
                        ? () => openUserProfile(
                            context,
                            uid: post.author.id,
                            portrait: post.author.portrait,
                            initialName: post.author.displayName,
                          )
                        : null,
                    onAgreeTap: () => _togglePostAgree(post, isFirst: false),
                    onReplyTap: () => _openReplyEditor(quotePost: post),
                    onCopyTap: () => _copyPost(post),
                    onSubPostsTap: () => openSubPosts(
                      context,
                      threadId: widget.threadId,
                      postId: post.id,
                      forumId: _effectiveForumId,
                      forumName: _effectiveForumName,
                      lzUserId: _lzUserId,
                      tbs: _tbs,
                      initialPost: post,
                    ),
                    onMoreTap: () => _showPostActions(post),
                    onLinkTap: (url) => openTiebaUrl(context, url),
                    onAtTap: (uid, name) =>
                        openUserProfile(context, uid: uid, initialName: name),
                    onImageTap: (imgs, idx) => openImageViewer(
                      context,
                      images: imgs,
                      initialIndex: idx,
                    ),
                    onVideoTap: (v) =>
                        openVideoPlayer(context, videoUrl: v.videoUrl),
                  );
                  if (post.id == _jumpPostId) {
                    final jumped = KeyedSubtree(key: _jumpPostKey, child: tile);
                    if (_lowestPage <= 1) return jumped;
                    // 跳楼进来时，在目标楼层上方给一条「加载更早楼层」的入口。
                    return Column(
                      children: [
                        _buildLoadPreviousFloors(context, scheme),
                        jumped,
                      ],
                    );
                  }
                  return tile;
                },
              ),
            ),
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(14, 0, 14, bottomPad),
              child: _loadingMore
                  ? const Padding(
                      padding: EdgeInsets.symmetric(vertical: 16),
                      child: FrostedLoading(),
                    )
                  : _loadMoreError != null
                  ? _buildLoadMoreRetry(context, scheme)
                  : (!_hasMoreInDirection && _posts.isNotEmpty)
                  ? Padding(
                      padding: const EdgeInsets.symmetric(vertical: 18),
                      child: Center(
                        child: Text(
                          '— 到底了 —',
                          style: AppTextStyle.caption1
                              .of(context)
                              .copyWith(color: scheme.onSurfaceVariant),
                        ),
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
          ),
        ] else
          SliverToBoxAdapter(child: SizedBox(height: bottomPad)),
      ],
    );
  }
}

class _BottomReplyBar extends StatelessWidget {
  const _BottomReplyBar({
    required this.replyCount,
    required this.currentPage,
    required this.totalPage,
    required this.onReplyTap,
    required this.onPageTap,
  });

  final int replyCount;
  final int currentPage;
  final int totalPage;
  final VoidCallback onReplyTap;
  final VoidCallback onPageTap;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final bottom = MediaQuery.paddingOf(context).bottom;
    return FrostedBlurBar(
      child: Padding(
        padding: EdgeInsets.fromLTRB(14, 8, 14, bottom + 8),
        child: Row(
          children: [
            Expanded(
              child: FrostedTapSurface(
                onPressed: onReplyTap,
                pill: true,
                fill: SurfaceLevel.card.colorOf(scheme),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  child: Text(
                    '说点什么...',
                    style: AppTextStyle.subheadline
                        .of(context)
                        .copyWith(color: scheme.onSurfaceVariant),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            FrostedTapSurface(
              onPressed: onPageTap,
              pill: true,
              fill: SurfaceLevel.card.colorOf(scheme),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                child: Text(
                  '$currentPage / ${totalPage > 0 ? totalPage : 1}',
                  style: AppTextStyle.footnote
                      .of(context)
                      .copyWith(
                        color: scheme.onSurface,
                        fontWeight: FontWeight.w600,
                      ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PollCard extends StatefulWidget {
  const _PollCard({required this.poll, required this.onVote});

  final TiebaPoll poll;
  final Future<void> Function(List<int> optionIds) onVote;

  @override
  State<_PollCard> createState() => _PollCardState();
}

class _PollCardState extends State<_PollCard> {
  final Set<int> _selected = {};
  bool _submitting = false;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final poll = widget.poll;
    final total = poll.totalPoll > 0 ? poll.totalPoll : poll.totalNum;

    return FrostedCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                poll.title.isNotEmpty ? poll.title : '投票',
                style: AppTextStyle.headline
                    .of(context)
                    .copyWith(fontWeight: FontWeight.w600),
              ),
              const SizedBox(width: 8),
              FrostedTag(label: poll.isMulti ? '多选' : '单选'),
              const Spacer(),
              Text(
                '${formatCount(total)} 票',
                style: AppTextStyle.caption1
                    .of(context)
                    .copyWith(color: scheme.onSurfaceVariant),
              ),
            ],
          ),
          const SizedBox(height: 10),
          for (final opt in poll.options) ...[
            Builder(
              builder: (innerContext) {
                final chosen = _selected.contains(opt.id);
                final ratio = total > 0 ? (opt.num / total).clamp(0.0, 1.0) : 0.0;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: FrostedTapSurface(
                    onPressed: poll.isPolled || _submitting
                        ? null
                        : () {
                            setState(() {
                              if (poll.isMulti) {
                                if (chosen) {
                                  _selected.remove(opt.id);
                                } else {
                                  _selected.add(opt.id);
                                }
                              } else {
                                _selected
                                  ..clear()
                                  ..add(opt.id);
                              }
                            });
                          },
                    radius: AppCorner.sm,
                    fill: chosen
                        ? scheme.primary.withValues(alpha: 0.16)
                        : innerContext.surfaceLevel.next.colorOf(scheme),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              opt.text,
                              style: AppTextStyle.subheadline.of(innerContext),
                            ),
                          ),
                          if (poll.isPolled)
                            Text(
                              '${(ratio * 100).round()}% (${opt.num})',
                              style: AppTextStyle.caption1
                                  .of(innerContext)
                                  .copyWith(color: scheme.primary),
                            )
                          else if (chosen)
                            GlyphIcon(
                              Glyphs.check,
                              size: 16,
                              color: scheme.primary,
                            ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ],
          if (!poll.isPolled)
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton(
                onPressed: _selected.isEmpty || _submitting
                    ? null
                    : () async {
                        setState(() => _submitting = true);
                        await widget.onVote(_selected.toList());
                        if (mounted) setState(() => _submitting = false);
                      },
                child: Text(_submitting ? '提交中...' : '投票'),
              ),
            ),
        ],
      ),
    );
  }
}

/// 顶栏中央的吧名胶囊：头像 + 吧名，点击进吧。
///
/// 对齐 TiebaLite `ThreadPage` 的 `TopBar`——吧名在那里就是一个带底色的可点胶囊，
/// 而不是纯文本标题，这样「进吧」这件事在页面上有明确入口。
class _ForumTitlePill extends StatelessWidget {
  const _ForumTitlePill({
    required this.forumName,
    required this.avatar,
    required this.fallback,
    this.onTap,
  });

  final String forumName;
  final String avatar;
  final String fallback;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    if (onTap == null) {
      return Text(fallback, maxLines: 1, overflow: TextOverflow.ellipsis);
    }
    return PressScale(
      scale: 0.95,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.fromLTRB(3, 3, 12, 3),
          decoration: ShapeDecoration(
            color: scheme.surfaceContainerHighest,
            shape: AppShape.full,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              RemoteImage(
                url: avatar,
                width: 26,
                height: 26,
                radius: AppCorner.full,
                placeholderColor: scheme.surfaceContainerHigh,
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  '$forumName吧',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyle.footnote
                      .of(context)
                      .copyWith(
                        color: scheme.onSurface,
                        fontWeight: FontWeight.w600,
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
