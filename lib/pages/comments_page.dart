import 'package:material_ui/material_ui.dart';

import '../api/mwb_api.dart';
import '../api/mwb_models.dart';
import '../state/auth.dart';
import '../theme/copy_theme.dart';
import '../widgets/mwb_image.dart';
import 'login_page.dart';

/// 漫画评论区：列表 + 楼中楼回复 + 写评论。
class CommentsPage extends StatefulWidget {
  const CommentsPage({super.key, required this.comicId, this.comicTitle = ''});

  final String comicId;
  final String comicTitle;

  @override
  State<CommentsPage> createState() => _CommentsPageState();
}

class _CommentsPageState extends State<CommentsPage> {
  final _api = MwbApi.instance;
  final _scroll = ScrollController();
  final List<MwbComment> _comments = <MwbComment>[];

  int _page = 0;
  int _total = 0;
  bool _loading = false;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    _load();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    if (_scroll.position.pixels >= _scroll.position.maxScrollExtent - 320) {
      _load(more: true);
    }
  }

  Future<void> _load({bool more = false}) async {
    if (_loading) return;
    if (more && _total > 0 && _comments.length >= _total) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final next = more ? _page + 1 : 1;
      final res = await _api.comments(widget.comicId, page: next);
      if (!mounted) return;
      setState(() {
        if (more) {
          _comments.addAll(res.list);
        } else {
          _comments
            ..clear()
            ..addAll(res.list);
        }
        _page = next;
        // 服务端 total 经常是夸张的展示值（13025），最多按已有条数走
        _total = res.total;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e;
      });
    }
  }

  Future<void> _write() async {
    if (!Auth.instance.loggedIn) {
      await Navigator.of(context)
          .push(MaterialPageRoute(builder: (_) => const LoginPage()));
      if (!mounted) return;
    }
    if (!Auth.instance.loggedIn) return;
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
    if (text == null || text.isEmpty || !mounted) return;
    try {
      await _api.postComment(widget.comicId, text);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('评论已发表')));
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: CopyStyle.pageBg(context),
      appBar: AppBar(
        title: const Text('漫画评论'),
        actions: [
          TextButton(
            onPressed: _write,
            child: const Text('写评论', style: TextStyle(fontSize: 13)),
          ),
        ],
      ),
      body: RefreshIndicator(onRefresh: () => _load(), child: _body()),
    );
  }

  Widget _body() {
    if (_comments.isEmpty && _loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_comments.isEmpty && _error != null) {
      return ListView(
        children: [
          const SizedBox(height: 80),
          Center(
            child: Column(
              children: [
                Text(
                  '评论加载失败：$_error',
                  style: TextStyle(
                    fontSize: 12,
                    color: CopyStyle.subColor(context),
                  ),
                ),
                const SizedBox(height: 10),
                OutlinedButton(onPressed: _load, child: const Text('重试')),
              ],
            ),
          ),
        ],
      );
    }
    if (_comments.isEmpty) {
      return ListView(
        children: [
          const SizedBox(height: 90),
          Center(
            child: Text(
              '还没有评论，来抢个沙发',
              style: TextStyle(
                fontSize: 13,
                color: CopyStyle.subColor(context),
              ),
            ),
          ),
        ],
      );
    }
    return ListView.builder(
      controller: _scroll,
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      padding: const EdgeInsets.fromLTRB(CopyStyle.hPad, 8, CopyStyle.hPad, 24),
      itemCount: _comments.length + (_loading ? 1 : 0),
      itemBuilder: (_, i) {
        if (i >= _comments.length) {
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 16),
            child: Center(
              child: SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          );
        }
        return _commentCard(_comments[i]);
      },
    );
  }

  Widget _commentCard(MwbComment c) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: CopyStyle.sectionBg(context),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _commentRow(c),
          if (c.replies.isNotEmpty)
            Container(
              margin: const EdgeInsets.only(top: 8, left: 8),
              padding: const EdgeInsets.fromLTRB(8, 6, 8, 2),
              decoration: BoxDecoration(
                color: CopyStyle.chipBg(context),
                borderRadius: BorderRadius.circular(4),
              ),
              child: Column(
                children: [
                  for (final r in c.replies.take(6))
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: _commentRow(r, compact: true),
                    ),
                  if (c.replies.length > 6)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Text(
                          '共 ${c.replies.length} 条回复',
                          style: TextStyle(
                            fontSize: 10,
                            color: CopyStyle.subColor(context),
                          ),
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

  Widget _commentRow(MwbComment c, {bool compact = false}) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        CircleAvatar(
          radius: compact ? 10 : 13,
          backgroundColor: CopyStyle.placeholderBg(context),
          backgroundImage: c.avatar.isEmpty ? null : MwbImage(c.avatar),
          child: c.avatar.isEmpty
              ? Text(
                  c.author.isEmpty ? '匿' : c.author.characters.first,
                  style: TextStyle(
                    fontSize: compact ? 8 : 10,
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
                  if (c.isEssential) ...[
                    const SizedBox(width: 4),
                    Icon(Icons.verified, size: 11, color: CopyStyle.brandLight),
                  ],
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
                  fontSize: compact ? 12 : 13,
                  height: 1.4,
                  color: CopyStyle.titleColor(context),
                ),
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  if (c.chapterTitle.isNotEmpty) ...[
                    Flexible(
                      child: Text(
                        '来自《${c.chapterTitle}》',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 10,
                          color: CopyStyle.subColor(context),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  if (c.likes > 0) ...[
                    Icon(
                      Icons.favorite_border,
                      size: 11,
                      color: CopyStyle.subColor(context),
                    ),
                    const SizedBox(width: 2),
                    Text(
                      '${c.likes}',
                      style: TextStyle(
                        fontSize: 10,
                        color: CopyStyle.subColor(context),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}
