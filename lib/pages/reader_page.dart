import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/mwb_api.dart';
import '../api/mwb_models.dart';
import '../offline/offline_store.dart';
import '../theme/copy_theme.dart';
import '../widgets/mwb_image.dart';

/// 阅读器里的一条内容：一页图，或两话之间的「下一话」分隔。
class _Entry {
  const _Entry.page(this.chapterIndex, this.pageIndex, this.url)
    : divider = false;
  const _Entry.divider(this.chapterIndex)
    : pageIndex = 0,
      url = '',
      divider = true;

  final int chapterIndex;
  final int pageIndex;
  final String url;
  final bool divider;
}

/// 竖屏条漫阅读器：整话图片竖向滚动，滚到底自动续接下一话。
///
/// 缓存过的话直接读本地文件，没网也能看。
/// 上下两条栏贴边显示、阅读时自动收起，轻点画面可唤出；
/// 左下角阅读进度始终可见，即使上下栏收起也不消失。
class ReaderPage extends StatefulWidget {
  const ReaderPage({
    super.key,
    required this.comic,
    required this.chapters,
    required this.index,
  });

  final Comic comic;
  final List<Chapter> chapters;
  final int index;

  /// 上次读到哪一话（按漫画 id 记在本地）。
  static Future<void> saveProgress(String comicId, String chapterId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('mwb_read_$comicId', chapterId);
      final ids = prefs.getStringList('mwb_read_ids_$comicId') ?? <String>[];
      if (!ids.contains(chapterId)) {
        ids.add(chapterId);
        await prefs.setStringList('mwb_read_ids_$comicId', ids);
      }
    } catch (_) {}
  }

  static Future<Set<String>> loadReadChapters(String comicId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return (prefs.getStringList('mwb_read_ids_$comicId') ?? <String>[])
          .toSet();
    } catch (_) {
      return <String>{};
    }
  }

  static Future<String> loadProgress(String comicId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString('mwb_read_$comicId') ?? '';
    } catch (_) {
      return '';
    }
  }

  @override
  State<ReaderPage> createState() => _ReaderPageState();
}

class _ReaderPageState extends State<ReaderPage> {
  final _scroll = ScrollController();
  final List<_Entry> _entries = <_Entry>[];

  /// 已经发起过预解码的图片地址，避免重复请求。
  final Set<String> _prefetched = <String>{};
  final Map<int, GlobalKey> _dividerKeys = <int, GlobalKey>{};
  final Map<int, GlobalKey> _pageKeys = <int, GlobalKey>{};

  /// 当前话读到第几页 / 这一话共几页（按屏幕上真实的页位置算，换话后也准）。
  int _pageNo = 1;
  int _pageCount = 1;

  GlobalKey _pageKey(int i) => _pageKeys.putIfAbsent(i, () => GlobalKey());

  int _startIndex = 0;
  int _lastLoaded = 0;
  int _index = 0;
  bool _loading = true;
  bool _loadingNext = false;
  bool _barsVisible = true;
  String _error = '';
  double _lastPixels = 0;
  int _loadToken = 0;

  /// 每一话在整条列表里的起始像素位置（靠分隔条的全局坐标测出来），
  /// 用它可以算出「当前这一话」的阅读进度，而不是整条列表的进度。
  final Map<int, double> _chapterStarts = <int, double>{};

