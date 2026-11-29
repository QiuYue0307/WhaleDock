# 鲸坞 · WhaleDock

在安卓手机上部署、启停和维护一整套 AI 服务：把 DSH 和它的伙伴们收进一个坞里。

## 现在能做什么

| 模块 | 能力 |
|---|---|
| 运行环境 | 首次启动自动展开内置前缀与 DSH 运行时（Termux 前缀直接运行，不依赖 proot） |
| DSH 引擎 | 一键搭建、启动、停止、中止；实时日志与进度；异常退出区分提示 |
| 工作台 | 内嵌 DSH 界面，多标签、自动带令牌接入、页面缩放与全屏 |
| 终端 | 真 pty + xterm，多会话、粘滞修饰键、自定义字号与配色 |
| 资源 | 插件市场（分类与排序、本地搜索索引）、已安装插件、附加服务、镜像与源测速 |
| 账户 | DeepSeek API Key、余额卡片、多供应商、模型路由 |
| 账本 | 按余额观测的日 / 周 / 累计消费记录 |
| 维护 | 诊断、日志归档与脱敏、存储分类清理、备份恢复、权限说明 |

## 安装

从 Releases 下载 `build-<编号>` 的 APK 安装。覆盖升级需要同一签名：CI 使用固定签名钥匙，
每次构建都会校验证书哈希与钥匙一致。

## 构建

CI（GitHub Actions）是唯一受支持的构建环境：

1. 还原签名钥匙（来自 Secrets）
2. 组装 aarch64 前缀（`tools/build_prefix.py`）
3. 安装并打包 DSH 运行时（`tools/pack_runtime.sh`）
4. 注入 Android 清单与权限（`tools/patch_android.py`，targetSdk 固定 27）
5. `flutter build apk --release`
6. 校验 APK 内资源、targetSdk 与签名证书
7. 发布到 Releases，标签 `build-<run_number>`

推 `main` 即触发构建。版本号规则：`major.minor` 人工定，`patch` 由 CI 的 run number 推进。

## 目录结构

```
lib/                Flutter 界面与运行时管理（页面、服务运行时、前缀展开、引擎生命周期）
assets/scripts/     随包 shell 脚本：部署、启停、诊断、备份、附加服务
assets/services/    服务清单（界面只认清单，加服务不改界面代码）
android_overlay/    注入到生成的 Android 工程里的 MainActivity 与前台服务
tools/              自检、CI 编排、前缀组装、运行时打包、APK 与证书校验
docs/               版式规范、页面树、文案规范
```

## 许可

GNU Affero General Public License v3.0，见 `LICENSE`。
