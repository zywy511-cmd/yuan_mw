/// 漫屋吧（manwabb）接口的数据模型。
///
/// 接口返回的字段是扁平的（`id` / `title` / `pic` / `author` / `tags`），
/// 这里统一转成 App 内部使用的结构，页面只关心 [Comic] / [Chapter] /
/// [ChapterDetail] 三个类型。
library;

int mwbInt(dynamic v, [int fallback = 0]) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  return int.tryParse(v?.toString() ?? '') ?? fallback;
}

String mwbStr(dynamic v, [String fallback = '']) =>
    v == null ? fallback : v.toString();

/// 标签串（`韩漫,19r,完整版`）拆成列表。
List<String> mwbTags(dynamic raw) {
  if (raw is List) {
    return raw
        .map((e) => e.toString().trim())
        .where((e) => e.isNotEmpty)
        .toList();
  }
  return mwbStr(raw)
      .split(RegExp(r'[,，、/]'))
      .map((e) => e.trim())
      .where((e) => e.isNotEmpty)
      .toList();
}

/// 一条漫画（列表 / 搜索 / 分类 / 收藏 / 详情共用）。
class Comic {
  const Comic({
    required this.id,
    required this.title,
    required this.cover,
    this.author = '',
    this.tags = const [],
    this.intro = '',
    this.status = -1,
    this.views = 0,
    this.likes = 0,
    this.updatedAt = 0,
    this.lastChapter = '',
  });

  final String id;
  final String title;
  final String cover;
  final String author;
  final List<String> tags;
  final String intro;

  /// 1 = 连载中，0 = 已完结，-1 未知。
  final int status;
  final int views;
  final int likes;
  final int updatedAt;
  final String lastChapter;

  // ── 兼容旧页面/离线模块的命名 ───────────────────────────────
  String get uuid => id;
  String get pathWord => id;
  String get name => title;
  String get coverUrl => cover;
  String get authorText => author;
  int get popular => views > 0 ? views : likes;
  String get brief => intro;
  String get datetimeUpdated => updatedAt > 0 ? updatedAt.toString() : '';
  String get statusName => switch (status) {
    0 => '已完结',
    1 => '连载中',
    _ => '',
  };

  Comic copyWith({String? lastChapter, List<String>? tags}) => Comic(
    id: id,
    title: title,
    cover: cover,
    author: author,
    tags: tags ?? this.tags,
    intro: intro,
    status: status,
    views: views,
    likes: likes,
    updatedAt: updatedAt,
    lastChapter: lastChapter ?? this.lastChapter,
  );

  /// 首页 / 分类 / 搜索 / 收藏列表的条目。
  factory Comic.fromListItem(Map<String, dynamic> json) {
    // 分类接口把漫画地址放在 `url`（`/comic/97840`），首页/搜索给的是 `id`。
    var id = mwbStr(json['id']).trim();
    if (id.isEmpty) id = mwbStr(json['comic_id']).trim();
    if (id.isEmpty) {
      final url = mwbStr(json['url']);
      final m = RegExp(r'/comic/(\d+)').firstMatch(url);
      id = m?.group(1) ?? '';
    }
    return Comic(
      id: id,
      title: mwbStr(json['title']).trim(),
      cover: mwbStr(json['pic']).trim().isEmpty
          ? mwbStr(json['cover']).trim()
          : mwbStr(json['pic']).trim(),
      author: mwbStr(json['author']).trim(),
      tags: mwbTags(json['tags']),
      intro: mwbStr(json['intro']).isEmpty
          ? mwbStr(json['description'])
          : mwbStr(json['intro']),
      status: json['status'] == null ? -1 : mwbInt(json['status'], -1),
      views: mwbInt(json['thits']) != 0
          ? mwbInt(json['thits'])
          : mwbInt(json['tHits']),
      likes: mwbInt(json['collection']),
      updatedAt: mwbInt(json['editTime']),
      lastChapter: mwbStr(json['latest_chapter']).trim().isEmpty
          ? mwbStr(json['last_chapter']).trim()
          : mwbStr(json['latest_chapter']).trim(),
    );
  }

  /// `/api/comic/{id}` 的 `data`。
  factory Comic.fromDetail(Map<String, dynamic> json) {
    final c = Comic.fromListItem(json);
    return Comic(
      id: c.id,
      title: c.title,
      cover: c.cover,
      author: c.author,
      tags: c.tags,
      intro: mwbStr(json['intro']),
      status: json['status'] == null ? -1 : mwbInt(json['status'], -1),
      views: mwbInt(json['tHits']) != 0 ? mwbInt(json['tHits']) : c.views,
      likes: mwbInt(json['collection']),
      updatedAt: mwbInt(json['editTime']),
      lastChapter: mwbStr(json['cName']),
    );
  }
}

/// 一话。
class Chapter {
  const Chapter({
    required this.uuid,
    required this.index,
    required this.name,
    this.size = 0,
    this.group = 'default',
    this.groupName = '',
  });

  final String uuid;
  final int index;
  final String name;

