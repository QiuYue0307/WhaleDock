import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../theme.dart';
import '../theme/tokens.dart';
import '../util/file_service.dart';

/// 工作区图片：按需拉字节、显示、可全屏/保存/分享
///
/// 生成图与工作区里的图片都用它；拿不到字节时显示占位，不影响对话阅读。
class WorkspaceImage extends StatefulWidget {
  final String path;
  final Future<Uint8List?> Function(String path) fetch;
  final double height;

  const WorkspaceImage({
    super.key,
    required this.path,
    required this.fetch,
    this.height = 220,
  });

  @override
  State<WorkspaceImage> createState() => _WorkspaceImageState();
}

class _WorkspaceImageState extends State<WorkspaceImage> {
  Uint8List? _bytes;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final b = await widget.fetch(widget.path);
    if (!mounted) return;
    setState(() {
      _bytes = b;
      _loading = false;
    });
  }

  String get _name {
    final parts = widget.path.split('/');
    return parts.isEmpty ? 'image.png' : parts.last;
  }

  void _fullscreen(Uint8List bytes) {
    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.black,
        insetPadding: const EdgeInsets.all(12),
        child: Stack(
          children: [
            InteractiveViewer(child: Image.memory(bytes, fit: BoxFit.contain)),
            Positioned(
              right: 4,
              top: 4,
              child: IconButton(
                onPressed: () => Navigator.of(ctx).pop(),
                icon: const Icon(Icons.close, color: Colors.white),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _menu(Uint8List bytes) async {
    final act = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.download_outlined),
              title: const Text('保存到相册'),
              onTap: () => Navigator.of(ctx).pop('save'),
            ),
            ListTile(
              leading: const Icon(Icons.ios_share),
              title: const Text('分享'),
              onTap: () => Navigator.of(ctx).pop('share'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || act == null) return;
    if (act == 'save') {
      final path = await FileService.saveImage(bytes, _name);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(path.isEmpty
              ? '保存失败${FileService.lastError.isEmpty ? '' : '：${FileService.lastError}'}'
              : '已保存到相册'),
        ),
      );
    } else {
      final path = await FileService.writeExport(_name, bytes);
      if (!mounted) return;
      if (path.isEmpty) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('分享失败')));
        return;
      }
      await FileService.shareFile(path, mime: 'image/png');
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return Container(
        height: widget.height,
        margin: const EdgeInsets.only(bottom: WD.gap8),
        decoration: BoxDecoration(
          color: WhaleColors.bg,
          borderRadius: BorderRadius.circular(WD.bubbleRadius),
        ),
        alignment: Alignment.center,
        child: const SizedBox(
          width: 16,
          height: 16,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      );
    }
    final bytes = _bytes;
    if (bytes == null) {
      return Container(
        height: 80,
        margin: const EdgeInsets.only(bottom: WD.gap8),
        decoration: BoxDecoration(
          color: WhaleColors.bg,
          borderRadius: BorderRadius.circular(WD.bubbleRadius),
        ),
        alignment: Alignment.center,
        child: Text(
          '无法显示图片',
          style: TextStyle(fontSize: WD.fontAux, color: WhaleColors.textGrey),
        ),
      );
    }
    return GestureDetector(
      onTap: () => _fullscreen(bytes),
      onLongPress: () => _menu(bytes),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(WD.bubbleRadius),
        child: Image.memory(
          bytes,
          height: widget.height,
          fit: BoxFit.cover,
          cacheWidth: 900,
        ),
      ),
    );
  }
}
