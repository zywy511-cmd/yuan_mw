import 'package:material_ui/material_ui.dart';

import '../theme/copy_theme.dart';
import '../utils/view_history.dart';
import '../widgets/copy_widgets.dart';
import 'comic_detail_page.dart';

/// 浏览记录：最近打开过的漫画。
class HistoryPage extends StatefulWidget {
  const HistoryPage({super.key});

  @override
  State<HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends State<HistoryPage> {
  List<ViewRecord> _items = const [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final list = await ViewHistory.load();
    if (!mounted) return;
    setState(() {
      _items = list;
      _loading = false;
    });
  }

  Future<void> _clear() async {
    await ViewHistory.clear();
    if (!mounted) return;
    setState(() => _items = const []);
  }

  Future<void> _open(ViewRecord record) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) =>
            ComicDetailPage(comicId: record.comic.id, initial: record.comic),
      ),
    );
    _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: CopyStyle.pageBg(context),
      appBar: AppBar(
        title: const Text('浏览记录'),
        actions: [
          if (_items.isNotEmpty)
            IconButton(
              onPressed: _clear,
              tooltip: '清空浏览记录',
              icon: Icon(
                Icons.delete_outline,
                size: 19,
                color: CopyStyle.titleColor(context),
              ),
            ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _items.isEmpty
          ? const CopyEmptyHint(text: '还没有浏览记录')
          : ListView.separated(
              padding: const EdgeInsets.symmetric(vertical: 6),
              itemCount: _items.length,
              separatorBuilder: (_, _) => Divider(
                height: 0.6,
                indent: 12,
                endIndent: 12,
                color: CopyStyle.dividerColor(context),
              ),
              itemBuilder: (_, i) {
                final r = _items[i];
                return InkWell(
                  onTap: () => _open(r),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 48,
                          height: 64,
                          child: CopyCover(url: r.comic.cover),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(
                                r.comic.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: CopyStyle.titleColor(context),
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                [
                                  if (r.comic.author.isNotEmpty) r.comic.author,
                                  viewTimeLabel(r.time),
                                ].join(' · '),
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
                        Icon(
                          Icons.chevron_right,
                          size: 16,
                          color: CopyStyle.subColor(context),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
    );
  }
}
