import 'package:material_ui/material_ui.dart';

import '../api/mwb_api.dart';
import '../api/mwb_models.dart';

/// 收藏 = 漫屋吧账号收藏（服务端）。
///
/// 登录 A 账号看到 A 的收藏，退出/换账号立刻切换；未登录不允许收藏。
/// 本地只保留一份「当前账号收藏的漫画 id 集合」，给详情页按钮做即时状态。
class Favorites {
  Favorites._();

  static Set<String> _ids = <String>{};
  static String? _owner;
  static bool _synced = false;

  static MwbApi get _api => MwbApi.instance;

  /// 收藏变化通知：详情页收藏/取消后自增，收藏页订阅它静默刷新。
  static final ValueNotifier<int> changes = ValueNotifier<int>(0);

  static void invalidate() {
    changes.value += 1;
    _ids = <String>{};
    _owner = null;
    _synced = false;
  }

  static String _currentOwner() =>
      _api.loggedIn ? (_api.userName.isNotEmpty ? _api.userName : 'token') : '';

  static void _ensureOwner() {
    final owner = _currentOwner();
    if (_owner != owner) {
      _ids = <String>{};
      _synced = false;
      _owner = owner;
    }
  }

  /// 拉取账号收藏（分页），顺带填 id 缓存。
  static Future<List<Comic>> load({int max = 500}) async {
    if (!_api.loggedIn) {
      invalidate();
      return const <Comic>[];
    }
    _ensureOwner();
    final all = <Comic>[];
    const pageSize = 20;
    var page = 1;
    var total = -1;
    while (all.length < max) {
      final res = await _api.favorites(page: page, pageSize: pageSize);
      total = res.total;
      all.addAll(res.list);
      if (res.list.isEmpty) break;
      if (all.length >= total) break;
      page += 1;
      if (page > 50) break;
    }
    _ids = {
      for (final c in all)
        if (c.id.isNotEmpty) c.id,
    };
    _synced = true;
    return all;
  }

  static Future<bool> contains(String comicId) async {
    if (!_api.loggedIn || comicId.isEmpty) return false;
    _ensureOwner();
    if (!_synced) {
      try {
        await load();
        return _ids.contains(comicId);
      } catch (_) {
        return _api.isFavorite(comicId);
      }
    }
    return _ids.contains(comicId);
  }

  /// 切换收藏（走服务端），返回切换后的状态。
  static Future<bool> toggle(Comic comic) async {
    if (!_api.loggedIn) throw MwbApiException('请先登录');
    if (comic.id.isEmpty) throw MwbApiException('这本漫画缺少 id，无法收藏');
    _ensureOwner();
    final was = _ids.contains(comic.id);
    if (was) {
      await _api.favoriteRemove(comic.id);
      _ids.remove(comic.id);
    } else {
      await _api.favoriteAdd(comic.id);
      _ids.add(comic.id);
    }
    _synced = true;
    changes.value += 1;
    return !was;
  }
}
