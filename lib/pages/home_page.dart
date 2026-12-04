import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/mwb_api.dart';
import '../api/mwb_models.dart';
import '../theme/copy_theme.dart';
import '../widgets/copy_widgets.dart';
import 'comic_detail_page.dart';
import 'search_page.dart';

/// 顶部四个栏目：热门收藏 / 热门榜单 / 分类 / 最新完整版。
class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  static const _titles = ['热门收藏', '热门榜单', '分类', '最新完整版'];

  final _api = MwbApi.instance;
  final _scroll = ScrollController();

  int _tab = 0;
  int _rank = 0;

  /// 每个栏目的数据：首页接口每页只有 6 条，最多 20 页。
  final Map<int, List<Comic>> _items = {0: <Comic>[], 1: <Comic>[], 3: <Comic>[]};
  final Map<int, int> _page = {0: 0, 1: 0, 3: 0};
  final Map<int, bool> _loading = {0: false, 1: false, 3: false};
  final Map<int, bool> _hasMore = {0: true, 1: true, 3: true};
  final Map<int, Object?> _error = {};

  /// 分类页：选中的标签 + 「最新更新」列表。
  String _tag = '';
  final List<Comic> _categoryItems = <Comic>[];
  int _categoryPage = 0;
  int _categoryTotal = 0;
  bool _categoryLoading = false;
  Object? _categoryError;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    _loadTab(0);
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    if (_scroll.position.pixels >= _scroll.position.maxScrollExtent - 320) {
      if (_tab == 2) {
        _loadCategory(more: true);
      } else {
        _loadTab(_tab, more: true);
      }
    }
  }

  String _typeOf(int tab) => switch (tab) {
    0 => 'xiaoyuan',
    1 => 'comic',
    3 => 'gufeng',
    _ => 'comic',
  };

  Future<void> _loadTab(int tab, {bool more = false, bool force = false}) async {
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
    if (_scroll.hasClients) _scroll.jumpTo(0);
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
    return Scaffold(
      backgroundColor: CopyStyle.pageBg(context),
      body: Column(
        children: [
          _header(),
          _tabBar(),
          Expanded(child: _body()),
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
          const Text(
            '漫屋',
            style: TextStyle(
              fontSize: 19,
              fontWeight: FontWeight.w800,
              color: Colors.white,
              letterSpacing: 1,
            ),
          ),
          const Spacer(),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const SearchPage()),
            ),
            child: Container(
              height: 32,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.18),
                borderRadius: BorderRadius.circular(16),
              ),
              child: const Row(
                children: [
                  Icon(Icons.search, size: 16, color: Colors.white),
                  SizedBox(width: 5),
                  Text(
                    '搜索漫画',
                    style: TextStyle(fontSize: 12, color: Colors.white),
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
      color: CopyStyle.headerGradient.colors.last,
      padding: const EdgeInsets.only(bottom: 2),
      child: SizedBox(
        height: 44,
        child: Row(
          children: [
            for (var i = 0; i < _titles.length; i++)
              Expanded(child: _tabItem(i)),
          ],
        ),
      ),
    );
  }

  Widget _tabItem(int index) {
    final selected = _tab == index;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _selectTab(index),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            _titles[index],
            style: TextStyle(
              fontSize: selected ? 14 : 13,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w400,
              color: selected ? Colors.white : Colors.white70,
            ),
          ),
          const SizedBox(height: 5),
          AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            height: 2.5,
            width: selected ? 22 : 0,
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ],
      ),
    );
  }

  Widget _body() {
    if (_tab == 2) {
      return RefreshIndicator(
        onRefresh: () => _loadCategory(force: true),
        child: ListView(
          controller: _scroll,
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            const CopySectionHeader(title: '分类标签'),
            _tagWrap(),
            CopySectionHeader(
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
      );
    }
    final list = _items[_tab] ?? const <Comic>[];
    final error = _error[_tab];
    if (list.isEmpty && _loading[_tab] != true && error != null) {
      return CopyErrorHint(
        message: '加载失败：$error',
        onRetry: () => _loadTab(_tab, force: true),
      );
    }
    return RefreshIndicator(
      onRefresh: () => _loadTab(_tab, force: true),
      child: Column(
        children: [
          if (_tab == 1) _rankBar(),
          Expanded(
            child: list.isEmpty && _loading[_tab] == true
                ? const Center(child: CircularProgressIndicator())
                : GridView.builder(
                    controller: _scroll,
                    padding: const EdgeInsets.all(CopyStyle.hPad),
                    gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 3,
                          mainAxisSpacing: CopyStyle.gridGap,
                          crossAxisSpacing: CopyStyle.gridGap,
                          childAspectRatio: 0.54,
                        ),
                    itemCount: list.length + (_loading[_tab] == true ? 1 : 0),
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
              child: Container(
                height: 28,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: _rank == i
                      ? CopyStyle.brand.withValues(alpha: 0.14)
                      : CopyStyle.chipBg(context),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: _rank == i ? CopyStyle.brand : Colors.transparent,
                  ),
                ),
                child: Text(
                  labels[i],
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: _rank == i
                        ? FontWeight.w600
                        : FontWeight.w400,
                    color: _rank == i
                        ? CopyStyle.brandDeep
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
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: _tag == tag.slug
                      ? CopyStyle.brand
                      : CopyStyle.chipBg(context),
                  borderRadius: BorderRadius.circular(14),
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
        physics: const NeverScrollableScrollPhysics(),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 3,
          mainAxisSpacing: CopyStyle.gridGap,
          crossAxisSpacing: CopyStyle.gridGap,
          childAspectRatio: 0.54,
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
