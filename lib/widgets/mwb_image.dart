import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import '../api/mwb_api.dart';
import '../theme/copy_theme.dart';

/// 图片统一入口：网络图走 [MwbApi.imageBytes]（含 AES 解密），
/// 结果在磁盘缓存一份，避免翻回上一话时重复下载。
class MwbImages {
  MwbImages._();

  static final Map<String, Uint8List> _memory = <String, Uint8List>{};
  static const _memoryLimit = 60;
  static Directory? _dir;
  static final Map<String, Future<Uint8List>> _inflight = {};

  static Future<Directory?> _cacheDir() async {
    if (_dir != null) return _dir;
    try {
      final base = await getApplicationCacheDirectory();
      final dir = Directory('${base.path}/mwb_images');
      if (!await dir.exists()) await dir.create(recursive: true);
      _dir = dir;
      return dir;
    } catch (_) {
      return null;
    }
  }

  static File? _fileFor(Directory? dir, String key) {
    if (dir == null) return null;
    final hash = sha1.convert(utf8.encode(key)).toString();
    return File('${dir.path}/$hash.img');
  }

  /// 取图片字节：内存 → 磁盘 → 网络（解密）→ 回写磁盘。
  static Future<Uint8List> bytes(String url) {
    final cached = _memory[url];
    if (cached != null) return Future.value(cached);
    final pending = _inflight[url];
    if (pending != null) return pending;
    final future = _load(url);
    _inflight[url] = future;
    return future.whenComplete(() => _inflight.remove(url));
  }

  static Future<Uint8List> _load(String url) async {
    final dir = await _cacheDir();
    final file = _fileFor(dir, url);
    if (file != null && await file.exists()) {
      try {
        final data = await file.readAsBytes();
        if (data.isNotEmpty) {
          _remember(url, data);
          return data;
        }
      } catch (_) {
        // 缓存坏了就重新下载
      }
    }
    final data = await MwbApi.instance.imageBytes(url);
    _remember(url, data);
    if (file != null) {
      unawaited(file.writeAsBytes(data, flush: true).catchError((_) => file));
    }
    return data;
  }

  static void _remember(String url, Uint8List data) {
    if (_memory.length >= _memoryLimit) {
      _memory.remove(_memory.keys.first);
    }
    _memory[url] = data;
  }
}

/// 一个按 URL 缓存（走 Flutter imageCache）的 ImageProvider。
class MwbImage extends ImageProvider<MwbImage> {
  const MwbImage(this.url);

  final String url;

  @override
  Future<MwbImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture<MwbImage>(this);

  @override
  ImageStreamCompleter loadImage(MwbImage key, ImageDecoderCallback decode) {
    return MultiFrameImageStreamCompleter(
      codec: _codec(key.url, decode),
      scale: 1,
      debugLabel: key.url,
    );
  }

  Future<ui.Codec> _codec(String url, ImageDecoderCallback decode) async {
    final bytes = await MwbImages.bytes(url);
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    return decode(buffer);
  }

  @override
  bool operator ==(Object other) => other is MwbImage && other.url == url;

  @override
  int get hashCode => url.hashCode;
}

/// 本地离线文件也能用同一个组件显示。
ImageProvider mwbSource(String source) {
  if (source.startsWith('/') || source.startsWith('file://')) {
    return FileImage(File(source.replaceFirst('file://', '')));
  }
  return MwbImage(source);
}

/// 通用封面：圆角 + 灰底占位 + 失败图标。
class MwbCover extends StatelessWidget {
  const MwbCover({
    super.key,
    required this.url,
    this.radius = CopyStyle.cardRadius,
    this.fit = BoxFit.cover,
  });

  final String url;
  final double radius;
  final BoxFit fit;

  @override
  Widget build(BuildContext context) {
    final bg = CopyStyle.placeholderBg(context);
    if (url.isEmpty) {
      return ColoredBox(
        color: bg,
        child: Icon(
          Icons.image_outlined,
          size: 22,
          color: CopyStyle.subColor(context),
        ),
      );
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: Image(
        image: MwbImage(url),
        fit: fit,
        width: double.infinity,
        height: double.infinity,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => ColoredBox(
          color: bg,
          child: Icon(
            Icons.broken_image_outlined,
            size: 22,
            color: CopyStyle.subColor(context),
          ),
        ),
        frameBuilder: (_, child, frame, sync) {
          if (sync) return child;
          // 图解码出第一帧前先铺灰底，出帧后再淡入，避免封面「啪」地弹出来
          return Stack(
            fit: StackFit.expand,
            children: [
              ColoredBox(color: bg),
              AnimatedOpacity(
                opacity: frame == null ? 0 : 1,
                duration: const Duration(milliseconds: 280),
                curve: Curves.easeOut,
                child: child,
              ),
            ],
          );
        },
      ),
    );
  }
}
