# 鲸坞 · WhaleDock

在安卓手机上部署、启停和维护一整套 AI 服务：把 DSH 和它的伙伴们收进一个坞里。

## 现在能做什么

| 模块 | 能力 |
|---|---|
| 首次启动 | 开屏检测运行环境与资源差异；首启引导分三步（权限、运行环境、完成），运行环境在后台展开并给出进度 |
| 运行环境 | 内置 Termux 前缀与 DSH 运行时直接运行，不依赖 proot；引擎归前台服务持有，界面关闭后继续运行 |
| 对话 | 原生对话直连本机 DSH 引擎：流式输出、思考过程折叠、停止与插话、排队发送、审批卡与提问卡、工具行、子代理谱系、图片与文件附件、消息复制/分享/朗读、对话导出 |
| 会话 | 侧栏会话树按今天 / 昨天 / 最近 7 天 / 更早分组并支持搜索；会话行「⋮」菜单可置顶、重命名、对话分支、归档、导出、删除（归档可恢复，删除只从本机列表移除） |
| 模型 | 模型页管理渠道：添加/移除供应商与渠道、拉取可用模型、指定默认模型；对话页可切换模型与思考档位 |
| 语音 | 系统 TTS 朗读与语速调节；内联语音听写，说的时候输入框原地出字，可停止或取消 |
| 宠物 | 首页浮动鲸鲸（鲸鲸·船长的 14 帧素材）：待机呼吸眨眼，按对话状态切换思考/工作/等待/提醒/出错帧，连点触发 rua 彩蛋；点击弹跳与按时段问候的台词，可调大小、安静模式和称呼，支持桌面悬浮窗 |
| DSH 引擎 | 打开应用自动启动（可关）；启动失败按类别给下一步建议；冷启动对账、重启与日志归档 |
| 附加服务 | 按服务清单出卡：llama.cpp、AstrBot 等安装后才显示，可启停；远程 QQ 接入只显示状态 |
| 终端 | 真 pty + xterm，多会话、粘滞修饰键、自定义字号与配色 |
| 资源 | 插件市场（分类与排序、本地搜索索引）、已安装插件、服务安装、镜像与源测速 |
| QQ 接入 | 连接远程 OneBot（NapCat / LLBot），填地址与令牌即可；入口在选项页「功能 › QQ 接入」 |
| 账户与账本 | DeepSeek API Key、多供应商账户、余额卡片（查询/充值/账本）、按余额观测的日 / 周 / 累计消费记录 |
| 工作区与自动化 | 注册目录并从侧栏新建会话；浏览当前会话的工作区文件（只读）；列出并停止当前会话的后台任务；定时把指令送进新会话 |
| 手机操控 | 开启无障碍后由引擎读屏、点按、输入 |
| 维护 | 诊断与日志（日志归档、导出、脱敏）、存储分类清理、备份与恢复、系统权限、引擎参数（自启动与主机侧设置）、应用自更新检查 |

## 安装

从 Releases 下载 `build-<编号>` 的 APK 安装

## 构建

CI（GitHub Actions）是唯一受支持的构建环境：

1. 还原签名钥匙（来自 Secrets）
2. 组装 aarch64 前缀（`tools/build_prefix.py`）
3. 安装并打包 DSH 运行时（`tools/pack_runtime.sh`）
4. 注入 Android 清单与权限（`tools/patch_android.py`，targetSdk 固定 27）
5. 版本号同步（`tools/stamp_version.py`：`pubspec.yaml` → `lib/version.dart`）
6. 项目自检（`tools/check.sh`、`tools/lint.sh`、`tools/audit_062.py`）
7. `flutter test`（纯函数与 widget 单测）
8. `flutter analyze --no-fatal-warnings --no-fatal-infos`（只有 error 拦截构建）
9. `flutter build apk --release`
10. 校验 APK 内资源、targetSdk 与签名证书
11. 发布到 Releases，标签 `build-<run_number>`

推 `main` 即触发构建。版本号规则：主版本号人工定（当前 `0.63`），构建号由 CI 的 run number 推进，
界面显示为 `0.63.<构建号>`，与 Releases 的 `build-<编号>` 一致。

## 目录结构

```
lib/pages/         页面：开屏、首启引导、对话、鲸坞页、选项与各二级页
lib/chat/          引擎协议连接、会话树、消息归约与解析
lib/container/     运行环境、前缀展开、引擎生命周期与状态机
lib/pet/           宠物帧动画、状态机、音效与素材包解析
lib/widgets/       通用组件（余额卡、动效、图标）
assets/scripts/    随包 shell 脚本：部署、启停、诊断、备份、附加服务
assets/services/   服务清单（界面只认清单，加服务不改界面代码）
assets/pet2/       宠物帧素材与 pack.json
android_overlay/   注入到生成的 Android 工程里的 MainActivity 与前台服务
tools/             自检、CI 编排、前缀组装、运行时打包、APK 与证书校验
test/              单元测试与 widget 测试
docs/              版式规范、页面树、文案与素材来源
```

## 许可

GNU Affero General Public License v3.0，见 `LICENSE`。
