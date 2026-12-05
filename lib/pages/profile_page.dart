import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/mwb_api.dart';
import '../offline/offline_page.dart';
import '../offline/offline_store.dart';
import '../state/auth.dart';
import '../theme/copy_theme.dart';
import '../widgets/mwb_image.dart';
import 'history_page.dart';
import 'login_page.dart';

/// 我的：账号、离线漫画、站点线路、清理缓存。
class ProfilePage extends StatefulWidget {
  const ProfilePage({super.key});

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    OfflineStore.instance.init().then((_) {
      if (mounted) setState(() {});
    });
    OfflineStore.instance.addListener(_onChanged);
  }

  @override
  void dispose() {
    OfflineStore.instance.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  void _toast(String text) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _detectHost() async {
    setState(() => _busy = true);
    final host = await MwbApi.instance.detectHost();
    if (!mounted) return;
    setState(() => _busy = false);
    _toast('当前站点：$host');
  }

  Future<void> _clearImageCache() async {
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
    if (!mounted) return;
    _toast('已清除图片内存缓存');
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: CopyStyle.pageBg(context),
      appBar: AppBar(title: const Text('我的')),
      body: ListView(
        children: [
          AnimatedBuilder(
            animation: Auth.instance,
            builder: (context, _) => _accountCard(Auth.instance),
          ),
          _tile(
            icon: Icons.history,
            title: '浏览记录',
            subtitle: '最近看过的漫画',
            onTap: () => Navigator.of(context)
                .push(MaterialPageRoute(builder: (_) => const HistoryPage())),
          ),
          if (kOfflineCacheEnabled)
            _tile(
              icon: Icons.cloud_download_outlined,
              title: '离线漫画',
              subtitle: _offlineSubtitle(),
              onTap: () => Navigator.of(context)
                  .push(MaterialPageRoute(builder: (_) => const OfflinePage())),
            ),
          _tile(
            icon: Icons.dns_outlined,
            title: '站点线路',
            subtitle: MwbApi.instance.host,
            onTap: _detectHost,
            trailing: _busy
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : null,
          ),
          _tile(
            icon: Icons.info_outline,
            title: '版本',
            subtitle: '漫屋 1.0.0 · 漫屋吧源',
          ),
          _tile(
            icon: Icons.cleaning_services_outlined,
            title: '清除图片缓存',
            subtitle: '清内存缓存，不删除已下载漫画',
            onTap: _clearImageCache,
          ),
          _tile(
            icon: Icons.refresh,
            title: '清除本地记录',
            subtitle: '清阅读进度等本地设置',
            onTap: () async {
              final prefs = await SharedPreferences.getInstance();
              final keys = prefs.getKeys().where(
                (k) => k.startsWith('mwb_read_') || k == 'mwb_history_v1',
              );
              for (final k in keys) {
                await prefs.remove(k);
              }
              if (mounted) _toast('已清除本地记录');
            },
          ),
          Padding(
            padding: const EdgeInsets.all(CopyStyle.hPad),
            child: Text(
              '本应用仅作为第三方阅读客户端，漫画内容来自漫屋吧（manwabb.cc）站点，'
              '版权归原作者与平台所有。',
              style: TextStyle(
                fontSize: 11,
                height: 1.6,
                color: CopyStyle.subColor(context),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _accountCard(Auth auth) {
    return Container(
      margin: const EdgeInsets.all(CopyStyle.hPad),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: CopyStyle.sectionBg(context),
        borderRadius: BorderRadius.circular(CopyStyle.cardRadius),
      ),
      child: Row(
        children: [
          _avatar(auth),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  auth.loggedIn
                      ? (auth.userName.isNotEmpty ? auth.userName : '已登录')
                      : '未登录',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: CopyStyle.titleColor(context),
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  auth.loggedIn ? '收藏已同步到漫屋吧账号' : '登录后才可以收藏漫画',
                  style: TextStyle(
                    fontSize: 12,
                    color: CopyStyle.subColor(context),
                  ),
                ),
              ],
            ),
          ),
          if (auth.loggedIn)
            TextButton(
              onPressed: () async {
                await Auth.instance.logout();
                if (!mounted) return;
                setState(() {});
              },
              child: const Text('退出', style: TextStyle(fontSize: 12)),
            )
          else
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: CopyStyle.brand,
                visualDensity: VisualDensity.compact,
              ),
              onPressed: () async {
                await Navigator.of(context)
                    .push(MaterialPageRoute(builder: (_) => const LoginPage()));
                if (!mounted) return;
                setState(() {});
              },
              child: const Text('登录 / 注册'),
            ),
        ],
      ),
    );
  }

  String _offlineSubtitle() {
    final store = OfflineStore.instance;
    if (!store.ready || store.comics.isEmpty) return '还没有缓存漫画';
    return '${store.comics.length} 本 · ${copyFormatBytes(store.totalBytes)}';
  }

  Widget _avatar(Auth auth) {
    final url = auth.loggedIn ? auth.avatar : '';
    return ClipOval(
      child: SizedBox(
        width: 52,
        height: 52,
        child: url.isEmpty
            ? Container(
                color: CopyStyle.brand,
                child: const Icon(Icons.person, color: Colors.white, size: 28),
              )
            : MwbCover(url: url, radius: 26),
      ),
    );
  }

  Widget _tile({
    required IconData icon,
    required String title,
    String? subtitle,
    VoidCallback? onTap,
    Widget? trailing,
  }) {
    return Container(
      color: CopyStyle.sectionBg(context),
      margin: const EdgeInsets.only(bottom: 1),
      child: ListTile(
        onTap: onTap,
        leading: Icon(icon, color: CopyStyle.brand),
        title: Text(
          title,
          style: TextStyle(fontSize: 14, color: CopyStyle.titleColor(context)),
        ),
        subtitle: subtitle == null
            ? null
            : Text(
                subtitle,
                style: TextStyle(
                  fontSize: 11,
                  color: CopyStyle.subColor(context),
                ),
              ),
        trailing:
            trailing ??
            (onTap == null
                ? null
                : Icon(
                    Icons.chevron_right,
                    size: 18,
                    color: CopyStyle.subColor(context),
                  )),
      ),
    );
  }
}
