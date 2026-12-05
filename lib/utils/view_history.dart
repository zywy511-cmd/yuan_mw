import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../api/mwb_models.dart';

/// 一条浏览记录。
class ViewRecord {
  const ViewRecord({required this.comic, required this.time});

  final Comic comic;
  final int time;
}

/// 本地浏览记录：打开漫画详情时记一条，最多 60 条，同一本只留最近一次。
class ViewHistory {
  ViewHistory._();

  static const _key = 'mwb_history_v1';
  static const _limit = 60;

  static Future<List<ViewRecord>> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getStringList(_key) ?? const <String>[];
      final out = <ViewRecord>[];
      for (final e in raw) {
        try {
          final m = Map<String, dynamic>.from(jsonDecode(e) as Map);
          final id = mwbStr(m['id']).trim();
          if (id.isEmpty) continue;
          out.add(
            ViewRecord(
              comic: Comic(
                id: id,
                title: mwbStr(m['title']).trim(),
                cover: mwbStr(m['cover']).trim(),
                author: mwbStr(m['author']).trim(),
                lastChapter: mwbStr(m['last']).trim(),
              ),
              time: mwbInt(m['t']),
            ),
          );
        } catch (_) {}
      }
      return out;
    } catch (_) {
      return const <ViewRecord>[];
    }
  }

  static Future<void> record(Comic comic) async {
    if (comic.id.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getStringList(_key) ?? const <String>[];
      final kept = <String>[];
      for (final e in raw) {
        try {
          final m = Map<String, dynamic>.from(jsonDecode(e) as Map);
          if (mwbStr(m['id']) == comic.id) continue;
        } catch (_) {}
        kept.add(e);
      }
      final entry = jsonEncode({
        'id': comic.id,
        'title': comic.title,
        'cover': comic.cover,
        'author': comic.author,
        'last': comic.lastChapter,
        't': DateTime.now().millisecondsSinceEpoch,
      });
      final next = [entry, ...kept].take(_limit).toList();
      await prefs.setStringList(_key, next);
    } catch (_) {}
  }

  static Future<void> clear() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_key);
    } catch (_) {}
  }
}

/// 首页/列表里用的一句话时间：刚刚 / N分钟前 / N小时前 / N天前 / 日期。
String viewTimeLabel(int millis) {
  if (millis <= 0) return '';
  final now = DateTime.now();
  final t = DateTime.fromMillisecondsSinceEpoch(millis);
  final diff = now.difference(t);
  if (diff.inMinutes < 1) return '刚刚';
  if (diff.inHours < 1) return '${diff.inMinutes}分钟前';
  if (diff.inDays < 1) return '${diff.inHours}小时前';
  if (diff.inDays < 30) return '${diff.inDays}天前';
  String two(int n) => n.toString().padLeft(2, '0');
  return '${t.year}-${two(t.month)}-${two(t.day)}';
}
