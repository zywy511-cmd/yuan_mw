import 'package:material_ui/material_ui.dart';

import 'api/mwb_api.dart';
import 'offline/offline_store.dart';
import 'pages/root_page.dart';
import 'state/auth.dart';
import 'theme/copy_theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // 离线缓存目录后台预热，不阻塞启动
  OfflineStore.instance.init();
  runApp(const CopyMangaApp());
}

class CopyMangaApp extends StatefulWidget {
  const CopyMangaApp({super.key});

  @override
  State<CopyMangaApp> createState() => _CopyMangaAppState();
}

class _CopyMangaAppState extends State<CopyMangaApp> {
  @override
  void initState() {
    super.initState();
    // 先恢复登录态与上次选中的站点，再后台探测可用域名。
    Auth.instance.restoreSession().then((_) {
      MwbApi.instance.detectHost();
    });
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '漫屋吧',
      debugShowCheckedModeBanner: false,
      theme: buildCopyTheme(Brightness.light),
      darkTheme: buildCopyTheme(Brightness.dark),
      themeMode: ThemeMode.system,
      scrollBehavior: const CopyScrollBehavior(),
      home: const RootPage(),
    );
  }
}
