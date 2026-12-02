import 'package:flutter/material.dart';

import '../chat/chat_controller.dart' show ModelOption, ModelEffort;
import '../theme.dart';
import '../theme/tokens.dart';

class ModelPick {
  final ModelOption option;
  final String effort;

  const ModelPick(this.option, this.effort);
}

/// 模型选择：模型 + 推理强度在同一个面板，选中状态由传入的当前值决定
///
/// 首次进入必须有选中：调用方传 current；没有 current 时传默认/第一个。
Future<ModelPick?> showModelPickerSheet(
  BuildContext context, {
  required List<ModelOption> models,
  required String currentProvider,
  required String currentModel,
}) {
  return showModalBottomSheet<ModelPick>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _ModelPickerSheet(
      models: models,
      currentProvider: currentProvider,
      currentModel: currentModel,
    ),
  );
}

class _ModelPickerSheet extends StatefulWidget {
  final List<ModelOption> models;
  final String currentProvider;
  final String currentModel;

  const _ModelPickerSheet({
    required this.models,
    required this.currentProvider,
    required this.currentModel,
  });

  @override
  State<_ModelPickerSheet> createState() => _ModelPickerSheetState();
}

class _ModelPickerSheetState extends State<_ModelPickerSheet> {
  late ModelOption _selected;
  late String _effort;

  @override
  void initState() {
    super.initState();
    _selected = _initial();
    _effort = _selected.defaultEffort.isNotEmpty
        ? _selected.defaultEffort
        : (_selected.efforts.isNotEmpty ? _selected.efforts.first.id : '');
  }

  ModelOption _initial() {
    for (final m in widget.models) {
      if (m.provider == widget.currentProvider &&
          m.model == widget.currentModel) {
        return m;
      }
    }
    // 没有当前值：第一个可用模型就是实际默认；调用方负责把它落盘
    return widget.models.first;
  }

  bool _isSelected(ModelOption m) =>
      m.provider == _selected.provider && m.model == _selected.model;

  @override
  Widget build(BuildContext context) {
    final groups = <String, List<ModelOption>>{};
    for (final m in widget.models) {
      groups.putIfAbsent(m.providerName, () => []).add(m);
    }
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.78,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              WD.pagePadding,
              0,
              WD.pagePadding,
              WD.gap6,
            ),
            child: Row(
              children: [
                Text(
                  '选择模型',
                  style: TextStyle(
                    fontSize: WD.fontStrong,
                    fontWeight: FontWeight.w600,
                    color: WhaleColors.textPrimary,
                  ),
                ),
                const Spacer(),
                Text(
                  '当前：${_selected.name}',
                  style: TextStyle(
                    fontSize: WD.fontAux,
                    color: WhaleColors.textGrey,
                  ),
                ),
              ],
            ),
          ),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(
                WD.pagePadding,
                0,
                WD.pagePadding,
                WD.gap10,
              ),
              children: [
                for (final entry in groups.entries) ...[
                  Padding(
                    padding: const EdgeInsets.only(top: WD.gap6, bottom: WD.gap3),
                    child: Text(
                      entry.key,
                      style: TextStyle(
                        fontSize: WD.fontAux,
                        fontWeight: FontWeight.w600,
                        color: WhaleColors.textGrey,
                      ),
                    ),
                  ),
                  for (final m in entry.value) ...[
                    _modelCard(m),
                    if (_isSelected(m) && m.efforts.length > 1) _efforts(m),
                  ],
                ],
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              WD.pagePadding,
              WD.gap3,
              WD.pagePadding,
              WD.gap6,
            ),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: () => Navigator.of(context).pop(
                  ModelPick(_selected, _effort),
                ),
                child: const Text('使用此模型'),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _modelCard(ModelOption m) {
    final selected = _isSelected(m);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: selected
            ? WhaleColors.blue.withOpacity(0.10)
            : WhaleColors.surface,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () => setState(() {
            _selected = m;
            _effort = m.defaultEffort.isNotEmpty
                ? m.defaultEffort
                : (m.efforts.isNotEmpty ? m.efforts.first.id : '');
          }),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 11, 10, 11),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        m.name,
                        style: TextStyle(
                          fontSize: WD.fontBody,
                          fontWeight: FontWeight.w600,
                          color: WhaleColors.textPrimary,
                        ),
                      ),
                      if (m.description.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          m.description,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: WD.fontAux,
                            color: WhaleColors.textGrey,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (selected)
                  Icon(Icons.check_circle, size: 20, color: WhaleColors.ok)
                else
                  Icon(Icons.circle_outlined,
                      size: 18, color: WhaleColors.textGrey),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _efforts(ModelOption m) {
    return Padding(
      padding: const EdgeInsets.only(bottom: WD.gap6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '推理强度',
            style: TextStyle(
              fontSize: WD.fontAux,
              fontWeight: FontWeight.w600,
              color: WhaleColors.textGrey,
            ),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              for (final ModelEffort e in m.efforts)
                ChoiceChip(
                  label: Text(e.name, style: const TextStyle(fontSize: 12)),
                  selected: _effort == e.id,
                  onSelected: (_) => setState(() => _effort = e.id),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
