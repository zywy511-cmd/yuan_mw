import 'package:material_ui/material_ui.dart';

import '../api/mwb_api.dart';
import '../theme/copy_theme.dart';

/// 线路设置：可选漫画站点域名、可选图片源，并显示各线路实测延迟。
///
/// 两项默认都是「自动」：域名自动探测，图片源按线路竞速取最快的。
class NetworkPage extends StatefulWidget {
  const NetworkPage({super.key});

  @override
  State<NetworkPage> createState() => _NetworkPageState();
}

class _NetworkPageState extends State<NetworkPage> {
  bool _measuring = true;
  Map<String, int?> _hostMs = const {};
  Map<String, int?> _imgMs = const {};
  String _apiHost = MwbApi.instance.host;
  String _imgHost = MwbApi.instance.effectiveImageHost;
  String _manualHost = MwbApi.instance.manualHost;
  String _manualImg = MwbApi.instance.manualImageHost;

  @override
  void initState() {
    super.initState();
    _measure();
  }

  Future<void> _measure() async {
    setState(() => _measuring = true);
    final api = MwbApi.instance;
    final hosts = await api.measureHosts();
    final imgs = await api.measureImageHosts();
    if (!mounted) return;
    setState(() {
      _hostMs = hosts;
      _imgMs = imgs;
      _apiHost = api.host;
      _imgHost = api.effectiveImageHost;
      _manualHost = api.manualHost;
      _manualImg = api.manualImageHost;
      _measuring = false;
    });
  }

  Future<void> _pickHost(String? host) async {
    await MwbApi.instance.setManualHost(host);
    if (host == null) await MwbApi.instance.detectHost();
    if (!mounted) return;
    setState(() {
      _manualHost = MwbApi.instance.manualHost;
      _apiHost = MwbApi.instance.host;
    });
  }

  Future<void> _pickImage(String? host) async {
    await MwbApi.instance.setManualImageHost(host);
    if (host == null) await MwbApi.instance.raceImageHosts();
    if (!mounted) return;
    setState(() {
      _manualImg = MwbApi.instance.manualImageHost;
      _imgHost = MwbApi.instance.effectiveImageHost;
    });
  }

  @override
  Widget build(BuildContext context) {
    final hostNames = <String>[...MwbApi.hosts];
    for (final h in _hostMs.keys) {
      if (!hostNames.contains(h)) hostNames.add(h);
    }
    hostNames.sort(_byLatency(_hostMs));

    return Scaffold(
      backgroundColor: CopyStyle.pageBg(context),
      appBar: AppBar(
        title: const Text('线路设置'),
        actions: [
          TextButton(
            onPressed: _measuring ? null : _measure,
            child: Text(_measuring ? '测速中' : '重新测速'),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          _header('漫画站点域名', '接口域名。自动模式会探测可用域名并记住最快的那个。'),
          _row(
            title: '自动（推荐）',
            subtitle: _manualHost.isEmpty
                ? '当前：$_apiHost'
                : '开启后自动探测可用域名',
            ms: null,
            selected: _manualHost.isEmpty,
            onTap: () => _pickHost(null),
          ),
          for (final h in hostNames)
            _row(
              title: h,
              subtitle: _manualHost == h ? '已手动指定' : (_apiHost == h ? '当前使用' : ''),
              ms: _hostMs[h],
              selected: _manualHost == h,
              onTap: () => _pickHost(h),
            ),
          const SizedBox(height: 8),
          _header('图片源（图床线路）', '自动模式会并发测速，选延迟最低的线路；某条挂了自动换下一条。'),
          _row(
            title: '自动（竞速最快）',
            subtitle: _manualImg.isEmpty ? '竞速结果：$_imgHost' : '开启后自动竞速选线',
            ms: _imgMs[_imgHost],
            selected: _manualImg.isEmpty,
            onTap: () => _pickImage(null),
          ),
          for (final h in MwbApi.imageHosts)
            _row(
              title: h,
              subtitle: _manualImg == h
                  ? '已手动指定'
                  : (_imgHost == h ? '当前使用' : ''),
              ms: _imgMs[h],
              selected: _manualImg == h,
              onTap: () => _pickImage(h),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(
                CopyStyle.hPad, 16, CopyStyle.hPad, 0),
            child: Text(
              '测速只取 1KB 数据，不消耗多少流量。图片源改动会立即生效，'
              '已缓存的图片不受影响。',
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

  static int Function(String, String) _byLatency(Map<String, int?> ms) {
    return (a, b) {
      final ma = ms[a];
      final mb = ms[b];
      if (ma == null && mb == null) return a.compareTo(b);
      if (ma == null) return 1;
      if (mb == null) return -1;
      return ma.compareTo(mb);
    };
  }

  Widget _header(String title, String desc) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          CopyStyle.hPad, 16, CopyStyle.hPad, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: CopyStyle.titleColor(context),
            ),
          ),
          const SizedBox(height: 3),
          Text(
            desc,
            style: TextStyle(
              fontSize: 11,
              height: 1.5,
              color: CopyStyle.subColor(context),
            ),
          ),
        ],
      ),
    );
  }

  Widget _row({
    required String title,
    required String subtitle,
    required int? ms,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.fromLTRB(CopyStyle.hPad, 0, CopyStyle.hPad, 8),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: CopyStyle.sectionBg(context),
          borderRadius: BorderRadius.circular(CopyStyle.cardRadius),
          border: Border.all(
            color: selected ? CopyStyle.brand : Colors.transparent,
            width: 1,
          ),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: CopyStyle.titleColor(context),
                    ),
                  ),
                  if (subtitle.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        color: CopyStyle.subColor(context),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 8),
            Text(
              ms == null ? '—' : '$ms ms',
              style: TextStyle(
                fontSize: 11,
                color: ms == null
                    ? CopyStyle.subColor(context)
                    : CopyStyle.titleColor(context),
              ),
            ),
            const SizedBox(width: 8),
            Icon(
              selected ? Icons.check_circle : Icons.circle_outlined,
              size: 16,
              color: selected
                  ? CopyStyle.brand
                  : CopyStyle.subColor(context).withValues(alpha: 0.5),
            ),
          ],
        ),
      ),
    );
  }
}
