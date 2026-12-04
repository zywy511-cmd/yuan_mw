import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/mwb_api.dart';
import '../api/mwb_models.dart';
import '../offline/offline_store.dart';
import '../state/auth.dart';
import '../theme/copy_theme.dart';
import '../utils/favorites.dart';
import '../widgets/copy_widgets.dart';
import '../widgets/mwb_image.dart';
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

  final List<MwbComment> _comments = <MwbComment>[];
  int _commentPage = 0;
  int _commentTotal = 0;
  bool _commentsLoading = false;
  Object? _commentError;

  @override
  void initState() {
    super.initState();
    _comic = widget.initial;
    _loadResume();
    OfflineStore.instance.addListener(_onOffline);
    OfflineStore.instance.init();
    Auth.instance.addListener(_onAuth);
    _load();
    _loadComments();
  }

  @override
  void dispose() {
    OfflineStore.instance.removeListener(_onOffline);
    Auth.instance.removeListener(_onAuth);
    super.dispose();
  }

  Future<void> _loadResume() async {
    final id = await ReaderPage.loadProgress(widget.comicId);
    if (mounted) setState(() => _resumeChapterId = id);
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

  Future<void> _loadComments({bool more = false, bool force = false}) async {
    if (_commentsLoading) return;
    if (more && _commentTotal > 0 && _comments.length >= _commentTotal) return;
    setState(() {
      _commentsLoading = true;
      _commentError = null;
    });
    try {
      final next = more ? _commentPage + 1 : 1;
      final res = await _api.comments(widget.comicId, page: next);
      if (!mounted) return;
      setState(() {
        if (!more && force) {}
        if (more) {
          _comments.addAll(res.list);
        } else {
          _comments
            ..clear()
            ..addAll(res.list);
        }
        _commentPage = next;
        _commentTotal = res.total > 0 ? res.total : _comments.length;
        _commentsLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _commentsLoading = false;
        _commentError = e;
      });
    }
  }

  Future<void> _writeComment() async {
    if (!Auth.instance.loggedIn) {
      await _openLogin();
      if (!Auth.instance.loggedIn) return;
    }
    if (!mounted) return;
    final ctrl = TextEditingController();
    final text = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('写评论', style: TextStyle(fontSize: 15)),
        content: TextField(
          controller: ctrl,
          maxLines: 4,
          maxLength: 300,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: '说说你对这部漫画的看法…',
            border: OutlineInputBorder(),
            isDense: true,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()),
            child: const Text('发表'),
          ),
        ],
      ),
    );
    if (text == null || text.isEmpty) return;
    if (!mounted) return;
    try {
      await _api.postComment(widget.comicId, text);
      if (!mounted) return;
      _toast('评论已发表');
      await _loadComments(force: true);
    } catch (e) {
      if (mounted) _toast('$e');
    }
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

  void _cacheAll() {
    final comic = _comic;
    if (comic == null || _chapters.isEmpty) return;
    OfflineStore.instance.enqueue(comic, _chapters);
    _toast('已加入缓存队列（${_chapters.length} 话）');
  }

  void _openReader(int index) {
    final comic = _comic;
    if (comic == null || _chapters.isEmpty) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ReaderPage(
          comic: comic,
          chapters: _chapters,
          index: index.clamp(0, _chapters.length - 1),
        ),
      ),
    );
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
                  _tagSection(comic),
                  _intro(comic),
                  _commentsSection(),
                  _chapterHeader(),
                  _chapterList(),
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
                  _resumeIndex() > 0 ? '继续阅读' : '开始阅读',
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
                  onPressed: _chapters.isEmpty ? null : _cacheAll,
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

  Widget _commentsSection() {
    return Container(
      color: CopyStyle.sectionBg(context),
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(CopyStyle.hPad),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                '评论',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: CopyStyle.titleColor(context),
                ),
              ),
              const SizedBox(width: 6),
              Text(
                _commentTotal > 0 ? '$_commentTotal' : '',
                style: TextStyle(
                  fontSize: 11,
                  color: CopyStyle.subColor(context),
                ),
              ),
              const Spacer(),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _writeComment,
                child: Container(
                  height: 28,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: CopyStyle.buttonBg,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: CopyStyle.buttonBorder),
                  ),
                  child: Text(
                    '写评论',
                    style: TextStyle(
                      fontSize: 12,
                      color: CopyStyle.titleColor(context),
                    ),
                  ),
                ),
              ),
            ],
          ),
          if (_commentsLoading && _comments.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 20),
              child: Center(
                child: SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            )
          else if (_comments.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Text(
                _commentError != null ? '评论加载失败：$_commentError' : '还没有评论',
                style: TextStyle(
                  fontSize: 12,
                  color: CopyStyle.subColor(context),
                ),
              ),
            )
          else
            for (final c in _comments) _commentRow(c),
          if (_comments.isNotEmpty && _comments.length < _commentTotal)
            Center(
              child: TextButton(
                onPressed: () => _loadComments(more: true),
                child: Text(
                  _commentsLoading ? '加载中…' : '查看更多评论',
                  style: TextStyle(
                    fontSize: 12,
                    color: CopyStyle.subColor(context),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _commentRow(MwbComment c, {bool isReply = false}) {
    return Padding(
      padding: EdgeInsets.only(top: isReply ? 8 : 12, left: isReply ? 36 : 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(
            radius: isReply ? 11 : 14,
            backgroundColor: CopyStyle.chipBg(context),
            backgroundImage: c.avatar.isEmpty ? null : MwbImage(c.avatar),
            child: c.avatar.isEmpty
                ? Text(
                    c.author.isEmpty ? '匿' : c.author.characters.first,
                    style: TextStyle(
                      fontSize: isReply ? 9 : 11,
                      color: CopyStyle.subColor(context),
                    ),
                  )
                : null,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        c.author,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: CopyStyle.subColor(context),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      c.createdAt,
                      style: TextStyle(
                        fontSize: 10,
                        color: CopyStyle.subColor(context),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  c.content,
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.4,
                    color: CopyStyle.titleColor(context),
                  ),
                ),
                if (c.chapterTitle.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 3),
                    child: Text(
                      '来自《${c.chapterTitle}》',
                      style: TextStyle(
                        fontSize: 10,
                        color: CopyStyle.subColor(context),
                      ),
                    ),
                  ),
                if (c.likes > 0)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Row(
                      children: [
                        Icon(
                          Icons.favorite_border,
                          size: 12,
                          color: CopyStyle.subColor(context),
                        ),
                        const SizedBox(width: 3),
                        Text(
                          '${c.likes}',
                          style: TextStyle(
                            fontSize: 10,
                            color: CopyStyle.subColor(context),
                          ),
                        ),
                      ],
                    ),
                  ),
                for (final r in c.replies.take(2))
                  _commentRow(r, isReply: true),
                if (c.replies.length > 2)
                  Padding(
                    padding: const EdgeInsets.only(top: 4, left: 36),
                    child: Text(
                      '共 ${c.replies.length} 条回复',
                      style: TextStyle(
                        fontSize: 10,
                        color: CopyStyle.subColor(context),
                      ),
                    ),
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

  Widget _chapterList() {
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
      child: Column(
        children: [for (var i = 0; i < _chapters.length; i++) _chapterRow(i)],
      ),
    );
  }

  Widget _chapterRow(int i) {
    final chapter = _chapters[i];
    final cached = OfflineStore.instance.isDownloaded(
      widget.comicId,
      chapter.uuid,
    );
    return InkWell(
      onTap: () => _openReader(i),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: CopyStyle.hPad,
          vertical: 12,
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
                  color: CopyStyle.titleColor(context),
                ),
              ),
            ),
            if (cached)
              const Padding(
                padding: EdgeInsets.only(right: 6),
                child: Icon(
                  Icons.offline_pin,
                  size: 15,
                  color: CopyStyle.brand,
                ),
              ),
            Icon(
              Icons.chevron_right,
              size: 16,
              color: CopyStyle.subColor(context),
            ),
          ],
        ),
      ),
    );
  }
}
