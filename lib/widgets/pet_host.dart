import 'dart:async';

import 'package:flutter/material.dart';

import '../pages/pet_settings_page.dart';
import '../pet/pet_view.dart';
import '../store.dart';
import '../theme.dart';

/// 全局挂件宿主：把鲸鲸浮在整个应用之上
///
/// 放在 MaterialApp.builder 里，叠在 Navigator 之上，所以二级页、设置页、
/// 对话页都能看到；长按弹菜单，可去设置或让它歇一会儿。
class PetHost extends StatefulWidget {
  final Widget child;
  final GlobalKey<NavigatorState> navKey;

  const PetHost({super.key, required this.child, required this.navKey});

  @override
  State<PetHost> createState() => _PetHostState();
}

class _PetHostState extends State<PetHost> {
  bool _on = true;
  double _size = 72;
  bool _quiet = false;
  bool _resting = false;
  Timer? _restTimer;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _restTimer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final on = await Store.petEnabled();
    final size = await Store.petSize();
    final quiet = await Store.petQuiet();
    if (!mounted) return;
    setState(() {
      _on = on;
      _size = size.clamp(56.0, 120.0);
      _quiet = quiet;
    });
  }

  void _menu() {
    final nav = widget.navKey.currentState;
    if (nav == null) return;
    showModalBottomSheet<void>(
      context: nav.overlay!.context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.pets_outlined),
              title: const Text('宠物设置'),
              onTap: () {
                Navigator.of(ctx).pop();
                nav.push(
                  MaterialPageRoute<void>(
                    builder: (_) => const PetSettingsPage(),
                  ),
                );
              },
            ),
            ListTile(
              leading: const Icon(Icons.bedtime_outlined),
              title: const Text('歇一会儿（一小时）'),
              onTap: () {
                Navigator.of(ctx).pop();
                setState(() => _resting = true);
                _restTimer?.cancel();
                _restTimer = Timer(const Duration(hours: 1), () {
                  if (mounted) setState(() => _resting = false);
                });
              },
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_on || _resting) return widget.child;
    return Stack(
      children: [
        widget.child,
        Positioned(
          right: 12,
          bottom: 10,
          child: PetOverlay(size: _size, quiet: _quiet, onLongPress: _menu),
        ),
      ],
    );
  }
}