  @override
  void initState() {
    super.initState();
    OfflineStore.instance.init();
    _scroll.addListener(_onScroll);
    _loadFrom(widget.index);
    // 进入后先给 1.6 秒看标题，再自动收起上下栏
    Timer(const Duration(milliseconds: 1600), () {
      if (mounted && _barsVisible) setState(() => _barsVisible = false);
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Chapter _chapterAt(int i) => widget.chapters[i];

  String get _chapterName {
    final c = _chapterAt(_index);
    return c.name.isEmpty ? '第${_index + 1}话' : c.name;
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    final pos = _scroll.position;
    // 往下滚 60px 以上自动收起上下栏
    if (pos.pixels > _lastPixels + 60 && _barsVisible) {
      setState(() => _barsVisible = false);
      _lastPixels = pos.pixels;
    } else if (pos.pixels < _lastPixels - 60) {
      _lastPixels = pos.pixels;
    }
    // 快到底了就把下一话接上来
    if (pos.maxScrollExtent - pos.pixels < 700 && !_loadingNext) {
      _appendNext();
    }
    _syncCurrentChapter(MediaQuery.of(context).size.height);
    _updatePage();
  }

  /// 用屏幕上真实页的位置算「当前第几页 / 共几页」。
  ///
  /// 不再依赖章节像素区间，所以换话、追加下一话、快滑都准确。
  void _updatePage() {
    if (!mounted) return;
    final topInset = MediaQuery.of(context).padding.top + 40;
    final total = _entries
        .where((e) => !e.divider && e.chapterIndex == _index)
        .length;
    if (total == 0) return;
    var seen = 0;
    var page = 1;
    var cursorChapter = -1;
    for (var i = 0; i < _entries.length; i++) {
      final e = _entries[i];
      if (e.divider || e.chapterIndex != _index) continue;
      seen++;
      final ctx = _pageKeys[i]?.currentContext;
      if (ctx == null) continue;
      final box = ctx.findRenderObject();
      if (box is! RenderBox || !box.attached) continue;
      cursorChapter = _index;
      final dy = box.localToGlobal(Offset.zero).dy;
      if (dy <= topInset) page = seen;
    }
    if (cursorChapter != _index) {
      // 这一话还没页在屏幕上，保留上一次的页码
      return;
    }
    if (page != _pageNo || total != _pageCount) {
      setState(() {
        _pageNo = page;
        _pageCount = total;
      });
    }
  }

  /// 根据「下一话」分隔条的位置，判断当前正在读第几话。
  void _syncCurrentChapter(double screenHeight) {
    var cur = _startIndex;
    final pixels = _scroll.hasClients ? _scroll.position.pixels : 0.0;
    for (final e in _dividerKeys.entries) {
      final ctx = e.value.currentContext;
      if (ctx == null) continue;
      final box = ctx.findRenderObject();
      if (box is! RenderBox) continue;
      final dy = box.localToGlobal(Offset.zero).dy;
      _chapterStarts[e.key] = pixels + dy;
      if (dy <= screenHeight * 0.55) cur = math.max(cur, e.key);
    }
    if (cur != _index) {
      setState(() {
        _index = cur;
        _pageNo = 1;
      });
      unawaited(ReaderPage.saveProgress(widget.comic.id, _chapterAt(cur).uuid));
    }
  }

  Future<List<String>> _fetchPages(int i) async {
    final chapter = _chapterAt(i);
    final local = await OfflineStore.instance.localPages(
      widget.comic.id,
      chapter.uuid,
    );
    if (local != null && local.isNotEmpty) return local;
    final detail = await MwbApi.instance.chapterRetry(
      widget.comic.id,
      chapter.uuid,
      comicName: widget.comic.title,
      chapterName: chapter.name,
      index: chapter.index,
    );
    return detail.contents;
  }

  Future<void> _loadFrom(int i) async {
    final token = ++_loadToken;
    setState(() {
      _loading = true;
      _error = '';
      _entries.clear();
      _dividerKeys.clear();
      _pageKeys.clear();
      _chapterStarts.clear();
      _pageNo = 1;
      _pageCount = 1;
      _startIndex = i;
      _lastLoaded = i;
      _index = i;
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
    try {
      final pages = await _fetchPages(i);
      if (!mounted || token != _loadToken) return;
      setState(() {
        _loading = false;
        for (var p = 0; p < pages.length; p++) {
          _entries.add(_Entry.page(i, p, pages[p]));
        }
        if (pages.isEmpty) _error = '这一话没有可用图片';
      });
      unawaited(ReaderPage.saveProgress(widget.comic.id, _chapterAt(i).uuid));
      _prefetchFrom(0);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _updatePage();
      });
      // 读完这一话时就把下一话拉好，滚到底直接接上，不再等加载
      unawaited(_appendNext());
    } catch (e) {
      if (!mounted || token != _loadToken) return;
      setState(() {
        _loading = false;
        _error = '$e';
      });
    }
  }

  /// 把下一话追加到当前列表末尾，中间插一条「下一话」分隔。
  Future<void> _appendNext() async {
    if (_loading || _loadingNext) return;
    if (_lastLoaded >= widget.chapters.length - 1) return;
    setState(() => _loadingNext = true);
    final k = _lastLoaded + 1;
    final start = _startIndex;
    try {
      final pages = await _fetchPages(k);
      // 期间如果切了话，这次结果作废
      if (!mounted || start != _startIndex) {
        if (mounted) setState(() => _loadingNext = false);
        return;
      }
      setState(() {
        _loadingNext = false;
        _dividerKeys[k] = GlobalKey();
        _entries.add(_Entry.divider(k));
        for (var p = 0; p < pages.length; p++) {
          _entries.add(_Entry.page(k, p, pages[p]));
        }
        _lastLoaded = k;
      });
      _prefetchFrom(_entries.length - pages.length);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _updatePage();
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadingNext = false);
    }
  }

  /// 预先解码后面 8 张，滚动时不会一片白。
  void _prefetchFrom(int start, {int count = 8}) {
    for (var i = start + 1; i <= start + count; i++) {
      if (i >= _entries.length) break;
      final entry = _entries[i];
      if (entry.divider) continue;
      final src = entry.url;
      if (src.startsWith('/')) continue;
      if (!_prefetched.add(src)) continue;
      unawaited(precacheImage(MwbImage(src), context).catchError((_) {}));
    }
  }

  void _prev() {
    if (_index <= 0) return;
    _loadFrom(_index - 1);
  }

  void _next() {
    final target = _index + 1;
    if (target >= widget.chapters.length) return;
    final key = _dividerKeys[target];
    final ctx = key?.currentContext;
    if (ctx != null && _scroll.hasClients) {
      final box = ctx.findRenderObject();
      if (box is RenderBox) {
        final topInset = MediaQuery.of(context).padding.top + 52;
        final dy = box.localToGlobal(Offset.zero).dy - topInset;
        final pos = _scroll.position;
        _scroll.animateTo(
          (pos.pixels + dy + 8).clamp(0.0, pos.maxScrollExtent),
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOutCubic,
        );
        return;
      }
    }
    _loadFrom(target);
  }

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.of(context).padding.top;
    final bottom = MediaQuery.of(context).padding.bottom;
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => setState(() => _barsVisible = !_barsVisible),
            child: _content(),
          ),
          AnimatedPositioned(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOut,
            top: _barsVisible ? 0 : -(top + 62),
            left: 0,
            right: 0,
            child: _topBar(top),
          ),
          // 左下角阅读进度：永远可见
          AnimatedPositioned(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOut,
            left: 12,
            bottom: _barsVisible ? bottom + 58 : bottom + 12,
            child: _progressPill(),
          ),
          AnimatedPositioned(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOut,
            bottom: _barsVisible ? 0 : -(bottom + 56),
            left: 0,
            right: 0,
            child: _bottomBar(bottom),
          ),
        ],
      ),
    );
  }

  Widget _content() {
    if (_loading) {
      return const Center(
        child: CircularProgressIndicator(color: Colors.white70),
      );
    }
    if (_error.isNotEmpty && _entries.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 32),
              child: Text(
                '加载失败：$_error',
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 13, color: Colors.white70),
              ),
            ),
            const SizedBox(height: 12),
            OutlinedButton(
              onPressed: () => _loadFrom(_startIndex),
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.white,
                side: const BorderSide(color: Colors.white54),
              ),
              child: const Text('重试'),
            ),
          ],
        ),
      );
    }
    return ListView.builder(
      controller: _scroll,
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      itemCount: _entries.length + (_hasMoreChapter ? 1 : 0),
      itemBuilder: (_, i) {
        if (i >= _entries.length) return _tail();
        final entry = _entries[i];
        if (entry.divider) return _divider(entry.chapterIndex);
        return Container(key: _pageKey(i), child: _readerImage(entry.url, i));
      },
    );
  }

  bool get _hasMoreChapter => _lastLoaded < widget.chapters.length - 1;

  /// 列表尾部：提示「上滑继续」或加载中。
  Widget _tail() {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _appendNext,
      child: Container(
        height: 72,
        alignment: Alignment.center,
        color: Colors.black,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (_loadingNext)
              const SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(
                  strokeWidth: 1.6,
                  color: Colors.white38,
                ),
              ),
            if (_loadingNext) const SizedBox(width: 8),
            Text(
              _loadingNext ? '正在加载下一话…' : '上滑继续阅读下一话',
              style: const TextStyle(fontSize: 12, color: Colors.white38),
            ),
          ],
        ),
      ),
    );
  }

  /// 两话之间的分隔：写着「下一话」。
  Widget _divider(int chapterIndex) {
    final c = _chapterAt(chapterIndex);
    final name = c.name.isEmpty ? '第${chapterIndex + 1}话' : c.name;
    return Container(
      key: _dividerKeys[chapterIndex],
      margin: const EdgeInsets.symmetric(vertical: 10),
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 24),
      color: const Color(0xFF111111),
      child: Column(
        children: [
          Row(
            children: [
              const Expanded(
                child: Divider(color: Colors.white24, thickness: 0.6),
              ),
              const SizedBox(width: 10),
              Text(
                '下一话',
                style: TextStyle(
                  fontSize: 12,
                  color: Colors.white.withValues(alpha: 0.55),
                ),
              ),
              const SizedBox(width: 10),
              const Expanded(
                child: Divider(color: Colors.white24, thickness: 0.6),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 13, color: Colors.white70),
          ),
        ],
      ),
    );
  }

  Widget _topBar(double top) {
    return Container(
      padding: EdgeInsets.only(top: top),
      color: Colors.black.withValues(alpha: 0.88),
      child: SizedBox(
        height: 52,
        child: Row(
          children: [
            IconButton(
              onPressed: () => Navigator.of(context).pop(),
              icon: const Icon(Icons.arrow_back_ios_new, size: 18),
              color: Colors.white,
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    widget.comic.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 14, color: Colors.white),
                  ),
                  Text(
                    _chapterName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 11, color: Colors.white70),
                  ),
                ],
              ),
            ),
            IconButton(
              onPressed: _showChapters,
              tooltip: '章节列表',
              icon: const Icon(Icons.list, size: 20),
              color: Colors.white,
            ),
          ],
        ),
      ),
    );
  }

  Widget _progressPill() {
    return IgnorePointer(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.55),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '$_pageNo',
              style: const TextStyle(
                fontSize: 11,
                color: Colors.white,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
            Text(
              '/$_pageCount',
              style: const TextStyle(
                fontSize: 11,
                color: Colors.white54,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _bottomBar(double bottom) {
    return Container(
      padding: EdgeInsets.fromLTRB(14, 0, 14, bottom),
      color: Colors.black.withValues(alpha: 0.88),
      child: SizedBox(
        height: 52,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            _navButton('上一话', _index > 0, _prev),
            const SizedBox(width: 8),
            _navButton('下一话', _index < widget.chapters.length - 1, _next),
          ],
        ),
      ),
    );
  }

  Widget _navButton(String label, bool enabled, VoidCallback onTap) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: enabled ? onTap : null,
      child: Container(
        height: 32,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: enabled ? 0.14 : 0.06),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12.5,
            color: enabled ? Colors.white : Colors.white30,
          ),
        ),
      ),
    );
  }

  Widget _readerImage(String src, int index) {
    // 每张图进入构建范围就顺手把后面 8 张解码好
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _prefetchFrom(index);
    });
    final provider = mwbSource(src);
    return Image(
      image: provider,
      fit: BoxFit.fitWidth,
      width: double.infinity,
      gaplessPlayback: true,
      errorBuilder: (_, _, _) => Container(
        height: 200,
        alignment: Alignment.center,
        color: const Color(0xFF1A1A1A),
        child: const Text(
          '图片加载失败',
          style: TextStyle(fontSize: 12, color: Colors.white54),
        ),
      ),
      frameBuilder: (_, child, frame, _) {
        if (frame == null) {
          return Container(
            height: index == 0 ? 500 : 300,
            color: const Color(0xFF111111),
          );
        }
        return child;
      },
    );
  }

  Future<void> _showChapters() async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF161616),
      builder: (ctx) => SafeArea(
        child: SizedBox(
          height: MediaQuery.of(ctx).size.height * 0.6,
          child: ListView.builder(
            itemCount: widget.chapters.length,
            itemBuilder: (_, i) {
              final c = widget.chapters[i];
              final selected = i == _index;
              return ListTile(
                dense: true,
                onTap: () {
                  Navigator.of(ctx).pop();
                  _loadFrom(i);
                },
                title: Text(
                  c.name.isEmpty ? '第${i + 1}话' : c.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    color: selected ? CopyStyle.brandLight : Colors.white70,
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}
