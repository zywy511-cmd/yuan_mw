import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/mwb_api.dart';
import '../api/mwb_models.dart';

import 'package:shared_preferences/shared_preferences.dart';

import '../theme/copy_theme.dart';
import '../widgets/copy_widgets.dart';
import 'comic_detail_page.dart';

/// 搜索：输入关键词，三列网格 + 上拉加载更多。
class SearchPage extends StatefulWidget {
  const SearchPage({super.key});

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  final _controller = TextEditingController();
  final _focus = FocusNode();
  final _scroll = ScrollController();

  static const _historyKey = 'mwb_search_history_v1';

  final _items = <Comic>[];
  List<String> _history = const [];
  String _keyword = '';
  int _page = 0;
  int _total = 0;
  bool _loading = false;
  bool _searched = false;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    _loadHistory();
    // 等页面过渡动画走完再弹键盘，否则转场会明显发卡
    WidgetsBinding.instance.addPostFrameCallback((_) {
      Future<void>.delayed(const Duration(milliseconds: 320), () {
        if (mounted) _focus.requestFocus();
      });
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _loadHistory() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final list = prefs.getStringList(_historyKey) ?? const [];
      if (mounted) setState(() => _history = list);
    } catch (_) {}
  }

  Future<void> _remember(String keyword) async {
    final kw = keyword.trim();
    if (kw.isEmpty) return;
    final next = <String>[
      kw,
      ..._history.where((e) => e != kw),
    ].take(12).toList();
    setState(() => _history = next);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_historyKey, next);
    } catch (_) {}
  }

  Future<void> _clearHistory() async {
    setState(() => _history = const []);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_historyKey);
    } catch (_) {}
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    if (_scroll.position.pixels >= _scroll.position.maxScrollExtent - 320) {
      _search(more: true);
    }
  }

  Future<void> _search({bool more = false}) async {
    final kw = more ? _keyword : _controller.text.trim();
    if (kw.isEmpty) return;
    if (_loading) return;
    if (more && _items.length >= _total && _total > 0) return;
    setState(() {
      _keyword = kw;
      _loading = true;
      _searched = true;
      _error = null;
      if (!more) {
        _items.clear();
        _page = 0;
        _total = 0;
      }
    });
    try {
      final res = await MwbApi.instance.search(kw, page: more ? _page + 1 : 1);
      if (!mounted) return;
      setState(() {
        _items.addAll(res.list);
        _page = more ? _page + 1 : 1;
        _total = res.total;
        _loading = false;
      });
      unawaited(_remember(kw));
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: CopyStyle.pageBg(context),
      appBar: AppBar(
        titleSpacing: 0,
        title: Container(
          height: 34,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: CopyStyle.buttonBg,
            borderRadius: BorderRadius.circular(17),
            border: Border.all(color: CopyStyle.buttonBorder),
          ),
          child: Row(
            children: [
              Icon(Icons.search, size: 16, color: CopyStyle.subColor(context)),
              const SizedBox(width: 6),
              Expanded(
                child: TextField(
                  controller: _controller,
                  focusNode: _focus,
                  textInputAction: TextInputAction.search,
                  onSubmitted: (_) => _search(),
                  style: TextStyle(
                    fontSize: 13,
                    color: CopyStyle.titleColor(context),
                  ),
                  decoration: InputDecoration(
                    isDense: true,
                    border: InputBorder.none,
                    hintText: '搜索漫画名 / 作者',
                    hintStyle: TextStyle(
                      fontSize: 13,
                      color: CopyStyle.subColor(context),
                    ),
                  ),
                ),
              ),
              if (_controller.text.isNotEmpty)
                GestureDetector(
                  onTap: () {
                    _controller.clear();
                    setState(() {
                      _items.clear();
                      _searched = false;
                    });
                  },
                  child: Icon(
                    Icons.close,
                    size: 16,
                    color: CopyStyle.subColor(context),
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => _search(),
            child: const Text('搜索', style: TextStyle(fontSize: 13)),
          ),
        ],
      ),
      body: _body(),
    );
  }

  Widget _historyView() {
    if (_history.isEmpty) {
      return const CopyEmptyHint(text: '输入关键词开始搜索');
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
      children: [
        Row(
          children: [
            Text(
              '最近搜索',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: CopyStyle.titleColor(context),
              ),
            ),
            const Spacer(),
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _clearHistory,
              child: Padding(
                padding: const EdgeInsets.all(4),
                child: Icon(
                  Icons.delete_outline,
                  size: 16,
                  color: CopyStyle.subColor(context),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final kw in _history)
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  _controller.text = kw;
                  _search();
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: CopyStyle.buttonBg,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: CopyStyle.buttonBorder),
                  ),
                  child: Text(
                    kw,
                    style: TextStyle(
                      fontSize: 12,
                      color: CopyStyle.titleColor(context),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _body() {
    if (!_searched) return _historyView();
    if (_items.isEmpty && _loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_items.isEmpty && _error != null) {
      return CopyErrorHint(message: '搜索失败：$_error', onRetry: () => _search());
    }
    if (_items.isEmpty) {
      return CopyEmptyHint(text: '没有找到「$_keyword」相关漫画');
    }
    return GridView.builder(
      controller: _scroll,
      padding: const EdgeInsets.all(CopyStyle.hPad),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        mainAxisSpacing: CopyStyle.gridGap,
        crossAxisSpacing: CopyStyle.gridGap,
        childAspectRatio: 0.54,
      ),
      itemCount: _items.length + (_loading ? 1 : 0),
      itemBuilder: (_, i) {
        if (i >= _items.length) {
          return const Center(
            child: SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          );
        }
        final comic = _items[i];
        return CopyComicTile(
          comic: comic,
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => ComicDetailPage(comicId: comic.id),
            ),
          ),
        );
      },
    );
  }
}
