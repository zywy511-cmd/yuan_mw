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
  int _pageSize = 1;

  @override
  void initState() {
    super.initState();
    OfflineStore.instance.init();
    _loadChapter();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Chapter get _chapter => widget.chapters[_index];

  Future<void> _loadChapter() async {
    setState(() {
      _loading = true;
      _error = null;
      _pages = const [];
      _pageSize = 1;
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
      final idx = _pageSize - 1 + i;
      if (idx >= _pages.length) break;
      final src = _pages[idx];
      if (src.startsWith('/')) continue;
      unawaited(
        precacheImage(MwbImage(src), context).catchError((_) {}),
      );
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
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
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
        actions: [
          if (_fromCache)
            const Padding(
              padding: EdgeInsets.only(right: 10),
              child: Center(
                child: Icon(Icons.offline_pin, size: 16, color: Colors.white70),
              ),
            ),
        ],
      ),
      body: _loading
          ? const Center(
              child: CircularProgressIndicator(color: Colors.white70),
            )
          : _error != null
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 32),
                    child: Text(
                      '加载失败：$_error',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 13,
                        color: Colors.white70,
                      ),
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
            )
          : ListView.builder(
              controller: _scroll,
              itemCount: _pages.length,
              itemBuilder: (_, i) {
                final src = _pages[i];
                return _readerImage(src, i);
              },
            ),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Container(
          height: 48,
          color: const Color(0xFF111111),
          child: Row(
            children: [
              Expanded(
                child: TextButton(
                  onPressed: _index > 0 ? () => _go(-1) : null,
                  child: Text(
                    '上一话',
                    style: TextStyle(
                      fontSize: 13,
                      color: _index > 0 ? Colors.white : Colors.white30,
                    ),
                  ),
                ),
              ),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => _showChapters(),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: Text(
                    '${_index + 1}/${widget.chapters.length}',
                    style: const TextStyle(fontSize: 12, color: Colors.white70),
                  ),
                ),
              ),
              Expanded(
                child: TextButton(
                  onPressed: _index < widget.chapters.length - 1
                      ? () => _go(1)
                      : null,
                  child: Text(
                    '下一话',
                    style: TextStyle(
                      fontSize: 13,
                      color: _index < widget.chapters.length - 1
                          ? Colors.white
                          : Colors.white30,
                    ),
                  ),
                ),
              ),
            ],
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
                    color: selected ? CopyStyle.brand : Colors.white70,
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
