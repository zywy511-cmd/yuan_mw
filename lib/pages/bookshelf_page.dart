import 'package:material_ui/material_ui.dart';

import '../api/mwb_models.dart';
import '../state/auth.dart';
import '../theme/copy_theme.dart';
import '../utils/favorites.dart';
import '../widgets/copy_widgets.dart';
import 'comic_detail_page.dart';
import 'login_page.dart';

/// 收藏：漫屋吧账号的收藏列表。
class BookshelfPage extends StatefulWidget {
  const BookshelfPage({super.key});

  @override
  State<BookshelfPage> createState() => _BookshelfPageState();
}

class _BookshelfPageState extends State<BookshelfPage> {
  List<Comic> _items = const [];
  bool _loading = false;
  bool _loaded = false;
  Object? _error;

  @override
  void initState() {
    super.initState();
    Auth.instance.addListener(_onAuth);
    Favorites.changes.addListener(_onFavChanged);
    if (Auth.instance.loggedIn) _load();
  }

  @override
  void dispose() {
    Auth.instance.removeListener(_onAuth);
    Favorites.changes.removeListener(_onFavChanged);
    super.dispose();
  }

  void _onAuth() {
    if (!mounted) return;
    if (!Auth.instance.loggedIn) {
      setState(() {
        _items = const [];
        _loaded = false;
      });
    } else {
      _load();
    }
  }

  void _onFavChanged() {
    if (!mounted) return;
    if (Auth.instance.loggedIn) _load(silent: true);
  }

  Future<void> _load({bool silent = false}) async {
    if (!Auth.instance.loggedIn) {
      setState(() {
        _items = const [];
        _loaded = true;
      });
      return;
    }
    if (_loading) return;
    setState(() {
      _loading = true;
      if (!silent) _error = null;
    });
    try {
      final list = await Favorites.load();
      if (!mounted) return;
      setState(() {
        _items = list;
        _loading = false;
        _loaded = true;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loaded = true;
        _error = e;
      });
    }
  }

  Future<void> _openLogin() async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const LoginPage()),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: CopyStyle.pageBg(context),
      appBar: AppBar(
        title: const Text('收藏'),
        actions: [
          if (Auth.instance.loggedIn)
            IconButton(
              onPressed: () => _load(),
              icon: Icon(
                Icons.refresh,
                size: 19,
                color: CopyStyle.titleColor(context),
              ),
            ),
        ],
      ),
      body: !Auth.instance.loggedIn
          ? _loginHint()
          : RefreshIndicator(
              onRefresh: () => _load(),
              child: _content(),
            ),
    );
  }

  Widget _loginHint() {
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        const SizedBox(height: 60),
        Icon(
          Icons.collections_bookmark_outlined,
          size: 54,
          color: CopyStyle.subColor(context),
        ),
        const SizedBox(height: 14),
        Center(
          child: Text(
            '登录后即可看到你的收藏',
            style: TextStyle(
              fontSize: 14,
              color: CopyStyle.titleColor(context),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Center(
          child: Text(
            '收藏保存在漫屋吧账号里，换设备登录也在',
            style: TextStyle(
              fontSize: 12,
              color: CopyStyle.subColor(context),
            ),
          ),
        ),
        const SizedBox(height: 20),
        Center(
          child: SizedBox(
            width: 160,
            height: 40,
            child: FilledButton(
              onPressed: _openLogin,
              style: FilledButton.styleFrom(
                backgroundColor: CopyStyle.brand,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
              child: const Text('登录 / 注册', style: TextStyle(fontSize: 13)),
            ),
          ),
        ),
      ],
    );
  }

  Widget _content() {
    if (!_loaded && _loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_items.isEmpty && _error != null) {
      return CopyErrorHint(
        message: '加载失败：$_error',
        onRetry: () => _load(),
      );
    }
    if (_items.isEmpty) {
      return ListView(
        children: const [
          SizedBox(height: 70),
          CopyEmptyHint(text: '还没有收藏，去详情页点个星吧'),
        ],
      );
    }
    return GridView.builder(
      padding: const EdgeInsets.all(CopyStyle.hPad),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        mainAxisSpacing: CopyStyle.gridGap,
        crossAxisSpacing: CopyStyle.gridGap,
        childAspectRatio: 0.54,
      ),
      itemCount: _items.length,
      itemBuilder: (_, i) {
        final comic = _items[i];
        return CopyComicTile(
          comic: comic,
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => ComicDetailPage(
                comicId: comic.id,
                initial: comic,
              ),
            ),
          ),
        );
      },
    );
  }
}
