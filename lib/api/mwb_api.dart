import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:pointycastle/export.dart' as pc;
import 'package:shared_preferences/shared_preferences.dart';

import 'mwb_models.dart';

class MwbApiException implements Exception {
  MwbApiException(this.message, {this.code});

  final String message;
  final int? code;

  @override
  String toString() => message;
}

/// 漫屋吧（manwabb）接口客户端。
///
/// * 站点域名可在多个备用域名间自动检测，选中后写进 SharedPreferences
/// * 统一信封 `{code, msg, data}`，`code != 200` 视为失败
/// * 章节图片是 AES-256-CBC（key 固定，IV 为密文前 16 字节）加密的 webp，
///   取图时先解密再交给渲染层
class MwbApi {
  MwbApi._();

  static MwbApi instance = MwbApi._();

  /// 备选站点，按顺序探测；第一个能返回正常首页的就被选中。
  ///
  /// 注意：站点会换主域名，旧域名只做 301 跳转。判活时拒绝 3xx（见 [detectHost]），
  /// 因为跨域 301 会丢掉 Authorization 头，POST 更是不跟随跳转。
  static const hosts = <String>[
    'www.manwacx.cc',
    'manwacx.cc',
    'manwacn.cc',
    'manwayy.cc',
    'www.manwacs.cc',
    'manwacs.cc',
    'manwabb.cc',
    'manwali.cc',
    'manwaye.cc',
  ];

  /// 图片源（图床线路）。取图时通过 `image_source` 参数让服务端返回该线路的地址，
  /// 也可以直接把任意图源地址重写过去。默认按「线路竞速」自动选最快的。
  static const imageHosts = <String>[
    'tu.mwzu.cc',
    'mwtusi.cc',
    '38.147.106.154:8088',
    '38.246.114.12:8067',
    '52.128.238.250:5367',
  ];

  /// 历史/失效图源域名：这些域名出现在图片 URL 里时要改写成当前图源。
  static const _imageHostPattern =
      r'tu\.mhttu\.cc|mwtuwu\.cc|mwtuyi\.cc|mwtuer\.cc|mwtusan\.cc|mwtusi\.cc|tu\.mwzu\.cc|52\.128\.238\.250:5367|38\.147\.106\.154:8088|38\.246\.114\.12:8067';

  static const _ua =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36';

  /// 图片解密参数（与插件 mwb.ts 一致）。
  static const _imageKey = '0B6666A0-BB59-1381-B746-a0E4C9AC';

  static const _prefsHost = 'mwb_host_v1';
  static const _prefsHostManual = 'mwb_host_manual_v1';
  static const _prefsImageHost = 'mwb_img_host_v1';
  static const _prefsImageManual = 'mwb_img_manual_v1';
  static const _prefsExtraHosts = 'mwb_hosts_extra_v1';
  static const _prefsHostsProbe = 'mwb_hosts_probe_ts_v1';

  /// 从站点网页刷新候选域名的间隔：正常使用几天才抓一次首页。
  static const _discoverInterval = Duration(hours: 72);

  /// 抓页面时排掉的噪音域名（CDN、统计、字体库等）。
  static const _hostNoise = <String>{
    'w3.org',
    'www.w3.org',
    'cdnjs.cloudflare.com',
    'google.com',
    'www.google.com',
  };
  static const _prefsToken = 'mwb_token_v1';
  static const _prefsUser = 'mwb_user_v1';
  static const _prefsAvatar = 'mwb_avatar_v1';

