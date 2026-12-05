import 'dart:async';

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
  final List<String> _preloadQueue = <String>[];
  bool _preloading = false;
  bool _ensuring = false;

  /// 左下角页码：用它驱动局部刷新，避免每次滚动都重建整个列表。
  final ValueNotifier<String> _pageText = ValueNotifier<String>('1/1');
  DateTime _lastStateAt = DateTime.fromMillisecondsSinceEpoch(0);
  Timer? _throttleTimer;
  final Map<int, GlobalKey> _dividerKeys = <int, GlobalKey>{};
  final Map<int, GlobalKey> _pageKeys = <int, GlobalKey>{};
  Timer? _refreshTimer;

  /// 当前话读到第几页 / 这一话共几页（按屏幕上真实的页位置算，换话后也准）。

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
    _refreshTimer?.cancel();
    _throttleTimer?.cancel();
    _pageText.dispose();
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
    if (pos.maxScrollExtent - pos.pixels < 900) {
      unawaited(_ensureAhead());
    }
    _refreshThrottled();
  }

  /// 滚动事件很密，状态计算按 120ms 节流，避免每帧遍历几百条。
  void _refreshThrottled() {
    final now = DateTime.now();
    if (now.difference(_lastStateAt).inMilliseconds >= 120) {
      _lastStateAt = now;
      _refreshReadingState();
      return;
    }
    if (!(_throttleTimer?.isActive ?? false)) {
      _throttleTimer = Timer(const Duration(milliseconds: 120), () {
        _lastStateAt = DateTime.now();
        if (mounted) _refreshReadingState();
      });
    }
  }

  /// 统一按屏幕上真实页的位置，一次算出「当前在第几话、第几页、共几页」。
  ///
  /// 不再依赖章节像素区间，也不再依赖分隔条是否还在渲染树里：
  /// 只要这一话有任意一页在屏幕上，就能算准，换话、追加、快滑都不会卡住。
  void _refreshReadingState() {
    if (!mounted) return;
    final topInset = MediaQuery.of(context).padding.top + 30;
    var chapter = -1;
    var page = 1;
    var counter = 0;
    var found = false;
    var firstVisible = -1;
    for (var i = 0; i < _entries.length; i++) {
      final e = _entries[i];
      if (e.divider) continue;
      if (e.chapterIndex != chapter) {
        chapter = e.chapterIndex;
        counter = 0;
      }
      counter++;
      final ctx = _pageKeys[i]?.currentContext;
      if (ctx == null) continue;
      final box = ctx.findRenderObject();
      if (box is! RenderBox || !box.attached) continue;
      final dy = box.localToGlobal(Offset.zero).dy;
      if (dy + box.size.height <= topInset) continue;
      if (dy > topInset) continue;
      page = counter;
      found = true;
      firstVisible = i;
      break;
    }
    if (!found || chapter < 0) return;
    var total = 0;
    for (final e in _entries) {
      if (!e.divider && e.chapterIndex == chapter) total++;
    }
    final count = total <= 0 ? 1 : total;
    final changedChapter = chapter != _index;
    if (changedChapter) {
      setState(() => _index = chapter);
    }
    final label = '$page/$count';
    if (label != _pageText.value) _pageText.value = label;
    if (firstVisible >= 0) _queuePreload(firstVisible, 4);
    if (changedChapter) {
      unawaited(
        ReaderPage.saveProgress(widget.comic.id, _chapterAt(chapter).uuid),
      );
      unawaited(_ensureAhead());
    }
  }

  /// 布局完成 / 动画结束后再补算一次，避免「切换后不滚动就一直不动」。
  void _scheduleRefresh() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _refreshReadingState();
    });
    _refreshTimer?.cancel();
    _refreshTimer = Timer(const Duration(milliseconds: 420), () {
      if (mounted) _refreshReadingState();
    });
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
      _pageText.value = '1/1';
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
      _queuePreload(-1, 3);
      _scheduleRefresh();
      // 读完这一话时就把后面的话拉好，滚到底直接接上，不再等加载
      unawaited(_ensureAhead());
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
      _queuePreload(_entries.length - pages.length - 1, 2);
      _scheduleRefresh();
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadingNext = false);
    }
  }

  /// 保持「当前正在读的这一话」后面至少 2 话已经拼好，滚到底不用等。
  Future<void> _ensureAhead() async {
    if (_loading || _ensuring) return;
    _ensuring = true;
    try {
      await _ensureAheadLoop();
    } finally {
      _ensuring = false;
    }
  }

  Future<void> _ensureAheadLoop() async {
    if (_loading) return;
    while (mounted) {
      if (_lastLoaded - _index >= 2) return;
      if (_lastLoaded >= widget.chapters.length - 1) return;
      final before = _lastLoaded;
      await _appendNext();
      if (!mounted || _lastLoaded == before) return;
    }
  }

  /// 串行预解码后面几张：同一时间只解一张，避免一次性解码把主线程压满。
  void _queuePreload(int fromIndex, int count) {
    for (var i = fromIndex + 1; i <= fromIndex + count; i++) {
      if (i >= _entries.length) break;
      final entry = _entries[i];
      if (entry.divider) continue;
      final src = entry.url;
      if (src.startsWith('/')) continue;
      if (!_prefetched.add(src)) continue;
      _preloadQueue.add(src);
    }
    unawaited(_pumpPreload());
  }

  Future<void> _pumpPreload() async {
    if (_preloading) return;
    _preloading = true;
    try {
      while (mounted && _preloadQueue.isNotEmpty) {
        final src = _preloadQueue.removeAt(0);
        if (!mounted) break;
        try {
          await precacheImage(_sizedProvider(src), context);
        } catch (_) {}
        await Future<void>.delayed(const Duration(milliseconds: 40));
      }
    } finally {
      _preloading = false;
    }
  }

  /// 和页面上实际画的图同一个 provider（按屏宽缩放），预解码才真正命中缓存。
  ImageProvider _sizedProvider(String src) {
    final w =
        (MediaQuery.of(context).size.width *
                MediaQuery.devicePixelRatioOf(context))
            .round();
    final p = mwbSource(src);
    return w > 0 ? ResizeImage(p, width: w) : p;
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
        _scroll
            .animateTo(
              (pos.pixels + dy + 8).clamp(0.0, pos.maxScrollExtent),
              duration: const Duration(milliseconds: 300),
              curve: Curves.easeOutCubic,
            )
            .whenComplete(() {
              if (mounted) _scheduleRefresh();
            });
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

  Widget _progressPill() {
    return IgnorePointer(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.55),
          borderRadius: BorderRadius.circular(10),
        ),
        child: ValueListenableBuilder<String>(
          valueListenable: _pageText,
          builder: (_, text, _) {
            final parts = text.split('/');
            return Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  parts.first,
                  style: const TextStyle(
                    fontSize: 11,
                    color: Colors.white,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
                Text(
                  '/${parts.length > 1 ? parts[1] : ''}',
                  style: const TextStyle(
                    fontSize: 11,
                    color: Colors.white54,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _readerImage(String src, int index) {
    // 按屏幕物理像素宽度解码：条漫原图往往上万像素高，全尺寸解码最掉帧
    final width = MediaQuery.of(context).size.width;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final cacheW = (width * dpr).round();
    final provider = mwbSource(src);
    return Image(
      image: cacheW > 0 ? ResizeImage(provider, width: cacheW) : provider,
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
