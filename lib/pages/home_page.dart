import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/mwb_api.dart';
import '../api/mwb_models.dart';
import '../theme/copy_theme.dart';
import '../widgets/copy_widgets.dart';
import '../widgets/copy_route.dart';
import 'comic_detail_page.dart';
import 'search_page.dart';

/// 顶部四个栏目：热门收藏 / 热门榜单 / 分类 / 最新完整版。
///
/// 四个栏目用 PageView 承载，左右滑动跟随手指，指示条带过渡动画。
class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  static const _titles = ['热门收藏', '热门榜单', '分类', '专区'];

  final _api = MwbApi.instance;

  int _tab = 0;
  int _rank = 0;

  /// 每个栏目各自一套滚动控制器，滑动时互不影响。
  final Map<int, ScrollController> _scrolls = {
    0: ScrollController(),
    1: ScrollController(),
    3: ScrollController(),
  };

  /// 每个栏目的数据：首页接口每页只有 6 条，最多 20 页。
  final Map<int, List<Comic>> _items = {
    0: <Comic>[],
    1: <Comic>[],
    3: <Comic>[],
  };
  final Map<int, int> _page = {0: 0, 1: 0, 3: 0};
  final Map<int, bool> _loading = {0: false, 1: false, 3: false};
  final Map<int, bool> _hasMore = {0: true, 1: true, 3: true};
  final Map<int, Object?> _error = {};

  /// 分类页：选中的标签 + 「最新更新」列表。
  String _tag = 'fullversion';
  final List<Comic> _categoryItems = <Comic>[];
  int _categoryPage = 0;
  int _categoryTotal = 0;
  bool _categoryLoading = false;
  Object? _categoryError;

  PageController? _pageController;

  /// 热门榜单的「总榜/月榜/日榜」小条：上滑收起、下滑再出现。
  bool _rankVisible = true;
  double _rankLastPixels = 0;

  @override
  void initState() {
    super.initState();
    for (final e in _scrolls.entries) {
      e.value.addListener(() => _onScroll(e.key));
    }
    _bootstrap();
  }

  /// 冷启动顺序：先出「热门收藏」第一屏，随后另外三页并发加载；
  /// 每个图片列表再自动补两次（每页 6 条，等于首屏 18 条，不用先下滑）。
  Future<void> _bootstrap() async {
    await _loadTab(0);
    if (!mounted) return;
    unawaited(_warmUp(0));
    unawaited(Future.wait([_warmUp(1), _warmUp(3), _loadCategory()]));
  }

  Future<void> _warmUp(int tab) async {
    for (var i = 0; i < 2; i++) {
      if (_hasMore[tab] != true || _loading[tab] == true) break;
      await _loadTab(tab, more: true);
    }
  }

  @override
  void dispose() {
    for (final c in _scrolls.values) {
      c.dispose();
    }
    _pageController?.dispose();
    super.dispose();
  }

  void _onScroll(int tab) {
    final c = _scrolls[tab];
    if (c == null || !c.hasClients) return;
    if (tab == 1) _toggleRankBar(c.position.pixels);
    if (c.position.pixels >= c.position.maxScrollExtent - 320) {
      _loadTab(tab, more: true);
    }
  }

  void _toggleRankBar(double pixels) {
    if ((pixels - _rankLastPixels).abs() < 24) return;
    final hide = pixels > _rankLastPixels;
    _rankLastPixels = pixels;
    if (hide != !_rankVisible) {
      setState(() => _rankVisible = !hide);
    }
  }

  String _typeOf(int tab) => switch (tab) {
    0 => 'xiaoyuan',
    1 => 'comic',
    3 => 'vip',
    _ => 'comic',
  };

  Future<void> _loadTab(
    int tab, {
    bool more = false,
    bool force = false,
  }) async {
    if (tab == 2) return _loadCategory(more: more, force: force);
    if (_loading[tab] == true) return;
    if (!more) {
      if (!force && (_items[tab]?.isNotEmpty ?? false)) return;
      _page[tab] = 0;
      _hasMore[tab] = true;
      _error[tab] = null;
    } else if (_hasMore[tab] != true) {
      return;
    }
    setState(() => _loading[tab] = true);
    try {
      final next = (_page[tab] ?? 0) + 1;
      final res = await _api.homeList(
        type: _typeOf(tab),
        rank: tab == 1 ? _rank : 0,
        page: next,
      );
      if (!mounted) return;
      setState(() {
        final list = more ? [...?_items[tab], ...res.list] : res.list;
        _items[tab] = list;
        _page[tab] = next;
        _loading[tab] = false;
        _hasMore[tab] = res.list.isNotEmpty && next < 20;
        _error[tab] = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading[tab] = false;
        _error[tab] = e;
      });
    }
  }

  Future<void> _loadCategory({bool more = false, bool force = false}) async {
    if (_categoryLoading) return;
    if (!more && !force && _categoryPage > 0) return;
    if (more && _categoryItems.length >= _categoryTotal && _categoryTotal > 0) {
      return;
    }
    setState(() => _categoryLoading = true);
    try {
      final next = more ? _categoryPage + 1 : 1;
      final res = await _api.categoryList(tag: _tag, page: next);
      if (!mounted) return;
      setState(() {
        if (more) {
          _categoryItems.addAll(res.list);
        } else {
          _categoryItems
            ..clear()
            ..addAll(res.list);
        }
        _categoryPage = next;
        _categoryTotal = res.total;
        _categoryLoading = false;
        _categoryError = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _categoryLoading = false;
        _categoryError = e;
      });
    }
  }

  void _selectTab(int tab) {
    if (_tab == tab) return;
    HapticFeedback.selectionClick();
    setState(() => _tab = tab);
    _pageController ??= PageController(initialPage: _tab);
    _pageController!.animateToPage(
      tab,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );
    _loadTab(tab);
  }

  void _selectTag(String slug) {
    if (_tag == slug) return;
    setState(() {
      _tag = slug;
      _categoryItems.clear();
      _categoryPage = 0;
      _categoryTotal = 0;
    });
    _loadCategory(force: true);
  }

  void _selectRank(int rank) {
    if (_rank == rank) return;
    setState(() {
      _rank = rank;
      _items[1] = <Comic>[];
      _page[1] = 0;
      _hasMore[1] = true;
    });
    _loadTab(1, force: true);
  }

  void _openComic(Comic comic) {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => ComicDetailPage(comicId: comic.id)),
    );
  }

  @override
  Widget build(BuildContext context) {
    _pageController ??= PageController(initialPage: _tab);
    return Scaffold(
      backgroundColor: CopyStyle.pageBg(context),
      body: Column(
        children: [
          _header(),
          _tabBar(),
          Expanded(
            child: PageView(
              controller: _pageController,
              physics: const BouncingScrollPhysics(),
              onPageChanged: (i) {
                if (_tab != i) {
                  HapticFeedback.selectionClick();
                  setState(() => _tab = i);
                }
                _loadTab(i);
              },
              children: [
                _gridPage(0),
                _gridPage(1),
                _categoryPageWidget(),
                _gridPage(3),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _header() {
    final top = MediaQuery.of(context).padding.top;
    return Container(
      padding: EdgeInsets.fromLTRB(CopyStyle.hPad, top + 10, CopyStyle.hPad, 8),
      decoration: const BoxDecoration(gradient: CopyStyle.headerGradient),
      child: Row(
        children: [
          const Spacer(),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () =>
                Navigator.of(context).push(copyFadeRoute(const SearchPage())),
            child: Container(
              height: 32,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                color: CopyStyle.buttonBg,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: CopyStyle.buttonBorder),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.search,
                    size: 16,
                    color: CopyStyle.subColor(context),
                  ),
                  const SizedBox(width: 5),
                  Text(
                    '搜索漫画',
                    style: TextStyle(
                      fontSize: 12,
                      color: CopyStyle.subColor(context),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _tabBar() {
    return Container(
      color: Colors.white,
      child: LayoutBuilder(
        builder: (context, box) {
          final w = box.maxWidth / _titles.length;
          const bar = 22.0;
          return SizedBox(
            height: 44,
            child: Stack(
              children: [
                Row(
                  children: [
                    for (var i = 0; i < _titles.length; i++)
                      Expanded(child: _tabItem(i)),
                  ],
                ),
                AnimatedPositioned(
                  duration: const Duration(milliseconds: 240),
                  curve: Curves.easeOutCubic,
                  left: w * _tab + (w - bar) / 2,
                  bottom: 5,
                  width: bar,
                  height: 2.5,
                  child: Container(
                    decoration: BoxDecoration(
                      color: CopyStyle.brand,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _tabItem(int index) {
    final selected = _tab == index;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _selectTab(index),
      child: Center(
        child: AnimatedDefaultTextStyle(
          duration: const Duration(milliseconds: 200),
          style: TextStyle(
            fontSize: selected ? 14.5 : 13,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w400,
            color: selected
                ? CopyStyle.titleColor(context)
                : CopyStyle.subColor(context),
          ),
          child: Text(_titles[index]),
        ),
      ),
    );
  }

  Widget _gridPage(int tab) {
    final list = _items[tab] ?? const <Comic>[];
    final error = _error[tab];
    final scroll = _scrolls[tab]!;
    if (list.isEmpty && _loading[tab] != true && error != null) {
      return CopyErrorHint(
        message: '加载失败：$error',
        onRetry: () => _loadTab(tab, force: true),
      );
    }
    return RefreshIndicator(
      onRefresh: () => _loadTab(tab, force: true),
      child: Column(
        children: [
          if (tab == 1)
            AnimatedSize(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOut,
              child: _rankVisible
                  ? _rankBar()
                  : const SizedBox(width: double.infinity),
            ),
          Expanded(
            child: list.isEmpty && _loading[tab] == true
                ? const Center(child: CircularProgressIndicator())
                : GridView.builder(
                    controller: scroll,
                    physics: const BouncingScrollPhysics(
                      parent: AlwaysScrollableScrollPhysics(),
                    ),
                    padding: const EdgeInsets.all(CopyStyle.hPad),
                    gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 3,
                          mainAxisSpacing: CopyStyle.gridGap,
                          crossAxisSpacing: CopyStyle.gridGap,
                          childAspectRatio: 0.58,
                        ),
                    itemCount: list.length + (_loading[tab] == true ? 1 : 0),
                    itemBuilder: (_, i) {
                      if (i >= list.length) {
                        return const Center(
                          child: SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        );
                      }
                      return CopyComicTile(
                        comic: list[i],
                        onTap: () => _openComic(list[i]),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _rankBar() {
    const labels = ['总榜', '月榜', '日榜'];
    return Padding(
      padding: const EdgeInsets.fromLTRB(CopyStyle.hPad, 10, CopyStyle.hPad, 0),
      child: Row(
        children: [
          for (var i = 0; i < labels.length; i++) ...[
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _selectRank(i),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                height: 28,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: _rank == i
                      ? CopyStyle.brand.withValues(alpha: 0.08)
                      : CopyStyle.buttonBg,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: _rank == i
                        ? CopyStyle.brand
                        : CopyStyle.buttonBorder,
                  ),
                ),
                child: Text(
                  labels[i],
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: _rank == i ? FontWeight.w600 : FontWeight.w400,
                    color: _rank == i
                        ? CopyStyle.titleColor(context)
                        : CopyStyle.subColor(context),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
          ],
        ],
      ),
    );
  }

  Widget _categoryPageWidget() {
    return RefreshIndicator(
      onRefresh: () => _loadCategory(force: true),
      child: NotificationListener<ScrollNotification>(
        onNotification: (n) {
          if (n.metrics.pixels >= n.metrics.maxScrollExtent - 320) {
            _loadCategory(more: true);
          }
          return false;
        },
        child: ListView(
          physics: const BouncingScrollPhysics(
            parent: AlwaysScrollableScrollPhysics(),
          ),
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            const CopySectionHeader(title: '分类标签'),
            _tagWrap(),
            CopySectionHeader(
              dense: true,
              title: '最新更新',
              trailing: _tag.isEmpty
                  ? null
                  : Text(
                      MwbTag.all
                          .firstWhere(
                            (t) => t.slug == _tag,
                            orElse: () => const MwbTag('', ''),
                          )
                          .label,
                      style: TextStyle(
                        fontSize: 12,
                        color: CopyStyle.subColor(context),
                      ),
                    ),
            ),
            _categoryGrid(),
          ],
        ),
      ),
    );
  }

  Widget _tagWrap() {
    final tags = [const MwbTag('全部', ''), ...MwbTag.all];
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: CopyStyle.hPad),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final tag in tags)
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _selectTag(tag.slug),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: _tag == tag.slug
                      ? CopyStyle.brand
                      : CopyStyle.buttonBg,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: _tag == tag.slug
                        ? CopyStyle.brand
                        : CopyStyle.buttonBorder,
                  ),
                ),
                child: Text(
                  tag.label.isEmpty ? '全部' : tag.label,
                  style: TextStyle(
                    fontSize: 12,
                    color: _tag == tag.slug
                        ? Colors.white
                        : CopyStyle.titleColor(context),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _categoryGrid() {
    if (_categoryItems.isEmpty && _categoryLoading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 40),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (_categoryItems.isEmpty && _categoryError != null) {
      return CopyErrorHint(
        message: '加载失败：$_categoryError',
        onRetry: () => _loadCategory(force: true),
      );
    }
    if (_categoryItems.isEmpty) {
      return const CopyEmptyHint(text: '这个分类暂时没有内容');
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: CopyStyle.hPad),
      child: GridView.builder(
        shrinkWrap: true,
        // 不加这两行时，嵌套的 GridView 会被当成 primary 滚动视图，
        // 自动吃一遍 MediaQuery 的安全区 padding，标题和封面之间就空出一大块
        primary: false,
        padding: EdgeInsets.zero,
        physics: const NeverScrollableScrollPhysics(),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 3,
          mainAxisSpacing: CopyStyle.gridGap,
          crossAxisSpacing: CopyStyle.gridGap,
          childAspectRatio: 0.58,
        ),
        itemCount: _categoryItems.length + (_categoryLoading ? 1 : 0),
        itemBuilder: (_, i) {
          if (i >= _categoryItems.length) {
            return const Center(
              child: SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            );
          }
          return CopyComicTile(
            comic: _categoryItems[i],
            onTap: () => _openComic(_categoryItems[i]),
          );
        },
      ),
    );
  }
}