  final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 12),
      receiveTimeout: const Duration(seconds: 25),
      sendTimeout: const Duration(seconds: 15),
      headers: {
        'User-Agent': _ua,
        'Accept': 'application/json',
      },
      responseType: ResponseType.plain,
      // 不自动跟随跳转：跨域 301 会丢掉 Authorization，POST 也不会被跟随，
      // 统一在 _request 里识别 3xx 并把域名切到跳转目标后重试。
      followRedirects: false,
      validateStatus: (_) => true,
    ),
  );

  String _host = hosts.first;
  String _imgHost = imageHosts.first;
  String _manualHost = '';
  String _manualImgHost = '';
  bool _discovering = false;
  bool _imgRacing = false;
  String _token = '';
  String _userName = '';
  String _nickname = '';
  String _avatar = '';
  String _userId = '';

  String get host => _host;

  /// 当前图片源域名。
  String get imageHost => _imgHost;

  /// 手动指定的站点域名；空表示自动。
  String get manualHost => _manualHost;

  /// 手动指定的图片源；空表示自动竞速。
  String get manualImageHost => _manualImgHost;
  bool get loggedIn => _token.isNotEmpty;
  String get userName => _nickname.isNotEmpty ? _nickname : _userName;
  String get nickname => _nickname;
  String get avatar => _avatar;

  String get _base => 'https://$_host/api';

  // ── 启动与域名 ──────────────────────────────────────────────────

  Future<void> restore() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final manual = prefs.getString(_prefsHostManual) ?? '';
      _manualHost = manual == 'auto' ? '' : manual.trim();
      final saved = prefs.getString(_prefsHost);
      if (saved != null && saved.trim().isNotEmpty) {
        _host = saved.trim();
      }
      if (_manualHost.isNotEmpty) _host = _manualHost;
      final imgManual = prefs.getString(_prefsImageManual) ?? '';
      _manualImgHost = imgManual == 'auto' ? '' : imgManual.trim();
      final savedImg = prefs.getString(_prefsImageHost) ?? '';
      if (savedImg.trim().isNotEmpty) _imgHost = savedImg.trim();
      if (_manualImgHost.isNotEmpty) _imgHost = _manualImgHost;
      _token = prefs.getString(_prefsToken) ?? '';
      _userName = prefs.getString(_prefsUser) ?? '';
      _nickname = prefs.getString('${_prefsUser}_nick') ?? '';
      _avatar = prefs.getString(_prefsAvatar) ?? '';
      _userId = prefs.getString('${_prefsUser}_uid') ?? '';
    } catch (_) {
      // 读不到就当未登录
    }
    // 后台探测一次，选中的域名和服务端不一致时自动纠正
    unawaited(detectHost());
  }

  /// 探测并选中可用域名，写进 SharedPreferences。
  ///
  /// 顺序：当前域名 → 候选池（内置 + 历史发现）→ 抓站点网页发现新域名后再试一轮。
  /// 正常情况下第一枪就打中，不会换域名，也不会重排。
  ///
  /// 只接受直接返回 200 的域名：旧域名现在会 301 到新域名，而跨域跳转会丢掉
  /// Authorization 头、POST 也不会被跟随，所以跳转域名一律视为不可用。
  Future<String> detectHost() async {
    // 手动指定的域名：直接用，挂了也不自动换（交给用户在设置里改）
    if (_manualHost.isNotEmpty) {
      _host = _manualHost;
      return _host;
    }
    // 每次启动跑一次图片线路竞速（手动指定图源时不跑）
    unawaited(_raceImagesOnce());
    if (await _probe(_host)) {
      _refreshHostsInBackground();
      return _host;
    }
    for (final h in await _candidates()) {
      if (h == _host) continue;
      if (await _probe(h)) {
        await _useHost(h);
        return h;
      }
    }
    // 内置 + 历史域名全挂：去站点网页里找「防失联地址」里的新域名
    await _discover(force: true);
    for (final h in await _candidates()) {
      if (await _probe(h)) {
        await _useHost(h);
        return h;
      }
    }
    return _host;
  }

  Future<void> _useHost(String h) async {
    _host = h;
    await _saveHost();
    _refreshHostsInBackground();
  }

  bool _imgRaced = false;

  Future<void> _raceImagesOnce() async {
    if (_imgRaced || _manualImgHost.isNotEmpty) return;
    _imgRaced = true;
    await raceImageHosts();
  }

  /// 后台刷新一次候选池（内部按 [_discoverInterval] 节流，正常时几天才抓一次网页）。
  void _refreshHostsInBackground() {
    if (_discovering) return;
    unawaited(_discover());
  }

  /// 单个域名是否「直连可用」（跳转不算数）。
  Future<bool> _probe(String h) async {
    try {
      final res = await _dio.get<dynamic>(
        'https://$h/api/home',
        queryParameters: {
          'page': 1,
          'pageSize': 1,
          'type': 'comic',
          'rankType': 0,
          'flag': 'true',
        },
        options: Options(followRedirects: false),
      );
      if (res.statusCode != 200) return false;
      final body = _decodeBody(res.data);
      return body != null && mwbInt(body['code']) == 200;
    } catch (_) {
      return false;
    }
  }

  /// 候选域名 = 内置列表 + 历史发现并验证过的域名。
  Future<List<String>> _candidates() async {
    final out = <String>[...hosts];
    try {
      final prefs = await SharedPreferences.getInstance();
      for (final h in prefs.getStringList(_prefsExtraHosts) ?? const <String>[]) {
        final t = h.trim().toLowerCase();
        if (t.isNotEmpty && !out.contains(t)) out.add(t);
      }
    } catch (_) {}
    return out;
  }

  /// 从站点网页里发现新域名，写进本地候选池备用。
  ///
  /// 站点换域名时一般会在网页上留「防失联地址」（首页 `<ul id="elink">` 区块），
  /// 所以抓这一块 + 页面上形似的域名，逐个用 `/api/home` 验证，通过的才保存。
  /// 默认有 [ _discoverInterval ] 节流，[force] 时无视节流（全站挂掉时的抢救）。
  Future<void> _discover({bool force = false}) async {
    if (_discovering) return;
    _discovering = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final last = prefs.getInt(_prefsHostsProbe) ?? 0;
      final now = DateTime.now().millisecondsSinceEpoch;
      if (!force && now - last < _discoverInterval.inMilliseconds) return;

      final bases = <String>{_host, ...hosts, ...await _candidates()};
      final found = <String>{};
      for (final base in bases) {
        try {
          final res = await _dio.get<dynamic>(
            'https://$base/',
            options: Options(followRedirects: true),
          );
          final html = res.data is String ? res.data as String : '';
          if (html.isEmpty) continue;
          final block =
              RegExp(r'id="elink"([\s\S]{0,2000}?)</ul>')
                  .firstMatch(html)
                  ?.group(1) ??
              '';
          for (final m in RegExp(
            r'https?://([a-zA-Z0-9.-]+\.[a-zA-Z]{2,})',
          ).allMatches('$block $html')) {
            final h = m.group(1)!.toLowerCase();
            if (h == base || _hostNoise.contains(h)) continue;
            final inBlock = block.toLowerCase().contains(h);
            // 区块里的链接一定收；页面别处的只收形似域名，免得把 CDN 当线路
            if (!inBlock && !h.contains('manwa')) continue;
            found.add(h);
          }
          if (found.isNotEmpty) break;
        } catch (_) {
          // 换下一个站点页
        }
      }

      if (found.isEmpty) return;
      final known = (await _candidates()).toSet();
      final fresh = <String>[];
      for (final h in found.take(6)) {
        if (known.contains(h) || _host == h) continue;
        if (await _probe(h)) fresh.add(h);
      }
      final list = [...prefs.getStringList(_prefsExtraHosts) ?? const <String>[]];
      for (final h in fresh) {
        if (!list.contains(h)) list.add(h);
      }
      if (fresh.isNotEmpty) {
        await prefs.setStringList(_prefsExtraHosts, list.take(12).toList());
      }
      await prefs.setInt(_prefsHostsProbe, now);
    } catch (_) {
      // 发现失败不影响正常使用
    } finally {
      _discovering = false;
    }
  }

  Future<void> _saveHost() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefsHost, _host);
    } catch (_) {}
  }

  // ── 线路设置（站点域名 / 图片源） ───────────────────────────────

  static final RegExp _imgHostRe = RegExp(_imageHostPattern, caseSensitive: false);

  /// 取图时实际生效的图片源。
  String get effectiveImageHost =>
      _manualImgHost.isNotEmpty ? _manualImgHost : _imgHost;

  /// 把图片地址的域名换成 [host]；不是已知图源地址就原样返回。
  String rewriteImageHost(String url, String host) {
    final value = url.trim();
    if (value.isEmpty) return '';
    final v = value.startsWith('//') ? 'https:$value' : value;
    return v.replaceFirstMapped(
      RegExp(r'^(https?://)([^/]+)', caseSensitive: false),
      (m) {
        final cur = m.group(2)!.toLowerCase();
        if (!_imgHostRe.hasMatch(cur)) return m.group(0)!;
        return 'https://$host';
      },
    );
  }

  Future<void> _saveImageHost() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefsImageHost, _imgHost);
    } catch (_) {}
  }

  /// 手动指定站点域名；传 null / 'auto' 表示恢复自动。
  Future<void> setManualHost(String? host) async {
    final h = (host ?? '').trim();
    _manualHost = (h.isEmpty || h == 'auto') ? '' : h;
    if (_manualHost.isNotEmpty) _host = _manualHost;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefsHostManual, _manualHost.isEmpty ? 'auto' : _manualHost);
    } catch (_) {}
  }

  /// 手动指定图片源；传 null / 'auto' 表示恢复自动竞速。
  Future<void> setManualImageHost(String? host) async {
    final h = (host ?? '').trim();
    _manualImgHost = (h.isEmpty || h == 'auto') ? '' : h;
    if (_manualImgHost.isNotEmpty) _imgHost = _manualImgHost;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefsImageManual, _manualImgHost.isEmpty ? 'auto' : _manualImgHost);
    } catch (_) {}
  }

  /// 线路竞速：并发拉同一个图片地址（只取前 1KB），耗时最短的线路胜出。
  ///
  /// [sampleUrl] 为空时用各线路根地址估算握手延迟。手动指定了图片源就不竞速。
  Future<String> raceImageHosts({String? sampleUrl}) async {
    if (_manualImgHost.isNotEmpty) return _manualImgHost;
    if (_imgRacing) return _imgHost;
    _imgRacing = true;
    final results = <String, int>{};
    try {
      await Future.wait(
        imageHosts.map((h) async {
          final url = sampleUrl == null || sampleUrl.isEmpty
              ? 'https://$h/'
              : rewriteImageHost(sampleUrl, h);
          final token = CancelToken();
          final sw = Stopwatch()..start();
          try {
            await _dio.get<List<int>>(
              url,
              cancelToken: token,
              options: Options(
                responseType: ResponseType.bytes,
                followRedirects: true,
                headers: {
                  'User-Agent': _ua,
                  'Referer': 'https://$_host/',
                  'Range': 'bytes=0-1023',
                },
                receiveTimeout: const Duration(seconds: 6),
                sendTimeout: const Duration(seconds: 6),
              ),
            );
            sw.stop();
            results[h] = sw.elapsedMilliseconds;
          } catch (_) {
            token.cancel();
          }
        }),
      );
      if (results.isEmpty) return _imgHost;
      final best = results.entries
          .reduce((a, b) => a.value <= b.value ? a : b)
          .key;
      if (best != _imgHost) {
        _imgHost = best;
        await _saveImageHost();
      }
      return best;
    } finally {
      _imgRacing = false;
    }
  }

  /// 各站点域名的延迟（毫秒，null 表示不可用），用于设置页展示。
  Future<Map<String, int?>> measureHosts() async {
    final out = <String, int?>{};
    final list = <String>[...hosts];
    for (final h in await _candidates()) {
      if (!list.contains(h)) list.add(h);
    }
    await Future.wait(
      list.map((h) async {
        final sw = Stopwatch()..start();
        final ok = await _probe(h);
        sw.stop();
        out[h] = ok ? sw.elapsedMilliseconds : null;
      }),
    );
    return out;
  }

  /// 各图片源的延迟（毫秒，null 表示不可用），用于设置页展示。
  Future<Map<String, int?>> measureImageHosts({String? sampleUrl}) async {
    final out = <String, int?>{};
    await Future.wait(
      imageHosts.map((h) async {
        final url = sampleUrl == null || sampleUrl.isEmpty
            ? 'https://$h/'
            : rewriteImageHost(sampleUrl, h);
        final token = CancelToken();
        final sw = Stopwatch()..start();
        try {
          final res = await _dio.get<List<int>>(
            url,
            cancelToken: token,
            options: Options(
              responseType: ResponseType.bytes,
              followRedirects: true,
              headers: {
                'User-Agent': _ua,
                'Referer': 'https://$_host/',
                'Range': 'bytes=0-1023',
              },
              receiveTimeout: const Duration(seconds: 6),
              sendTimeout: const Duration(seconds: 6),
            ),
          );
          sw.stop();
          final code = res.statusCode ?? 0;
          out[h] = (code >= 200 && code < 400) ? sw.elapsedMilliseconds : null;
        } catch (_) {
          token.cancel();
          out[h] = null;
        }
      }),
    );
    return out;
  }

  // ── 底层请求 ────────────────────────────────────────────────────

  Map<String, dynamic>? _decodeBody(dynamic raw) {
    dynamic data = raw;
    if (data is String) {
      final t = data.trim();
      if (t.isEmpty) return null;
      try {
        data = jsonDecode(t);
      } catch (_) {
        return null;
      }
    }
    if (data is Map) return Map<String, dynamic>.from(data);
    return null;
  }

  /// 3xx 跳转的目标域名；不是跳转或域名没变时返回 null。
  String? _redirectHost(Response<dynamic> res) {
    final code = res.statusCode ?? 0;
    if (code != 301 && code != 302 && code != 307 && code != 308) return null;
    final loc = res.headers.value('location');
    if (loc == null || loc.trim().isEmpty) return null;
    final uri = Uri.tryParse(loc.trim(),);
    final host = uri?.host ?? '';
    if (host.isEmpty || host == _host) return null;
    return host;
  }

  Future<Map<String, dynamic>> _request(
    String path, {
    Map<String, dynamic>? query,
    Map<String, dynamic>? body,
    String method = 'GET',
    bool auth = false,
    Duration? timeout,

    /// 少数接口（如 `/user/captcha`）没有 `code` 信封，需要跳过 code 校验。
    bool requireCode = true,

    /// 已经为跳转重试过一次，不再递归。
    bool retried = false,
  }) async {
    final headers = <String, String>{'Referer': 'https://$_host/'};
    if (auth && _token.isNotEmpty) {
      headers['Authorization'] = 'Bearer $_token';
    }
    if (body != null) headers['Content-Type'] = 'application/json';
    try {
      final res = await _dio.request<dynamic>(
        '$_base$path',
        queryParameters: query,
        data: body == null ? null : jsonEncode(body),
        options: Options(
          method: method,
          headers: headers,
          sendTimeout: timeout,
          receiveTimeout: timeout,
        ),
      );
      final movedTo = _redirectHost(res);
      if (movedTo != null && !retried) {
        // 站点换域名了：切过去再发一次，避免跨域丢 Authorization / POST 拿不到响应
        _host = movedTo;
        unawaited(_saveHost());
        return await _request(
          path,
          query: query,
          body: body,
          method: method,
          auth: auth,
          timeout: timeout,
          requireCode: requireCode,
          retried: true,
        );
      }
      if (res.statusCode == 401) {
        _clearAuthMemory();
        throw MwbApiException('登录已过期，请重新登录', code: 401);
      }
      final data = _decodeBody(res.data);
      if (data == null) {
        throw MwbApiException('接口返回异常（HTTP ${res.statusCode}）');
      }
      final code = mwbInt(data['code']);
      if (requireCode && code != 200) {
        final msg = mwbStr(data['msg']).trim();
        throw MwbApiException(
          msg.isNotEmpty ? msg : '接口异常（code=$code）',
          code: code,
        );
      }
      return data;
    } on DioException catch (e) {
      throw MwbApiException('网络请求失败：${e.message ?? e.type.name}');
    }
  }

  Map<String, dynamic> _data(Map<String, dynamic> body) {
    final d = body['data'];
    if (d is Map) return Map<String, dynamic>.from(d);
    return <String, dynamic>{};
  }

  // ── 列表（首页 / 分类 / 搜索） ─────────────────────────────────

  static const _typeKeys = <String, String>{
    'comic': 'comicList',
    'xuanhuan': 'xuanhuanList',
    'gufeng': 'gufengList',
    'xiaoyuan': 'xiaoyuanList',
    'vip': 'vipList',
  };

  /// 首页栏目：每页固定 6 条（服务端限制），[page] 从 1 开始，最多 20 页。
  Future<({List<Comic> list, int total})> homeList({
    required String type,
    int rank = 0,
    int page = 1,
  }) async {
    final body = await _request(
      '/home',
      query: {
        'page': page,
        'pageSize': 12,
        'type': type,
        'rankType': rank,
        'flag': 'true',
      },
    );
    final data = _data(body);
    final key = _typeKeys[type] ?? 'comicList';
    final raw = data[key];
    final items = raw is List
        ? raw
              .whereType<Map>()
              .map((e) => Comic.fromListItem(Map<String, dynamic>.from(e)))
              .where((c) => c.id.isNotEmpty && c.title.isNotEmpty)
              .toList()
        : <Comic>[];
    return (list: items, total: mwbInt(data['total']));
  }

  /// 分类列表：POST /cate/{tag}，每页 [pageSize] 条，有真实 total。
  Future<({List<Comic> list, int total})> categoryList({
    String tag = '',
    int page = 1,
    int pageSize = 12,
  }) async {
    final body = await _request(
      '/cate/${tag.isEmpty ? 'comic' : tag}',
      method: 'POST',
      body: {
        'page': {'page': page, 'pageSize': pageSize},
        'category': tag.isEmpty ? 'comic' : 'comic',
        'sort': 0,
        'comic': {'status': -1, 'day': 0, 'tag': '', 'level': 0, 'areaId': 0},
        'video': {
          'year': 0,
          'typeId': 0,
          'typeId1': 0,
          'area': '',
          'lang': '',
          'status': -1,
          'day': 0,
        },
        'novel': {'status': -1, 'day': 0, 'sortId': 0, 'level': 0},
      },
    );
    final data = _data(body);
    final raw = data['list'];
    final items = raw is List
        ? raw
              .whereType<Map>()
              .map((e) => Comic.fromListItem(Map<String, dynamic>.from(e)))
              .where((c) => c.id.isNotEmpty && c.title.isNotEmpty)
              .toList()
        : <Comic>[];
    return (list: items, total: mwbInt(data['total']));
  }

  Future<({List<Comic> list, int total})> search(
    String keyword, {
    int page = 1,
    int pageSize = 24,
  }) async {
    final body = await _request(
      '/search',
      query: {
        'keyword': keyword,
        'type': 'mh',
        'page': page,
        'pageSize': pageSize,
      },
    );
    final data = _data(body);
    final raw = data['list'];
    final items = raw is List
        ? raw
              .whereType<Map>()
              .map((e) => Comic.fromListItem(Map<String, dynamic>.from(e)))
              .where((c) => c.id.isNotEmpty && c.title.isNotEmpty)
              .toList()
        : <Comic>[];
    return (list: items, total: mwbInt(data['total']));
  }

  // ── 详情与章节 ─────────────────────────────────────────────────

  Future<Comic> comicDetail(String id) async {
    final body = await _request('/comic/${Uri.encodeComponent(id)}');
    return Comic.fromDetail(_data(body));
  }

  /// 全部章节（按 sortId 升序）。
  Future<List<Chapter>> chapters(String comicId) async {
    final first = await _request(
      '/comic/chapter',
      query: {'comicId': comicId, 'page': 1, 'pageSize': 1},
    );
    final total = mwbInt(
      (first['pagination'] is Map) ? (first['pagination'] as Map)['total'] : 0,
    );
    if (total <= 0) return const [];
    final all = await _request(
      '/comic/chapter',
      query: {'comicId': comicId, 'page': 1, 'pageSize': total},
    );
    final raw = all['data'];
    if (raw is! List) return const [];
    final list = raw
        .whereType<Map>()
        .map((e) => Chapter.fromJson(Map<String, dynamic>.from(e)))
        .where((c) => c.uuid.isNotEmpty)
        .toList();
    list.sort((a, b) => a.index == b.index ? 0 : (a.index < b.index ? -1 : 1));
    // 同名同序号的重复章节去掉（站点偶尔会挂重复）
    final seen = <String>{};
    return list.where((c) => seen.add('${c.index}|${c.name}')).toList();
  }

  /// 一话的图片地址（[pageSize] 一次最多 100 张）。
  ///
  /// 会带上 `image_source` 让服务端直接返回当前图源线路的地址，并把返回里
  /// 的历史图源域名统一改写到当前图源。
  Future<List<String>> chapterImageUrls(String chapterId) async {
    final imgSource = 'https://$effectiveImageHost';
    final body = await _request(
      '/comic/image/${Uri.encodeComponent(chapterId)}',
      query: {'page': 1, 'page_size': 1, 'image_source': imgSource},
    );
    final data = _data(body);
    final pagination = data['pagination'] is Map
        ? Map<String, dynamic>.from(data['pagination'] as Map)
        : const <String, dynamic>{};
    final total = mwbInt(pagination['total']);
    if (total <= 0) return const [];
    final pageSize = total.clamp(1, 100);
    final first = await _request(
      '/comic/image/${Uri.encodeComponent(chapterId)}',
      query: {'page': 1, 'page_size': pageSize, 'image_source': imgSource},
    );
    final firstData = _data(first);
    final pages = mwbInt(
      (firstData['pagination'] is Map)
          ? (firstData['pagination'] as Map)['total_pages']
          : 1,
    );
    final urls = <String>[];
    void take(Map<String, dynamic> d) {
      final raw = d['images'];
      if (raw is! List) return;
      for (final e in raw) {
        if (e is Map) {
          final u = mwbStr(e['url']).trim();
          if (u.isNotEmpty) {
            urls.add(rewriteImageHost(u, effectiveImageHost));
          }
        }
      }
    }

    take(firstData);
    for (var p = 2; p <= (pages <= 0 ? 1 : pages); p++) {
      final body = await _request(
        '/comic/image/${Uri.encodeComponent(chapterId)}',
        query: {
          'page': p,
          'page_size': pageSize,
          'image_source': imgSource,
        },
      );
      take(_data(body));
    }
    return urls;
  }

  /// 阅读器/离线下载统一入口：给漫画 id + 话 id，返回带图片地址的章节详情。
  Future<ChapterDetail> chapter(
    String comicId,
    String chapterId, {
    String comicName = '',
    String chapterName = '',
    int index = 0,
  }) async {
    final urls = await chapterImageUrls(chapterId);
    return ChapterDetail(
      uuid: chapterId,
      name: chapterName,
      index: index,
      contents: urls,
      comicName: comicName,
      comicPathWord: comicId,
    );
  }

  Future<ChapterDetail> chapterRetry(
    String comicId,
    String chapterId, {
    String comicName = '',
    String chapterName = '',
    int index = 0,
  }) async {
    await Future<void>.delayed(const Duration(milliseconds: 600));
    return chapter(
      comicId,
      chapterId,
      comicName: comicName,
      chapterName: chapterName,
      index: index,
    );
  }

  // ── 图片（下载 + 解密） ────────────────────────────────────────

  /// 拉一张章节图片，返回已解密的字节。
  ///
  /// 按「当前图源 → 其它图源」依次尝试，某条线路挂了自动换下一条；
  /// 自动模式下会把能用的线路记住，下次直接用。
  Future<Uint8List> imageBytes(String url) async {
    if (url.trim().isEmpty) throw MwbApiException('图片地址为空');
    final tried = <String>{};
    final order = <String>[
      rewriteImageHost(url, effectiveImageHost),
      for (final h in imageHosts) rewriteImageHost(url, h),
      url,
    ];
    Object? lastError;
    var first = true;
    for (final u in order) {
      if (u.isEmpty || !tried.add(u)) continue;
      try {
        // 首选线路给足 30s；备用线路只等 8s，避免卡在挂掉的线路上
        final wait = Duration(seconds: first ? 30 : 8);
        first = false;
        final raw = await _fetchImageBytes(u, timeout: wait);
        if (raw.isEmpty) throw MwbApiException('图片为空：$u');
        if (_manualImgHost.isEmpty) {
          final authority = Uri.tryParse(u)?.authority ?? '';
          if (authority.isNotEmpty && authority != _imgHost) {
            _imgHost = authority;
            unawaited(_saveImageHost());
          }
        }
        return decryptImage(raw);
      } catch (e) {
        lastError = e;
      }
    }
    throw lastError is MwbApiException
        ? lastError
        : MwbApiException('图片加载失败：$url');
  }

  Future<Uint8List> _fetchImageBytes(
    String url, {
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final res = await _dio.get<List<int>>(
      url,
      options: Options(
        responseType: ResponseType.bytes,
        followRedirects: true,
        headers: {
          'User-Agent': _ua,
          'Referer': 'https://$_host/',
          'Accept': 'image/avif,image/webp,image/*,*/*;q=0.8',
        },
        receiveTimeout: timeout,
      ),
    );
    final code = res.statusCode ?? 0;
    if (code < 200 || code >= 300) {
      throw MwbApiException('图片请求失败（HTTP $code）：$url');
    }
    return Uint8List.fromList(res.data ?? const <int>[]);
  }

  /// 图片解密；已经是正常图片（jpeg/png/gif/webp/bmp）时原样返回。
  static Uint8List decryptImage(Uint8List raw) {
    if (_isImage(raw) || raw.length < 32) return raw;
    try {
      final iv = raw.sublist(0, 16);
      final cipherText = raw.sublist(16);
      final cipher = pc.CBCBlockCipher(pc.AESEngine())
        ..init(
          false,
          pc.ParametersWithIV(pc.KeyParameter(utf8.encode(_imageKey)), iv),
        );
      final out = Uint8List(cipherText.length);
      for (var off = 0; off < cipherText.length; off += 16) {
        cipher.processBlock(cipherText, off, out, off);
      }
      // 去 PKCS7
      final pad = out.isNotEmpty ? out.last : 0;
      if (pad >= 1 && pad <= 16 && out.length >= pad) {
        final stripped = Uint8List.sublistView(out, 0, out.length - pad);
        if (_isImage(stripped)) return stripped;
      }
      if (_isImage(out)) return out;
    } catch (_) {
      // 解密失败就原样返回，交给图片解码报错
    }
    return raw;
  }

  static bool _isImage(Uint8List b) {
    if (b.length < 12) return false;
    final isJpeg = b[0] == 0xFF && b[1] == 0xD8;
    final isPng = b[0] == 0x89 && b[1] == 0x50;
    final isGif = b[0] == 0x47 && b[1] == 0x49 && b[2] == 0x46;
    final isBmp = b[0] == 0x42 && b[1] == 0x4D;
    final isWebp = b[0] == 0x52 && b[1] == 0x49 && b[2] == 0x46 && b[3] == 0x46;
    return isJpeg || isPng || isGif || isBmp || isWebp;
  }

  // ── 账号 ───────────────────────────────────────────────────────

  Future<({String imageBase64, String captchaId})> captcha() async {
    final body = await _request('/user/captcha', requireCode: false);
    final src = body['data'] is Map
        ? Map<String, dynamic>.from(body['data'] as Map)
        : body;
    final img = mwbStr(src['img']).trim();
    final id = mwbStr(src['captchaId']).trim();
    if (img.isEmpty || id.isEmpty) {
      throw MwbApiException('验证码加载失败');
    }
    return (imageBase64: img, captchaId: id);
  }

  Future<Map<String, dynamic>> login(String username, String password) async {
    final body = await _request(
      '/user/login',
      method: 'POST',
      body: {'username': username, 'password': password},
    );
    return _applyAuth(_data(body), username, '');
  }

  Future<void> register({
    required String username,
    required String password,
    required String captchaId,
    required String captchaCode,
    String email = '',
    String nickname = '',
  }) async {
    final payload = <String, dynamic>{
      'username': username,
      'password': password,
      'captchaId': captchaId,
      'captchaCode': captchaCode,
    };
    if (email.isNotEmpty) payload['email'] = email;
    if (nickname.isNotEmpty) payload['nickname'] = nickname;
    final body = await _request(
      '/user/register',
      method: 'POST',
      body: payload,
    );
    _applyAuth(_data(body), username, nickname);
  }

  /// 解析登录/注册返回的 token，写进内存和本地。
  Map<String, dynamic> _applyAuth(
    Map<String, dynamic> data,
    String fallbackName,
    String fallbackNick,
  ) {
    final nested = data['data'] is Map
        ? Map<String, dynamic>.from(data['data'] as Map)
        : const <String, dynamic>{};
    final token = mwbStr(
      mwbStr(nested['token']).isEmpty ? data['token'] : nested['token'],
    ).trim();
    if (token.isEmpty) {
      throw MwbApiException('登录失败：未获取到 token');
    }
    _token = token;
    _userId = mwbStr(
      mwbStr(nested['userId']).isEmpty
          ? mwbStr(data['userId']).isEmpty
                ? nested['user_id']
                : data['userId']
          : nested['userId'],
    );
    _nickname =
        mwbStr(
          mwbStr(nested['nickname']).isEmpty
              ? data['nickname']
              : nested['nickname'],
        ).trim().isEmpty
        ? fallbackNick
        : mwbStr(
            mwbStr(nested['nickname']).isEmpty
                ? data['nickname']
                : nested['nickname'],
          ).trim();
    _avatar = mwbStr(
      mwbStr(nested['avatar']).isEmpty ? data['avatar'] : nested['avatar'],
    ).trim();
    _userName = fallbackName.isNotEmpty
        ? fallbackName
        : mwbStr(
            mwbStr(nested['username']).isEmpty
                ? data['username']
                : nested['username'],
          ).trim();
    unawaited(_saveAuth());
    return {...data, 'token': token, 'userId': _userId, 'nickname': _nickname};
  }

  Future<void> _saveAuth() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefsToken, _token);
      await prefs.setString(_prefsUser, _userName);
      await prefs.setString('${_prefsUser}_nick', _nickname);
      await prefs.setString('${_prefsUser}_uid', _userId);
      await prefs.setString(_prefsAvatar, _avatar);
    } catch (_) {}
  }

  Future<void> refreshProfile() async {
    if (!loggedIn) return;
    try {
      final body = await _request('/user/info', auth: true);
      final data = body['data'] is Map
          ? Map<String, dynamic>.from(body['data'] as Map)
          : body;
      final nick = mwbStr(data['nickname']).trim();
      final name = mwbStr(data['username']).trim();
      final avatar = mwbStr(data['avatar']).trim();
      if (nick.isNotEmpty) _nickname = nick;
      if (name.isNotEmpty) _userName = name;
      if (avatar.isNotEmpty) _avatar = avatar;
      await _saveAuth();
    } catch (_) {
      // 资料补全失败无所谓
    }
  }

  Future<void> logout() async {
    _clearAuthMemory();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_prefsToken);
      await prefs.remove(_prefsUser);
      await prefs.remove('${_prefsUser}_nick');
      await prefs.remove('${_prefsUser}_uid');
      await prefs.remove(_prefsAvatar);
    } catch (_) {}
  }

  void _clearAuthMemory() {
    _token = '';
    _userName = '';
    _nickname = '';
    _avatar = '';
    _userId = '';
  }

  // ── 评论 ───────────────────────────────────────────────────────

  /// 漫画评论列表（`/api/comments`）。
  Future<({List<MwbComment> list, int total})> comments(
    String comicId, {
    int page = 1,
    int pageSize = 20,
    String sort = 'hot',
  }) async {
    final body = await _request(
      '/comments',
      query: {
        'comic_id': comicId,
        'page': page,
        'page_size': pageSize,
        'sort': sort,
      },
    );
    final data = _data(body);
    final raw = data['list'];
    final list = raw is List
        ? raw
              .whereType<Map>()
              .map((e) => MwbComment.fromJson(Map<String, dynamic>.from(e)))
              .toList()
        : <MwbComment>[];
    return (list: list, total: mwbInt(data['total']));
  }

  /// 发评论 / 回复。`parentId` 为 0 时是评论漫画，否则回复某条评论。
  Future<void> postComment(
    String comicId,
    String content, {
    int parentId = 0,
  }) async {
    if (!loggedIn) throw MwbApiException('请先登录漫屋吧账号');
    await _request(
      '/comment',
      method: 'POST',
      auth: true,
      body: {
        'comic_id': comicId,
        'content': content,
        'parent_id': parentId,
        'reply_to_id': parentId == 0 ? '' : '$parentId',
      },
    );
  }

  // ── 收藏 ───────────────────────────────────────────────────────

  Future<bool> isFavorite(String comicId) async {
    if (!loggedIn) return false;
    try {
      final body = await _request(
        '/user/favorite/check',
        query: {'comic_id': comicId},
        auth: true,
      );
      final d = body['data'];
      if (d is bool) return d;
      if (d is num) return d != 0;
      if (d is Map) {
        for (final key in ['isFavorite', 'favorite', 'collected', 'ok']) {
          if (d[key] is bool) return d[key] as bool;
          if (d[key] is num) return (d[key] as num) != 0;
        }
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  Future<void> favoriteAdd(String comicId) => _favoriteOp('add', comicId);

  Future<void> favoriteRemove(String comicId) => _favoriteOp('delete', comicId);

  Future<void> _favoriteOp(String op, String comicId) async {
    if (!loggedIn) throw MwbApiException('请先登录漫屋吧账号');
    // 站点只接受表单（application/x-www-form-urlencoded）
    try {
      for (var attempt = 0; ; attempt++) {
        final res = await _dio.post<dynamic>(
          '$_base/user/favorite/$op',
          data: 'comic_id=${Uri.encodeQueryComponent(comicId)}&category_id=0',
          options: Options(
            headers: {
              'Referer': 'https://$_host/',
              'Authorization': 'Bearer $_token',
              'Content-Type': 'application/x-www-form-urlencoded',
            },
          ),
        );
        final movedTo = _redirectHost(res);
        if (movedTo != null && attempt == 0) {
          _host = movedTo;
          unawaited(_saveHost());
          continue;
        }
        final body = _decodeBody(res.data);
        final code = mwbInt(body?['code']);
        if (code != 200) {
          throw MwbApiException(
            mwbStr(body?['msg']).trim().isEmpty
                ? '收藏操作失败（code=$code）'
                : mwbStr(body?['msg']).trim(),
          );
        }
        return;
      }
    } on DioException catch (e) {
      throw MwbApiException('收藏操作失败：${e.message ?? e.type.name}');
    }
  }

  /// 账号收藏列表。返回结构在不同域名下略有差异，这里做兼容解析。
  Future<({List<Comic> list, int total})> favorites({
    int page = 1,
    int pageSize = 20,
  }) async {
    if (!loggedIn) return (list: const <Comic>[], total: 0);
    final body = await _request(
      '/user/favorites',
      query: {'page': page, 'page_size': pageSize},
      auth: true,
    );
    final data = body['data'];
    List<dynamic> raw = const [];
    int total = 0;
    Map<String, dynamic> container = const {};
    if (data is List) {
      raw = data;
    } else if (data is Map) {
      container = Map<String, dynamic>.from(data);
      for (final key in ['list', 'items', 'data', 'rows']) {
        final v = container[key];
        if (v is List) {
          raw = v;
          break;
        }
      }
    }
    total = mwbInt(container['total']);
    if (total == 0) {
      final pg = container['pagination'];
      if (pg is Map) total = mwbInt(pg['total']);
    }
    final items = raw
        .whereType<Map>()
        .map((e) {
          final m = Map<String, dynamic>.from(e);
          // 收藏条目可能把漫画信息包在 comic / comicInfo 里
          for (final key in ['comic', 'comicInfo', 'comic_info']) {
            if (m[key] is Map) {
              return Comic.fromListItem(
                Map<String, dynamic>.from(m[key] as Map),
              );
            }
          }
          return Comic.fromListItem(m);
        })
        .where((c) => c.id.isNotEmpty && c.title.isNotEmpty)
        .toList();
    if (total == 0) total = items.length;
    return (list: items, total: total);
  }
}
