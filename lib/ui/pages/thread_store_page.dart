import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/models.dart';
import '../../data/repo.dart';
import '../routes.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/glyphs.dart';
import '../widgets/refresh.dart';
import '../widgets/remote_image.dart';

/// 我的收藏帖子列表页（支持长按取消收藏）。
class ThreadStorePage extends StatefulWidget {
  const ThreadStorePage({super.key});

  @override
  State<ThreadStorePage> createState() => _ThreadStorePageState();
}

class _ThreadStorePageState extends State<ThreadStorePage> {
  final ScrollController _scroll = ScrollController();
  List<ThreadStoreItem> _items = [];
  final _search = TextEditingController();
  String _query = '';
  String _forum = '';
  bool _searching = false;
  bool _fetching = false;
  int _offset = 0;
  int _request = 0;
  bool get _filtered => _query.isNotEmpty || _forum.isNotEmpty;
  bool _hasMore = true;
  bool _loading = true;
  bool _loadingMore = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => unawaited(_load(refresh: true)),
    );
  }

  @override
  void dispose() {
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  bool _loadMoreQueued = false;

  void _onScroll() {
    if (!_scroll.hasClients || _loadMoreQueued) return;
    if (_scroll.offset >= _scroll.position.maxScrollExtent - 300 &&
        _hasMore &&
        !_loading &&
        !_loadingMore) {
      _loadMoreQueued = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _loadMoreQueued = false;
        if (!mounted || !_hasMore || _loading || _loadingMore) return;
        unawaited(_load(refresh: false));
      });
    }
  }

  Future<void> _load({required bool refresh}) async {
    if (_fetching) return;
    _fetching = true;
    final request = ++_request;
    final repo = context.read<TiebaRepo>();
    var offset = refresh ? 0 : _offset;
    try {
      setState(() {
        _loading = _items.isEmpty;
        _loadingMore = _items.isNotEmpty;
        _error = null;
      });
      do {
        final page = await repo.getThreadStore(pageSize: 20, offset: offset);
        if (!mounted || request != _request) return;
        final items = offset == 0 ? <ThreadStoreItem>[] : [..._items];
        final ids = items.map((item) => item.threadId).toSet();
        final additions = page.where((item) => ids.add(item.threadId)).toList();
        if (page.isNotEmpty && additions.isEmpty) {
          throw StateError('服务端重复返回同一页，请刷新后重试');
        }
        offset += page.length;
        setState(() {
          _offset = offset;
          _items = items..addAll(additions);
          _hasMore = page.length >= 20;
        });
      } while (_filtered && _hasMore);
    } on Object catch (e) {
      if (mounted && request == _request) {
        setState(() => _error = cleanError(e));
      }
    } finally {
      if (mounted && request == _request) {
        _fetching = false;
        setState(() {
          _loading = false;
          _loadingMore = false;
        });
      }
    }
  }

  void _filter({String? query, String? forum}) {
    setState(() {
      if (query != null) _query = query.trim().toLowerCase();
      if (forum != null) _forum = forum.trim();
    });
    if (_filtered && _hasMore) unawaited(_load(refresh: false));
  }

  Future<void> _chooseForum() async {
    final forum = await showFrostedInputDialog(
      context,
      title: '按吧筛选',
      initial: _forum,
      hint: '输入吧名，留空显示全部贴吧',
    );
    if (mounted && forum != null) _filter(forum: forum);
  }

  Future<void> _remove(ThreadStoreItem item) async {
    final ok = await showFrostedConfirm(
      context,
      title: '取消收藏',
      message: '确定取消收藏「${item.title}」？',
      destructive: true,
    );
    if (ok != true || !mounted) return;
    try {
      await context.read<TiebaRepo>().toggleThreadStore(
        threadId: item.threadId,
        collect: false,
      );
      if (!mounted) return;
      // 取消收藏会改变服务端分页偏移，丢弃删除前发出的分页请求。
      ++_request;
      setState(() {
        _fetching = false;
        _loading = false;
        _loadingMore = false;
        final previousCount = _items.length;
        _items.removeWhere((e) => e.threadId == item.threadId);
        _offset -= previousCount - _items.length;
      });
      if (_filtered && _hasMore) unawaited(_load(refresh: false));
      showFrostedToast(context, '已取消收藏');
    } on Object catch (e) {
      if (mounted) {
        showFrostedToast(context, cleanError(e), level: BannerLevel.error);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final visible = _items
        .where(
          (item) =>
              item.title.toLowerCase().contains(_query) &&
              item.forumName.toLowerCase().contains(_forum.toLowerCase()),
        )
        .toList();
    return FrostedPage(
      title: '我的收藏',
      titleWidget: _searching
          ? SearchField(
              controller: _search,
              autofocus: true,
              hintText: '搜索全部收藏的标题',
              onChanged: (q) => _filter(query: q),
            )
          : null,
      actions: [
        if (_searching)
          TextButton(
            onPressed: () {
              _search.clear();
              setState(() => _searching = false);
              _filter(query: '');
            },
            child: const Text('取消'),
          )
        else
          IconButton(
            tooltip: '搜索收藏',
            icon: const GlyphIcon(FrostedGlyphs.search),
            onPressed: () => setState(() => _searching = true),
          ),
        TextButton(
          onPressed: _chooseForum,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 74),
            child: Text(_forum.isEmpty ? '筛吧' : _forum, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
        ),
      ],
      body: FrostedRefresh(
        topInset: pageTopInset(context),
        onRefresh: () => _load(refresh: true),
        child: _loading && _items.isEmpty
            ? const FrostedLoading(label: '加载收藏中...')
            : _error != null && _items.isEmpty
            ? FrostedEmpty(
                title: '加载失败',
                message: _error,
                icon: FrostedGlyphs.bookmark,
                action: FilledButton(
                  onPressed: () => _load(refresh: true),
                  child: const Text('重试'),
                ),
              )
            : _items.isEmpty && !_filtered
            ? const FrostedEmpty(
                title: '还没有收藏的帖子',
                icon: FrostedGlyphs.bookmark,
              )
            : ListView.separated(
                controller: _scroll,
                padding: EdgeInsets.fromLTRB(
                  14,
                  pageTopInset(context) + 8,
                  14,
                  MediaQuery.paddingOf(context).bottom + 24,
                ),
                itemCount:
                    visible.length +
                    (_error != null ||
                            (_filtered && (_fetching || visible.isEmpty)) ||
                            _loadingMore
                        ? 1
                        : 0),
                separatorBuilder: (_, _) => const SizedBox(height: 8),
                itemBuilder: (context, idx) {
                  if (idx >= visible.length) {
                    if (_error != null) {
                      return TextButton(
                        onPressed: () => _load(refresh: false),
                        child: Text('收藏未加载完整，点击重试 · $_error'),
                      );
                    }
                    if (_filtered) {
                      return Padding(
                        padding: const EdgeInsets.all(16),
                        child: Text(
                          _fetching ? '正在检索其余收藏…' : '没有匹配的收藏',
                          textAlign: TextAlign.center,
                        ),
                      );
                    }
                    return const Padding(
                      padding: EdgeInsets.symmetric(vertical: 16),
                      child: FrostedLoading(),
                    );
                  }
                  final item = visible[idx];
                  return FrostedCard(
                    onPressed: item.isDeleted
                        ? null
                        : () => openThread(
                            context,
                            threadId: item.threadId,
                            forumName: item.forumName,
                            postId: item.markPid > 0 ? item.markPid : null,
                            initialTitle: item.title,
                            fromStore: true,
                          ),
                    onLongPress: () => _remove(item),
                    child: Row(
                      children: [
                        Avatar(url: item.authorPortrait, size: 36),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                item.isDeleted ? '（帖子已删除）' : item.title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: AppTextStyle.subheadline
                                    .of(context)
                                    .copyWith(fontWeight: FontWeight.w600),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                joinMeta([
                                  if (item.forumName.isNotEmpty)
                                    '${item.forumName}吧',
                                  item.authorName,
                                ]),
                                style: AppTextStyle.caption1
                                    .of(context)
                                    .copyWith(color: scheme.onSurfaceVariant),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
      ),
    );
  }
}
