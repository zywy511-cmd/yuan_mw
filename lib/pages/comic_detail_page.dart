import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/mwb_api.dart';
import '../api/mwb_models.dart';
import '../offline/offline_store.dart';
import '../state/auth.dart';
import '../theme/copy_theme.dart';
import '../utils/favorites.dart';
import '../utils/view_history.dart';
import '../widgets/copy_widgets.dart';
import 'comments_page.dart';
import 'login_page.dart';
import 'reader_page.dart';

/// 漫画详情：封面信息 + 收藏 + 缓存 + 章节列表。
class ComicDetailPage extends StatefulWidget {
  const ComicDetailPage({super.key, required this.comicId, this.initial});

  final String comicId;
  final Comic? initial;

  @override
  State<ComicDetailPage> createState() => _ComicDetailPageState();
}

class _ComicDetailPageState extends State<ComicDetailPage> {
  final _api = MwbApi.instance;

  Comic? _comic;
  List<Chapter> _chapters = const [];
  bool _loading = true;
  bool _chaptersLoading = true;
  Object? _error;
  bool _favorite = false;
  bool _favoriteBusy = false;
  bool _showFullIntro = false;
  String _resumeChapterId = '';

  @override
  void initState() {
    super.initState();
    _comic = widget.initial;
    _loadResume();
    OfflineStore.instance.addListener(_onOffline);
    OfflineStore.instance.init();
    Auth.instance.addListener(_onAuth);
    _load();
  }

  @override
  void dispose() {
    OfflineStore.instance.removeListener(_onOffline);
    Auth.instance.removeListener(_onAuth);
    super.dispose();
  }

  Future<void> _loadResume() async {
    final id = await ReaderPage.loadProgress(widget.comicId);
    if (!mounted) return;
    setState(() => _resumeChapterId = id);
  }

  void _onOffline() {
    if (mounted) setState(() {});
  }

  void _onAuth() {
    if (mounted) {
      _favorite = false;
      _refreshFavorite();
    }
  }

