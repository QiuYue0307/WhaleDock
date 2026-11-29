import 'package:flutter/material.dart';

import '../theme.dart';
import '../theme/tokens.dart';

/// 使用说明：把常用操作集中写在一页
///
/// 只讲「在哪里、怎么做、会怎样」，不写实现细节；界面里出现的新能力都在这补齐。
class HelpPage extends StatelessWidget {
  const HelpPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: WhaleColors.bg,
      appBar: AppBar(title: const Text('使用说明')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(
              WD.pagePadding,
              WD.gap12,
              WD.pagePadding,
              WD.gap24,
            ),
            children: const [
              _HelpSection(
                title: '第一次使用',
                items: [
                  '首次启动分三步：权限、运行环境、完成。权限按需申请，点哪项才向系统申请；不申请也能使用。',
                  '运行环境在引导页后台展开，约 1 至 3 分钟，期间可以继续看其他页面。',
                  '完成后进入主界面，DSH 引擎会自动启动；也可以在鲸坞页手动启停。',
                ],
              ),
              _HelpSection(
                title: '对话',
                items: [
                  '输入框左侧可添加图片、语音输入；消息发送后立即出现在对话里。',
                  '生成中点按发送按钮是插话，会在下一步生效；长按是排队，等本轮结束再发。',
                  '长按回复可复制、分享、重发、朗读；回复上方的「思考过程」默认折叠，点开看全文。',
                  '头部显示当前模型，点开可切换模型与思考档位。',
                  '审批与提问会直接出现在对话里，按提示选择即可；不需要时点停止按钮终止本轮。',
                  '有工具调用时会出现工具行，点开看完整参数与输出。',
                ],
              ),
              _HelpSection(
                title: '侧栏与会话',
                items: [
                  '左上角打开侧栏：顶部是余额卡，中间是会话树，可按标题搜索。',
                  '侧栏底部「选项」进入设置；「网页工作台」在应用内打开 DSH 网页界面。',
                  '会话列表里长按会话可重命名；会话行右侧显示最近活动时间。',
                ],
              ),
              _HelpSection(
                title: '鲸坞页',
                items: [
                  '顶部是 DSH 引擎卡：显示状态与端口，可直接启动、停止或打开工作台。',
                  '已安装的附加服务会出现在启动卡里，点按即可启动。',
                  '全部功能里有工作区文件、后台任务、诊断与日志、终端、存储等入口。',
                  '工作区文件按当前会话授权浏览，只读；后台任务可停止正在运行的任务。',
                ],
              ),
              _HelpSection(
                title: '后台与保活',
                items: [
                  '引擎由前台服务持有：界面关闭后引擎继续运行，重新打开只做重连。',
                  '通知、电池优化豁免、后台回复通知都在「权限与后台」页管理。',
                  '厂商省电策略可能结束后台进程，可在应用详情里单独放宽。',
                ],
              ),
              _HelpSection(
                title: '语音',
                items: [
                  '回复朗读使用系统 TTS，离线可用，语速在设置里调整。',
                  '语音输入调用系统识别器，第一次点按才申请录音权限，识别结果可编辑后发送。',
                ],
              ),
              _HelpSection(
                title: '数据与隐私',
                items: [
                  '配置、日志、会话与工作区都在应用私有目录，不向任何服务器上传。',
                  '只有配置的模型接口会收到请求；卸载应用会一并删除这些数据。',
                  '诊断与日志页导出的内容仍可能含路径与设备信息，外发前需要自行检查。',
                ],
              ),
              _HelpSection(
                title: '常见情况',
                items: [
                  '引擎未运行：在鲸坞页点「启动」，或进入对话页点「启动引擎」。',
                  '启动失败：对话里会给出下一步建议，原始输出在引擎日志页。',
                  '对话流断开：会自动重连三次；仍然失败时下拉刷新或重新进入对话。',
                  '发现新构建：关于页点「检查更新」比较构建号，有新版本时给出下载入口。',
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _HelpSection extends StatelessWidget {
  final String title;
  final List<String> items;

  const _HelpSection({required this.title, required this.items});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: WD.gap16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: WD.fontAux,
              fontWeight: FontWeight.w600,
              color: WhaleColors.textPrimary,
            ),
          ),
          const SizedBox(height: WD.gap8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            decoration: BoxDecoration(
              color: WhaleColors.surface,
              borderRadius: BorderRadius.circular(WD.cardRadius),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final it in items)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Icon(
                            Icons.circle,
                            size: 5,
                            color: WhaleColors.textGrey,
                          ),
                        ),
                        const SizedBox(width: WD.gap8),
                        Expanded(
                          child: Text(
                            it,
                            style: TextStyle(
                              fontSize: WD.fontAux,
                              height: 1.6,
                              color: WhaleColors.textPrimary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
