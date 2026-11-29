import 'package:flutter/material.dart';

import '../container/runtime_env.dart';
import '../store.dart';
import '../theme.dart';
import '../widgets/zoom_sheet.dart';

/// 工作台设置：缩放比例与全屏方向
///
/// 与其他设置项一致做成独立页面，不再挤在选项首页里
class WorkbenchSettingsPage extends StatefulWidget {
  const WorkbenchSettingsPage({super.key});

  @override
  State<WorkbenchSettingsPage> createState() => _WorkbenchSettingsPageState();
}

class _WorkbenchSettingsPageState extends State<WorkbenchSettingsPage> {
  double _zoom = 0.75;
  String _orient = 'auto';
  int _port = 3081;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final zoom = await Store.workbenchZoom();
    final orient = await Store.workbenchOrientation();
    final port = await Store.defaultPort();
    if (!mounted) return;
    setState(() {
      _zoom = zoom;
      _orient = orient;
      _port = port;
      _loaded = true;
    });
  }

  /// 默认端口：写入 Store 并同步到 .whaledock/port（start.sh 启动时优先用它，
  /// 被占用时从它起自动顺延）。工作台标签展示的是实际启动端口
  Future<void> _editPort() async {
    final controller = TextEditingController(text: '$_port');
    final v = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('默认端口'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: controller,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(hintText: '3081'),
            ),
            const SizedBox(height: 8),
            Text('范围 1024-65535；被占用时从该端口起自动顺延，工作台显示实际端口',
                style: TextStyle(fontSize: 11, color: WhaleColors.textGrey)),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(
            onPressed: () {
              final n = int.tryParse(controller.text.trim());
              if (n == null || n < 1024 || n > 65535) {
                ScaffoldMessenger.of(ctx)
                  ..removeCurrentSnackBar()
                  ..showSnackBar(const SnackBar(
                    content: Text('端口需在 1024-65535 之间'),
                    duration: Duration(milliseconds: 1400),
                    behavior: SnackBarBehavior.floating,
                  ));
                return;
              }
              Navigator.pop(ctx, n);
            },
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (v == null) return;
    await Store.setDefaultPort(v);
    try {
      await RuntimeEnv.instance.writeMarker('port', '$v');
    } catch (_) {}
    if (!mounted) return;
    setState(() => _port = v);
    ScaffoldMessenger.of(context)
      ..removeCurrentSnackBar()
      ..showSnackBar(const SnackBar(
        content: Text('已保存，下次启动生效'),
        duration: Duration(milliseconds: 1400),
        behavior: SnackBarBehavior.floating,
      ));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: WhaleColors.bg,
      appBar: AppBar(
        title: const Text('工作台设置', style: TextStyle(fontSize: 18)),
      ),
      body: !_loaded
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
              children: [
                _title('页面缩放'),
                Material(
                  color: WhaleColors.surface,
                  borderRadius: BorderRadius.circular(12),
                  child: ListTile(
                    title: const Text('缩放比例',
                        style: TextStyle(fontSize: 14)),
                    subtitle: Text('当前页面缩放比例',
                        style: TextStyle(
                            fontSize: 11, color: WhaleColors.textGrey)),
                    trailing: Text('${(_zoom * 100).round()}%',
                        style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: WhaleColors.blue)),
                    onTap: () async {
                      await showZoomSheet(
                        context,
                        initial: _zoom,
                        onCommit: (v) async {
                          await Store.setWorkbenchZoom(v);
                          if (!mounted) return;
                          setState(() => _zoom = v);
                        },
                      );
                    },
                  ),
                ),
                Padding(
                  padding: EdgeInsets.fromLTRB(6, 6, 6, 0),
                  child: Text('默认 75%，影响工作台内网页的整体大小',
                      style:
                          TextStyle(fontSize: 11, color: WhaleColors.textGrey)),
                ),
                const SizedBox(height: 20),
                _title('全屏方向'),
                // 一排三个，与工作台里的方向选项条一致
                Row(
                  children: [
                    for (final item in const [
                      ('auto', '自动'),
                      ('portrait', '竖屏'),
                      ('landscape', '横屏'),
                    ]) ...[
                      Expanded(
                        child: GestureDetector(
                          onTap: () async {
                            await Store.setWorkbenchOrientation(item.$1);
                            if (!mounted) return;
                            setState(() => _orient = item.$1);
                          },
                          child: Container(
                            margin: const EdgeInsets.symmetric(horizontal: 3),
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            decoration: BoxDecoration(
                              color: _orient == item.$1
                                  ? WhaleColors.blue.withOpacity(0.14)
                                  : Colors.white,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: _orient == item.$1
                                    ? WhaleColors.blue.withOpacity(0.45)
                                    : const Color(0xFFE2E8F0),
                              ),
                            ),
                            child: Text(item.$2,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: _orient == item.$1
                                      ? FontWeight.w600
                                      : FontWeight.w400,
                                  color: _orient == item.$1
                                      ? WhaleColors.blue
                                      : WhaleColors.textGrey,
                                )),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                Padding(
                  padding: EdgeInsets.fromLTRB(6, 6, 6, 0),
                  child: Text('仅在工作台全屏时生效',
                      style:
                          TextStyle(fontSize: 11, color: WhaleColors.textGrey)),
                ),
                const SizedBox(height: 20),
                _title('默认端口'),
                Material(
                  color: WhaleColors.surface,
                  borderRadius: BorderRadius.circular(12),
                  child: ListTile(
                    title: const Text('默认端口', style: TextStyle(fontSize: 14)),
                    subtitle: Text('引擎启动优先使用该端口，被占用时自动顺延',
                        style: TextStyle(
                            fontSize: 11, color: WhaleColors.textGrey)),
                    trailing: Text('$_port',
                        style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: WhaleColors.blue)),
                    onTap: _editPort,
                  ),
                ),
                Padding(
                  padding: EdgeInsets.fromLTRB(6, 6, 6, 0),
                  child: Text('工作台标签展示的是实际启动端口',
                      style:
                          TextStyle(fontSize: 11, color: WhaleColors.textGrey)),
                ),
              ],
            ),
    );
  }

  Widget _title(String s) => Padding(
        padding: const EdgeInsets.only(left: 4, bottom: 8),
        child: Text(s,
            style: TextStyle(
                fontSize: 12,
                color: WhaleColors.textGrey,
                fontWeight: FontWeight.w600)),
      );
}
