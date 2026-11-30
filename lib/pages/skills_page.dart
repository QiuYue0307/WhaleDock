import 'dart:io';

import 'package:flutter/material.dart';

import '../container/runtime_env.dart';
import '../theme.dart';
import '../theme/tokens.dart';

/// 技能：列出本机已安装的技能包，可查看说明
///
/// 技能由引擎从 $HOME/.dsh/skills 读取；这里只做只读浏览，
/// 增删由引擎自己的能力或插件管理负责，不在应用里直接改文件。
class SkillsPage extends StatefulWidget {
  const SkillsPage({super.key});

  @override
  State<SkillsPage> createState() => _SkillsPageState();
}

class _Skill {
  final String name;
  final String description;
  final String path;

  const _Skill({
    required this.name,
    required this.description,
    required this.path,
  });
}

class _SkillsPageState extends State<SkillsPage> {
  List<_Skill> _items = [];
  bool _loading = true;
  String _error = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final home = await RuntimeEnv.instance.homePath();
      final dir = Directory('$home/.dsh/skills');
      if (!await dir.exists()) {
        if (!mounted) return;
        setState(() {
          _loading = false;
          _items = [];
        });
        return;
      }
      final out = <_Skill>[];
      await for (final e in dir.list()) {
        if (e is! Directory) continue;
        final name = e.path.split('/').last;
        var desc = '';
        final md = File('${e.path}/SKILL.md');
        if (await md.exists()) {
          final text = await md.readAsString();
          final m = RegExp(
            r'^description:\s*(.+)$',
            multiLine: true,
          ).firstMatch(text);
          desc = m?.group(1)?.trim() ?? '';
        }
        out.add(_Skill(name: name, description: desc, path: e.path));
      }
      out.sort((a, b) => a.name.compareTo(b.name));
      if (!mounted) return;
      setState(() {
        _items = out;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: WhaleColors.bg,
      appBar: AppBar(
        title: const Text('技能'),
        actions: [
          IconButton(onPressed: _load, icon: const Icon(Icons.refresh)),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: _body(),
        ),
      ),
    );
  }

  Widget _body() {
    if (_loading) {
      return const Center(
        child: SizedBox(
          width: 18,
          height: 18,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      );
    }
    if (_error.isNotEmpty) {
      return Padding(
        padding: const EdgeInsets.all(WD.pagePadding),
        child: Text(
          '读取失败：$_error',
          style: TextStyle(fontSize: WD.fontAux, color: WhaleColors.textGrey),
        ),
      );
    }
    if (_items.isEmpty) {
      return Center(
        child: Text(
          '还没有安装技能',
          style: TextStyle(fontSize: WD.fontAux, color: WhaleColors.textGrey),
        ),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(
        WD.pagePadding,
        WD.gap8,
        WD.pagePadding,
        WD.gap24,
      ),
      itemCount: _items.length,
      separatorBuilder: (_, __) =>
          Divider(height: 1, color: WhaleColors.divider),
      itemBuilder: (_, i) {
        final s = _items[i];
        return ListTile(
          dense: true,
          leading: Icon(Icons.auto_awesome, size: 20, color: WhaleColors.blue),
          title: Text(s.name, style: TextStyle(fontSize: WD.fontBody)),
          subtitle: Text(
            s.description.isEmpty ? '（无说明）' : s.description,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: WD.fontAux, color: WhaleColors.textGrey),
          ),
          onTap: () => _view(s),
        );
      },
    );
  }

  Future<void> _view(_Skill s) async {
    final md = File('${s.path}/SKILL.md');
    String text = '';
    try {
      if (await md.exists()) text = await md.readAsString();
    } catch (_) {}
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(ctx).size.height * 0.8,
          ),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(
              WD.pagePadding,
              0,
              WD.pagePadding,
              WD.gap24,
            ),
            children: [
              Text(
                s.name,
                style: TextStyle(
                  fontSize: WD.fontStrong,
                  fontWeight: FontWeight.w600,
                  color: WhaleColors.textPrimary,
                ),
              ),
              const SizedBox(height: WD.gap12),
              SelectableText(
                text.isEmpty ? '没有 SKILL.md' : text,
                style: TextStyle(
                  fontSize: 12,
                  height: 1.6,
                  fontFamily: 'monospace',
                  color: WhaleColors.textPrimary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
