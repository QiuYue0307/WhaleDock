import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import 'package:shared_preferences/shared_preferences.dart';

import '../model/mirrors.dart';
import '../store.dart';
import '../theme.dart';

/// 下载源设置：GitHub 镜像与 npm 依赖源
///
/// 两者用途不同：镜像只影响从 GitHub 下载的内容（协议端、插件仓库等），
/// npm 源只影响安装 DSH 依赖。测速仅用于展示延迟，不会自动切换。
class SourcesPage extends StatefulWidget {
  const SourcesPage({super.key});

  @override
  State<SourcesPage> createState() => _SourcesPageState();
}

class _SourcesPageState extends State<SourcesPage> {
  String _proxy = '';
  String _npm = '';
  final Map<String, int?> _proxyMs = {};
  final Map<String, int?> _npmMs = {};
  bool _testingProxy = false;
  bool _testingNpm = false;
  // 用户自己加的源：存成 "label|url" 的字符串列表
  List<Mirror> _proxyList = kMirrors;
  List<Mirror> _npmList = kNpmRegistries;

  static const _kCustomProxy = 'custom_gh_proxies';
  static const _kCustomNpm = 'custom_npm_registries';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final proxy = await Store.ghProxy();
    final npm = await Store.npmRegistry();
    await _loadMirrors();
    await _loadNpm();
    if (!mounted) return;
    setState(() {
      _proxy = proxy;
      _npm = npm;
    });
  }

  Future<List<String>> _custom(String key) async {
    final p = await SharedPreferences.getInstance();
    return p.getStringList(key) ?? const [];
  }

  Future<void> _loadMirrors() async {
    final raw = await _custom(_kCustomProxy);
    final list = <Mirror>[...kMirrors];
    for (final e in raw) {
      final i = e.indexOf('|');
      if (i <= 0) continue;
      final label = e.substring(0, i);
      final url = e.substring(i + 1);
      if (list.any((m) => m.value == url)) continue;
      list.add(Mirror(label, url));
    }
    if (!mounted) return;
    setState(() => _proxyList = list);
  }

  Future<void> _loadNpm() async {
    final raw = await _custom(_kCustomNpm);
    final list = <Mirror>[...kNpmRegistries];
    for (final e in raw) {
      final i = e.indexOf('|');
      if (i <= 0) continue;
      final label = e.substring(0, i);
      final url = e.substring(i + 1);
      if (list.any((m) => m.value == url)) continue;
      list.add(Mirror(label, url));
    }
    if (!mounted) return;
    setState(() => _npmList = list);
  }

  Future<void> _saveCustom(String key, String label, String url) async {
    final p = await SharedPreferences.getInstance();
    final raw = p.getStringList(key) ?? <String>[];
    raw.add('$label|$url');
    await p.setStringList(key, raw);
  }

  Future<int> _latency(String url) async {
    final sw = Stopwatch()..start();
    try {
      final client = HttpClient();
      client.connectionTimeout = const Duration(seconds: 6);
      final req = await client.headUrl(Uri.parse(url));
      final res = await req.close().timeout(const Duration(seconds: 8));
      await res.drain<void>();
      client.close(force: true);
      return sw.elapsedMilliseconds;
    } catch (_) {
      return -1;
    }
  }

  Future<void> _testProxies() async {
    setState(() => _testingProxy = true);
    for (final m in _proxyList) {
      final ms = await _latency(m.value.isEmpty
          ? 'https://raw.githubusercontent.com'
          : '${m.value}https://raw.githubusercontent.com');
      if (!mounted) return;
      setState(() => _proxyMs[m.label] = ms);
    }
    if (!mounted) return;
    setState(() => _testingProxy = false);
  }

  Future<void> _testNpm() async {
    setState(() => _testingNpm = true);
    for (final m in _npmList) {
      final ms = await _latency(m.value);
      if (!mounted) return;
      setState(() => _npmMs[m.label] = ms);
    }
    if (!mounted) return;
    setState(() => _testingNpm = false);
  }

  String _label(Map<String, int?> map, String key) {
    final ms = map[key];
    if (ms == null) return '';
    return ms < 0 ? '不可用' : '$ms ms';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: const Text('下载源'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          _hint('镜像仅用于从 GitHub 下载的内容，例如协议端与插件仓库'),
          const SizedBox(height: 8),
          _groupTitle('GitHub 镜像', trailing: _testButton(_testingProxy, _testProxies)),
          _grid([
            for (final m in kMirrors)
              _cell(
                label: m.value.isEmpty ? '直连' : m.label,
                ms: _proxyMs[m.label],
                selected: _proxy == m.value,
                onTap: () async {
                  await Store.setGhProxy(m.value);
                  if (!mounted) return;
                  setState(() => _proxy = m.value);
                },
              ),
            _addCell(onTap: _addCustomProxy),
          ]),
          const SizedBox(height: 20),
          _groupTitle('npm 依赖源', trailing: _testButton(_testingNpm, _testNpm)),
          _grid([
            for (final m in kNpmRegistries)
              _cell(
                label: m.label,
                ms: _npmMs[m.label],
                selected: _npm == m.value ||
                    (_npm.isEmpty && m.value == kNpmRegistries.first.value),
                onTap: () async {
                  await Store.setNpmRegistry(m.value);
                  if (!mounted) return;
                  setState(() => _npm = m.value);
                },
              ),
            _addCell(onTap: _addCustomNpm),
          ]),
          const SizedBox(height: 16),
          _hint('测速只用于看延迟，不会自动切换；点格子选中，点「添加」可填自己的地址'),
        ],
      ),
    );
  }

  /// 一排三个的定宽格子：给测速结果留固定位置，文字不会把格子撑变形
  Widget _grid(List<Widget> cells) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: cells,
    );
  }

  Widget _cell({
    required String label,
    required int? ms,
    required bool selected,
    required VoidCallback onTap,
  }) {
    // 定宽：窄屏也能一排三个（(屏宽 - 边距 32 - 两个间距 16) / 3）
    final width = ((MediaQuery.of(context).size.width - 32 - 16) / 3)
        .clamp(88.0, 140.0);
    final String sub;
    if (ms == null) {
      sub = '未测';
    } else if (ms < 0) {
      sub = '不可用';
    } else {
      sub = '$ms ms';
    }
    return SizedBox(
      width: width,
      height: 64,
      child: Material(
        color: selected ? WhaleColors.blue.withOpacity(0.10) : Colors.white,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: 12,
                      fontWeight:
                          selected ? FontWeight.w600 : FontWeight.w500,
                      color: selected ? WhaleColors.blue : Colors.black87),
                ),
                Row(
                  children: [
                    // 测速结果固定位置：先占住，测完填数字，不会因为文字长度跳动
                    Text(sub,
                        style: TextStyle(
                            fontSize: 10,
                            color: ms != null && ms < 0
                                ? WhaleColors.danger
                                : WhaleColors.textGrey)),
                    const Spacer(),
                    if (selected)
                      Icon(Icons.check_circle,
                          size: 13, color: WhaleColors.blue),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _addCell({required VoidCallback onTap}) {
    final width = ((MediaQuery.of(context).size.width - 32 - 16) / 3)
        .clamp(88.0, 140.0);
    return SizedBox(
      width: width,
      height: 64,
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                  color: WhaleColors.blue.withOpacity(0.35), width: 1),
            ),
            child: Center(
              child: Icon(Icons.add, size: 20, color: WhaleColors.blue),
            ),
          ),
        ),
      ),
    );
  }

  Widget _groupTitle(String text, {Widget? trailing}) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8),
      child: Row(
        children: [
          Text(text,
              style: TextStyle(
                  fontSize: 12,
                  color: WhaleColors.textGrey,
                  fontWeight: FontWeight.w600)),
          const Spacer(),
          if (trailing != null) trailing,
        ],
      ),
    );
  }

  /// 测速按钮：只写「测速」，不再占一整行
  Widget _testButton(bool busy, Future<void> Function() run) {
    return TextButton(
      onPressed: busy ? null : () => run(),
      style: TextButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        minimumSize: const Size(0, 26),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      child: busy
          ? const SizedBox(
              width: 12,
              height: 12,
              child: CircularProgressIndicator(strokeWidth: 2))
          : const Text('测速', style: TextStyle(fontSize: 12)),
    );
  }

  /// 只补协议、去掉结尾斜杠：用户多半只填域名
  String _normalize(String raw) {
    var v = raw.trim();
    if (!v.contains('://')) v = 'https://$v';
    while (v.endsWith('/')) {
      v = v.substring(0, v.length - 1);
    }
    return v;
  }

  Future<void> _addCustomProxy() async {
    final v = await _askAddress('添加镜像地址', '例如 gh-proxy.com');
    if (v == null || v.isEmpty) return;
    final url = _normalize(v);
    await _saveCustom(_kCustomProxy, Uri.parse(url).host, url);
    await _loadMirrors();
  }

  Future<void> _addCustomNpm() async {
    final v = await _askAddress('添加 npm 源', '例如 registry.npmmirror.com');
    if (v == null || v.isEmpty) return;
    final url = _normalize(v);
    await _saveCustom(_kCustomNpm, Uri.parse(url).host, url);
    await _loadNpm();
  }

  Future<String?> _askAddress(String title, String hint) async {
    final c = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title, style: const TextStyle(fontSize: 16)),
        content: TextField(
          controller: c,
          autofocus: true,
          decoration: InputDecoration(hintText: hint, isDense: true),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.of(ctx).pop(c.text.trim()),
              child: const Text('添加')),
        ],
      ),
    );
  }

  Widget _hint(String text) => Padding(
        padding: const EdgeInsets.only(left: 4),
        child: Text(text,
            style: TextStyle(fontSize: 11, color: WhaleColors.textGrey)),
      );

  Widget _group({required String title, required List<Widget> children}) {
    return Container(
      decoration: BoxDecoration(
        color: WhaleColors.surface,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
            child: Text(title,
                style: TextStyle(
                    fontSize: 12,
                    color: WhaleColors.textGrey,
                    fontWeight: FontWeight.w600)),
          ),
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) const Divider(height: 1, indent: 14, endIndent: 14),
            children[i],
          ],
          const SizedBox(height: 6),
        ],
      ),
    );
  }

  Widget _row({
    required String label,
    required String sub,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return ListTile(
      dense: true,
      title: Text(label, style: const TextStyle(fontSize: 13)),
      subtitle: sub.isEmpty
          ? null
          : Text(sub,
              style: TextStyle(fontSize: 11, color: WhaleColors.textGrey)),
      trailing: selected
          ? Icon(Icons.check_circle, size: 18, color: WhaleColors.blue)
          : null,
      onTap: onTap,
    );
  }
}