  /// 图片数量
  final int size;
  final String group;
  final String groupName;

  factory Chapter.fromJson(Map<String, dynamic> json) => Chapter(
    uuid: mwbStr(json['id']).trim(),
    index: mwbInt(json['sortId']) > 0
        ? mwbInt(json['sortId'])
        : mwbInt(json['index']),
    name: mwbStr(json['title']).trim().isEmpty
        ? mwbStr(json['name']).trim()
        : mwbStr(json['title']).trim(),
    size: mwbInt(json['picCount']) != 0
        ? mwbInt(json['picCount'])
        : mwbInt(json['size']),
  );

  Chapter withGroup(String group, String groupName) => Chapter(
    uuid: uuid,
    index: index,
    name: name,
    size: size,
    group: group,
    groupName: groupName,
  );
}

/// 一话的图片列表（`contents` 里既可能是网络地址，也可能是离线文件的本地路径）。
class ChapterDetail {
  const ChapterDetail({
    required this.uuid,
    required this.name,
    this.index = 0,
    this.contents = const [],
    this.prev,
    this.next,
    this.comicName = '',
    this.comicPathWord = '',
  });

  final String uuid;
  final String name;
  final int index;
  final List<String> contents;
  final String? prev;
  final String? next;
  final String comicName;
  final String comicPathWord;

  ChapterDetail copyWith({
    List<String>? contents,
    String? prev,
    String? next,
  }) => ChapterDetail(
    uuid: uuid,
    name: name,
    index: index,
    contents: contents ?? this.contents,
    prev: prev ?? this.prev,
    next: next ?? this.next,
    comicName: comicName,
    comicPathWord: comicPathWord,
  );
}

/// 一条漫画评论（含它的回复）。
class MwbComment {
  const MwbComment({
    required this.id,
    required this.author,
    required this.avatar,
    required this.content,
    this.createdAt = '',
    this.likes = 0,
    this.chapterTitle = '',
    this.isEssential = false,
    this.replies = const [],
    this.replyToName = '',
  });

  final String id;
  final String author;
  final String avatar;
  final String content;
  final String createdAt;
  final int likes;
  final String chapterTitle;
  final bool isEssential;
  final String replyToName;
  final List<MwbComment> replies;

  int get replyCount => replies.length;

  /// `/api/comments` 的单条结构。
  factory MwbComment.fromJson(Map<String, dynamic> json) {
    final user = json['user'] is Map
        ? Map<String, dynamic>.from(json['user'] as Map)
        : const <String, dynamic>{};
    final nick = mwbStr(user['nickname']).trim();
    final name = nick.isNotEmpty ? nick : mwbStr(user['username']).trim();
    final replyUser = json['reply_user'] is Map
        ? Map<String, dynamic>.from(json['reply_user'] as Map)
        : const <String, dynamic>{};
    final reply = json['replies'];
    return MwbComment(
      id: mwbStr(json['id']).trim(),
      author: name.isEmpty ? '匿名' : name,
      avatar: mwbStr(user['avatar']).trim(),
      content: mwbStr(json['content']).trim(),
      createdAt: mwbStr(json['created_at']).trim(),
      likes: mwbInt(json['likes']),
      chapterTitle: mwbStr(json['chapter_title']).trim(),
      isEssential: json['is_essential'] == true,
      replyToName: mwbStr(replyUser['nickname']).trim().isEmpty
          ? mwbStr(replyUser['username']).trim()
          : mwbStr(replyUser['nickname']).trim(),
      replies: reply is List
          ? reply
                .whereType<Map>()
                .map((e) => MwbComment.fromJson(Map<String, dynamic>.from(e)))
                .toList()
          : const [],
    );
  }
}

/// 分类标签（内置的 22 个主分类，和站点 `/cate` 的 slug 一致）。
class MwbTag {
  const MwbTag(this.label, this.slug);
  final String label;
  final String slug;

  static const all = <MwbTag>[
    MwbTag('热血', 'hotblooded'),
    MwbTag('玄幻', 'xuanhuan'),
    MwbTag('恋爱', 'romance'),
    MwbTag('冒险', 'adventure'),
    MwbTag('古风', 'historical'),
    MwbTag('都市', 'urban'),
    MwbTag('穿越', 'transmigration'),
    MwbTag('奇幻', 'fantasy'),
    MwbTag('搞笑', 'comedy'),
    MwbTag('少男', 'shounen'),
    MwbTag('战斗', 'action'),
    MwbTag('重生', 'rebirth'),
    MwbTag('逆袭', 'counterattack'),
    MwbTag('爆笑', 'hilarious'),
    MwbTag('少年', 'youth'),
    MwbTag('后宫', 'harem'),
    MwbTag('系统', 'system'),
    MwbTag('BL', 'bl'),
    MwbTag('韩漫', 'manhwa'),
    MwbTag('完整版', 'fullversion'),
    MwbTag('19r', '19plus'),
    MwbTag('台版', 'taiwanver'),
  ];
}
