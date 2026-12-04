import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/mwb_api.dart';
import '../api/mwb_models.dart';
import '../offline/offline_store.dart';
import '../theme/copy_theme.dart';
import '../widgets/mwb_image.dart';

/// 竖屏条漫阅读器：整话图片竖向滚动 + 上下话切换。
///
/// 缓存过的话直接读本地文件，没网也能看。
/// 上下两条栏默认贴边显示，往下阅读时自动收起，轻点画面可随时唤出/隐藏。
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
    } catch (_) {}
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
  late int _index = widget.index;
  List<String> _pages = const [];
  bool _loading = true;
  Object? _error;
  bool _fromCache = false;
  bool _barsVisible = true;
  double _progress = 0;
  double _lastPixels = 0;

  @override
  void initState() {
    super.initState();
    OfflineStore.instance.init();
    _scroll.addListener(_onScroll);
    _loadChapter();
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

  Chapter get _chapter => widget.chapters[_index];

  void _onScroll() {
    if (!_scroll.hasClients) return;
    final pos = _scroll.position;
    final max = pos.maxScrollExtent;
    final p = max <= 0 ? 1.0 : (pos.pixels / max).clamp(0.0, 1.0);
    if ((p - _progress).abs() > 0.01) {
      setState(() => _progress = p);
    }
    // 往下滚 60px 以上自动收起上下栏，避免挡内容
    if (pos.pixels > _lastPixels + 60 && _barsVisible) {
      setState(() => _barsVisible = false);
      _lastPixels = pos.pixels;
    } else if (pos.pixels < _lastPixels - 60) {
      _lastPixels = pos.pixels;
    }
  }

  Future<void> _loadChapter() async {
    setState(() {
      _loading = true;
      _error = null;
      _pages = const [];
      _progress = 0;
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
    final chapter = _chapter;
    try {
      final local = await OfflineStore.instance.localPages(
        widget.comic.id,
        chapter.uuid,
      );
      if (local != null && local.isNotEmpty) {
        if (!mounted) return;
        setState(() {
          _pages = local;
          _fromCache = true;
          _loading = false;
        });
        _prefetch();
        unawaited(ReaderPage.saveProgress(widget.comic.id, chapter.uuid));
        return;
      }
      final detail = await MwbApi.instance.chapterRetry(
        widget.comic.id,
        chapter.uuid,
        comicName: widget.comic.title,
        chapterName: chapter.name,
        index: chapter.index,
      );
      if (!mounted) return;
      setState(() {
        _pages = detail.contents;
        _fromCache = false;
        _loading = false;
      });
      if (_pages.isEmpty) {
        setState(() => _error = '这一话没有可用图片');
      } else {
        unawaited(ReaderPage.saveProgress(widget.comic.id, chapter.uuid));
        _prefetch();
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e;
      });
    }
  }

  /// 预先解码后面两张，滚动时不会一片白。
  void _prefetch() {
    for (var i = 1; i <= 2; i++) {
      final idx = i;
      if (idx >= _pages.length) break;
      final src = _pages[idx];
      if (src.startsWith('/')) continue;
      unawaited(precacheImage(MwbImage(src), context).catchError((_) {}));
    }
  }

  void _go(int delta) {
    final next = _index + delta;
    if (next < 0 || next >= widget.chapters.length) return;
    setState(() => _index = next);
    _loadChapter();
  }

  @override
  Widget build(BuildContext context) {
    final name = _chapter.name.isEmpty ? '第${_index + 1}话' : _chapter.name;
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
          // 顶部栏：收起后整体上移出屏
          AnimatedPositioned(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOut,
            top: _barsVisible ? 0 : -(top + 62),
            left: 0,
            right: 0,
            child: _topBar(name, top),
          ),
          // 底部栏：收起后整体下移出屏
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
    if (_error != null) {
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
              onPressed: _loadChapter,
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
      itemCount: _pages.length,
      itemBuilder: (_, i) => _readerImage(_pages[i], i),
    );
  }

  Widget _topBar(String name, double top) {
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
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 11, color: Colors.white70),
                  ),
                ],
              ),
            ),
            if (_fromCache)
              const Padding(
                padding: EdgeInsets.only(right: 4),
                child: Icon(Icons.offline_pin, size: 16, color: Colors.white70),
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
    final percent = (_progress * 100).round();
    final current = _pages.isEmpty ? 0 : (_progress * _pages.length).ceil();
    final total = _pages.length;
    return Container(
      padding: EdgeInsets.fromLTRB(14, 0, 8, bottom),
      color: Colors.black.withValues(alpha: 0.88),
      child: SizedBox(
        height: 52,
        child: Row(
          children: [
            // 左下角阅读进度
            SizedBox(
              width: 78,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    total <= 0 ? '— / —' : '$current/$total',
                    style: const TextStyle(
                      fontSize: 11,
                      color: Colors.white70,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                  const SizedBox(height: 4),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(1),
                    child: LinearProgressIndicator(
                      value: _progress,
                      minHeight: 2.5,
                      backgroundColor: Colors.white24,
                      valueColor: const AlwaysStoppedAnimation<Color>(
                        Colors.white70,
                      ),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '$percent%',
                    style: const TextStyle(fontSize: 9, color: Colors.white38),
                  ),
                ],
              ),
            ),
            const Spacer(),
            _navButton('上一话', _index > 0, () => _go(-1)),
            const SizedBox(width: 8),
            _navButton('下一话', _index < widget.chapters.length - 1, () {
              _go(1);
            }),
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
                  setState(() => _index = i);
                  _loadChapter();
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