  Future<void> _load() async {
    setState(() {
      _loading = _comic == null;
      _error = null;
    });
    try {
      final detail = await _api.comicDetail(widget.comicId);
      if (!mounted) return;
      setState(() {
        _comic = detail;
        _loading = false;
      });
      unawaited(ViewHistory.record(detail));
      _refreshFavorite();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = _comic == null ? e : null;
      });
    }
    _loadChapters();
  }

  Future<void> _loadChapters() async {
    setState(() => _chaptersLoading = true);
    try {
      final list = await _api.chapters(widget.comicId);
      if (!mounted) return;
      setState(() {
        _chapters = list;
        _chaptersLoading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _chaptersLoading = false);
    }
  }

  Future<void> _refreshFavorite() async {
    final on = await Favorites.contains(widget.comicId);
    if (mounted) setState(() => _favorite = on);
  }

  Future<void> _toggleFavorite() async {
    final comic = _comic;
    if (comic == null) return;
    if (!Auth.instance.loggedIn) {
      await _openLogin();
      return;
    }
    if (_favoriteBusy) return;
    setState(() => _favoriteBusy = true);
    try {
      final on = await Favorites.toggle(comic);
      if (!mounted) return;
      setState(() => _favorite = on);
      _toast(on ? '已加入收藏' : '已取消收藏');
    } catch (e) {
      if (mounted) _toast('$e');
    } finally {
      if (mounted) setState(() => _favoriteBusy = false);
    }
  }

  Future<void> _openLogin() async {
    await Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => const LoginPage()));
    if (mounted) _refreshFavorite();
  }

  void _toast(String text) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(text), duration: const Duration(seconds: 2)),
    );
  }

  static const _unlockKey = 'mwb_download_unlocked_v1';

  Future<void> _onDownloadPressed() async {
    if (_chapters.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    if (prefs.getBool(_unlockKey) == true) {
      _showDownloadOptions();
      return;
    }
    final controller = TextEditingController();
    String? error;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSt) => AlertDialog(
          title: const Text('输入密码', style: TextStyle(fontSize: 16)),
          content: TextField(
            controller: controller,
            autofocus: true,
            obscureText: true,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(hintText: '请输入下载密码', errorText: error),
            onSubmitted: (_) {
              if (controller.text.trim() == '333') {
                Navigator.of(ctx).pop(true);
              } else {
                setSt(() => error = '密码错误');
              }
            },
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () {
                if (controller.text.trim() == '333') {
                  Navigator.of(ctx).pop(true);
                } else {
                  setSt(() => error = '密码错误');
                }
              },
              child: const Text('确定'),
            ),
          ],
        ),
      ),
    );
    controller.dispose();
    if (!mounted) return;
    if (ok != true) return;
    await prefs.setBool(_unlockKey, true);
    if (!mounted) return;
    _showDownloadOptions();
  }

  void _showDownloadOptions() {
    if (_chapters.isEmpty) return;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: CopyStyle.sectionBg(context),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(12)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
              child: Row(
                children: [
                  Text(
                    '缓存 ${_chapters.length} 话',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: CopyStyle.titleColor(ctx),
                    ),
                  ),
                ],
              ),
            ),
            ListTile(
              dense: true,
              leading: const Icon(Icons.download_done, size: 20),
              title: const Text('全部缓存', style: TextStyle(fontSize: 14)),
              subtitle: Text(
                '把全部 ${_chapters.length} 话加入缓存队列',
                style: TextStyle(fontSize: 11, color: CopyStyle.subColor(ctx)),
              ),
              onTap: () {
                Navigator.of(ctx).pop();
                _cacheAll();
              },
            ),
            ListTile(
              dense: true,
              leading: const Icon(Icons.checklist, size: 20),
              title: const Text('选中下载', style: TextStyle(fontSize: 14)),
              subtitle: Text(
                '自己勾选要缓存的话',
                style: TextStyle(fontSize: 11, color: CopyStyle.subColor(ctx)),
              ),
              onTap: () {
                Navigator.of(ctx).pop();
                _selectChapters();
              },
            ),
            const SizedBox(height: 6),
          ],
        ),
      ),
    );
  }

  Future<void> _selectChapters() async {
    final comic = _comic;
    if (comic == null) return;
    final selected = <String>{};
    final confirmed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: CopyStyle.sectionBg(context),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(12)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => SizedBox(
          height: MediaQuery.of(ctx).size.height * 0.72,
          child: SafeArea(
            top: false,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
                  child: Row(
                    children: [
                      Text(
                        '选中下载',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: CopyStyle.titleColor(ctx),
                        ),
                      ),
                      const Spacer(),
                      TextButton(
                        onPressed: () => setSheet(() {
                          if (selected.length == _chapters.length) {
                            selected.clear();
                          } else {
                            selected
                              ..clear()
                              ..addAll(_chapters.map((c) => c.uuid));
                          }
                        }),
                        child: Text(
                          selected.length == _chapters.length ? '清空' : '全选',
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: ListView.builder(
                    itemCount: _chapters.length,
                    itemBuilder: (_, i) {
                      final c = _chapters[i];
                      final cached = OfflineStore.instance.isDownloaded(
                        comic.id,
                        c.uuid,
                      );
                      return CheckboxListTile(
                        dense: true,
                        value: selected.contains(c.uuid),
                        onChanged: cached
                            ? null
                            : (v) => setSheet(() {
                                if (v == true) {
                                  selected.add(c.uuid);
                                } else {
                                  selected.remove(c.uuid);
                                }
                              }),
                        controlAffinity: ListTileControlAffinity.leading,
                        title: Text(
                          c.name.isEmpty ? '第${i + 1}话' : c.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            color: cached
                                ? CopyStyle.subColor(ctx)
                                : CopyStyle.titleColor(ctx),
                          ),
                        ),
                        secondary: cached
                            ? Text(
                                '已缓存',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: CopyStyle.subColor(ctx),
                                ),
                              )
                            : null,
                      );
                    },
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                  child: SizedBox(
                    width: double.infinity,
                    height: 40,
                    child: FilledButton(
                      onPressed: selected.isEmpty
                          ? null
                          : () => Navigator.of(ctx).pop(true),
                      style: FilledButton.styleFrom(
                        backgroundColor: CopyStyle.brand,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                      child: Text(
                        '下载所选（${selected.length}）',
                        style: const TextStyle(fontSize: 13),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (confirmed != true || selected.isEmpty) return;
    final picked = _chapters.where((c) => selected.contains(c.uuid)).toList();
    OfflineStore.instance.enqueue(comic, picked);
    _toast('已加入缓存队列（${picked.length} 话）');
  }

  void _cacheAll() {
    final comic = _comic;
    if (comic == null || _chapters.isEmpty) return;
    OfflineStore.instance.enqueue(comic, _chapters);
    _toast('已加入缓存队列（${_chapters.length} 话）');
  }

  Future<void> _openReader(int index) async {
    final comic = _comic;
    if (comic == null || _chapters.isEmpty) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ReaderPage(
          comic: comic,
          chapters: _chapters,
          index: index.clamp(0, _chapters.length - 1),
        ),
      ),
    );
    // 从阅读器回来后刷新「读到哪一话」的标记
    await _loadResume();
  }

  @override
  Widget build(BuildContext context) {
    final comic = _comic;
    return Scaffold(
      backgroundColor: CopyStyle.pageBg(context),
      appBar: AppBar(
        title: const Text('漫画详情'),
        actions: [
          IconButton(
            onPressed: _favoriteBusy ? null : _toggleFavorite,
            tooltip: _favorite ? '取消收藏' : '收藏',
            icon: Icon(
              _favorite ? Icons.star : Icons.star_border,
              size: 22,
              color: _favorite
                  ? const Color(0xFFF0A020)
                  : CopyStyle.titleColor(context),
            ),
          ),
        ],
      ),
      body: _loading && comic == null
          ? const Center(child: CircularProgressIndicator())
          : _error != null && comic == null
          ? CopyErrorHint(message: '加载失败：$_error', onRetry: _load)
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: EdgeInsets.zero,
                children: [
                  _header(comic!),
                  _actionBar(comic),
                  _commentEntry(),
                  _tagSection(comic),
                  _intro(comic),
                  _chapterHeader(),
                  _chapterGrid(),
                  const SafeArea(top: false, child: SizedBox(height: 12)),
                ],
              ),
            ),
    );
  }

  Widget _header(Comic comic) {
    return Container(
      color: CopyStyle.sectionBg(context),
      padding: const EdgeInsets.all(CopyStyle.hPad),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 105,
            child: AspectRatio(
              aspectRatio: CopyStyle.coverAspect,
              child: CopyCover(url: comic.cover),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  comic.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 17,
                    height: 1.3,
                    fontWeight: FontWeight.w700,
                    color: CopyStyle.titleColor(context),
                  ),
                ),
                const SizedBox(height: 8),
                if (comic.author.isNotEmpty)
                  Text(
                    '作者：${comic.author}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: CopyStyle.subColor(context),
                    ),
                  ),
                if (comic.statusName.isNotEmpty || comic.views > 0) ...[
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      if (comic.statusName.isNotEmpty)
                        Container(
                          margin: const EdgeInsets.only(right: 8),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: CopyStyle.brand.withValues(alpha: 0.08),
                            borderRadius: BorderRadius.circular(3),
                          ),
                          child: Text(
                            comic.statusName,
                            style: TextStyle(
                              fontSize: 11,
                              color: CopyStyle.titleColor(context),
                            ),
                          ),
                        ),
                      if (comic.views > 0)
                        Text(
                          '收藏 ${copyFormatPopular(comic.likes)}',
                          style: TextStyle(
                            fontSize: 11,
                            color: CopyStyle.subColor(context),
                          ),
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: 6),
                if (comic.updatedAt > 0)
                  Text(
                    '更新：${copyFormatDate(comic.updatedAt.toString())}',
                    style: TextStyle(
                      fontSize: 11,
                      color: CopyStyle.subColor(context),
                    ),
                  ),
                if (comic.lastChapter.isNotEmpty)
                  Text(
                    '最新：${comic.lastChapter}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      color: CopyStyle.subColor(context),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _actionBar(Comic comic) {
    return Container(
      color: CopyStyle.sectionBg(context),
      padding: const EdgeInsets.fromLTRB(
        CopyStyle.hPad,
        0,
        CopyStyle.hPad,
        CopyStyle.hPad,
      ),
      child: Row(
        children: [
          Expanded(
            flex: 3,
            child: SizedBox(
              height: 38,
              child: OutlinedButton(
                onPressed: _chapters.isEmpty
                    ? null
                    : () => _openReader(_resumeIndex()),
                style: OutlinedButton.styleFrom(
                  backgroundColor: CopyStyle.buttonBg,
                  foregroundColor: CopyStyle.buttonText,
                  side: const BorderSide(color: CopyStyle.buttonBorder),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                child: Text(
                  _resumeChapterId.isNotEmpty ? '继续阅读' : '开始阅读',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ),
          if (kOfflineCacheEnabled) ...[
            const SizedBox(width: 8),
            Expanded(
              flex: 2,
              child: SizedBox(
                height: 38,
                child: OutlinedButton.icon(
                  onPressed: _chapters.isEmpty ? null : _onDownloadPressed,
                  style: OutlinedButton.styleFrom(
                    backgroundColor: CopyStyle.buttonBg,
                    foregroundColor: CopyStyle.buttonText,
                    side: const BorderSide(color: CopyStyle.buttonBorder),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                  icon: const Icon(Icons.download_outlined, size: 15),
                  label: const Text('下载', style: TextStyle(fontSize: 13)),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _commentEntry() {
    return Container(
      color: CopyStyle.sectionBg(context),
      padding: const EdgeInsets.fromLTRB(
        CopyStyle.hPad,
        0,
        CopyStyle.hPad,
        CopyStyle.hPad,
      ),
      child: SizedBox(
        height: 38,
        width: double.infinity,
        child: OutlinedButton.icon(
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => CommentsPage(
                comicId: widget.comicId,
                comicTitle: _comic?.title ?? '',
              ),
            ),
          ),
          style: OutlinedButton.styleFrom(
            backgroundColor: CopyStyle.buttonBg,
            foregroundColor: CopyStyle.buttonText,
            side: const BorderSide(color: CopyStyle.buttonBorder),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(4),
            ),
          ),
          icon: const Icon(Icons.chat_bubble_outline, size: 15),
          label: const Text('评论', style: TextStyle(fontSize: 13)),
        ),
      ),
    );
  }

  int _resumeIndex() {
    if (_resumeChapterId.isEmpty) return 0;
    final i = _chapters.indexWhere((c) => c.uuid == _resumeChapterId);
    return i < 0 ? 0 : i;
  }

  Widget _tagSection(Comic comic) {
    if (comic.tags.isEmpty) return const SizedBox.shrink();
    return Container(
      color: CopyStyle.sectionBg(context),
      padding: const EdgeInsets.fromLTRB(
        CopyStyle.hPad,
        0,
        CopyStyle.hPad,
        CopyStyle.hPad,
      ),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (final tag in comic.tags.take(_showFullIntro ? 60 : 12))
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: CopyStyle.chipBg(context),
                borderRadius: BorderRadius.circular(11),
              ),
              child: Text(
                tag,
                style: TextStyle(
                  fontSize: 11,
                  color: CopyStyle.subColor(context),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _intro(Comic comic) {
    if (comic.intro.trim().isEmpty) return const SizedBox.shrink();
    return Container(
      color: CopyStyle.sectionBg(context),
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(CopyStyle.hPad),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => setState(() => _showFullIntro = !_showFullIntro),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '简介',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: CopyStyle.titleColor(context),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  comic.intro.trim(),
                  maxLines: _showFullIntro ? null : 3,
                  overflow: _showFullIntro
                      ? TextOverflow.clip
                      : TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.55,
                    color: CopyStyle.subColor(context),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  _showFullIntro ? '收起' : '展开',
                  style: const TextStyle(fontSize: 11, color: CopyStyle.brand),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _chapterHeader() {
    return Container(
      margin: const EdgeInsets.only(top: 8),
      color: CopyStyle.sectionBg(context),
      padding: const EdgeInsets.fromLTRB(CopyStyle.hPad, 10, CopyStyle.hPad, 6),
      child: Row(
        children: [
          Text(
            '章节',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: CopyStyle.titleColor(context),
            ),
          ),
          const SizedBox(width: 6),
          Text(
            _chaptersLoading ? '加载中…' : '共 ${_chapters.length} 话',
            style: TextStyle(fontSize: 11, color: CopyStyle.subColor(context)),
          ),
        ],
      ),
    );
  }

  Widget _chapterGrid() {
    if (_chaptersLoading && _chapters.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 30),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (_chapters.isEmpty) {
      return const CopyEmptyHint(text: '还没有章节');
    }
    return Container(
      color: CopyStyle.sectionBg(context),
      padding: const EdgeInsets.fromLTRB(
        CopyStyle.hPad,
        2,
        CopyStyle.hPad,
        CopyStyle.hPad,
      ),
      child: GridView.builder(
        shrinkWrap: true,
        primary: false,
        physics: const NeverScrollableScrollPhysics(),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 2,
          mainAxisSpacing: 8,
          crossAxisSpacing: 8,
          childAspectRatio: 4.3,
        ),
        itemCount: _chapters.length,
        itemBuilder: (_, i) => _chapterBox(i),
      ),
    );
  }

  Widget _chapterBox(int i) {
    final chapter = _chapters[i];
    // 只给「最后读到的那一话」标绿，之前看过的不再标
    final read = chapter.uuid == _resumeChapterId;
    final cached = OfflineStore.instance.isDownloaded(
      widget.comicId,
      chapter.uuid,
    );
    return InkWell(
      onTap: () => _openReader(i),
      borderRadius: BorderRadius.circular(4),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(4),
          border: Border.all(
            color: read
                ? CopyStyle.readColor
                : CopyStyle.chapterBorder(context),
            width: read ? 1.1 : 1,
          ),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                chapter.name.isEmpty ? '第${i + 1}话' : chapter.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  color: read
                      ? CopyStyle.readColor
                      : CopyStyle.titleColor(context),
                ),
              ),
            ),
            if (cached)
              const Padding(
                padding: EdgeInsets.only(left: 4),
                child: Icon(
                  Icons.offline_pin,
                  size: 13,
                  color: CopyStyle.readColor,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
