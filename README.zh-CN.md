# Codex Pulse

[English](README.md) · 简体中文

Codex Pulse 是 Codex 桌面版的非官方 macOS 用量浮层。状态条展示回复速度、上下文占用和缓存命中率。鼠标悬停时展开详情卡片，用条形图展示当前上下文（新增、写缓存、缓存命中、剩余）、本轮耗时、本步和本轮输出（思考与正文）、会话累计输入输出，以及额度和重置倒计时。

**[下载 macOS 安装包](https://github.com/ai-freer/codex-pulse/releases/latest/download/Codex-Pulse-macOS-universal.pkg)**

## 界面预览

鼠标悬停在状态条上即可展开总览，点击 **Details** 查看完整详情。鼠标移出状态条和卡片后，面板会短暂延迟再收起。

| 总览 | 完整详情 | 单条状态（日常默认） |
| :---: | :---: | :---: |
| <img src="preview-overview.png" width="292" alt="总览卡片展示回复速度、上下文、缓存和额度"> | <img src="preview-details.png" width="292" alt="完整详情展示耗时、token 用量和会话累计"> | <img src="preview-compact.png" width="225" alt="单条状态显示回复速度、上下文占用和缓存命中率"> |

*图中为示例数据。*

## 安装

下载已签名并通过 Apple 公证的 **.pkg**，双击后按安装器提示继续。打开 Codex 即可看到浮窗。安装包会为当前用户配置启动联动，支持 macOS 14 或更新版本，兼容 Apple 芯片与 Intel Mac。[版本说明](https://github.com/ai-freer/codex-pulse/releases/latest)

### 从源码安装

源码安装需要 Xcode Command Line Tools。如果还没装，在终端运行 `xcode-select --install` 并完成系统安装。

```sh
git clone https://github.com/ai-freer/codex-pulse.git && ./codex-pulse/install.sh
```

脚本在本机编译 Pulse，将应用安装到 `~/Applications`，并配置用户级 LaunchAgent。登录后，一个小型助手接收 macOS 的应用启动通知。Codex 打开时，助手启动 Pulse。安装时如果 Codex 已打开，Pulse 会立即启动。用 ⌘Q 退出最后一个 Codex 实例时，Pulse 自动退出。关闭或最小化窗口后，Pulse 仍可随窗口恢复。安装无需管理员权限，也无需手动设置快捷指令。

**分屏识别权限可选。** 如果首次启动时尚未授权，Pulse 会提示设置一次。跳过也能查看主聊天指标。之后可从 Pulse 的菜单栏菜单选择 **Enable Split Chat Focus…** 返回设置。

- macOS 27.3 或更新版本打开 **隐私与安全性 → System & App Protection Override**。如果列表里没有 Pulse，可用 **添加** 从 `~/Applications` 选择它。点击 **Choose Apps**，只选 Codex，系统里可能显示为 ChatGPT。 [Apple 按应用授权的说明](https://support.apple.com/en-us/149699)
- 更早的 macOS 版本打开 **隐私与安全性 → 辅助功能**，启用 **Codex Pulse**。 [Apple 辅助功能设置说明](https://support.apple.com/zh-cn/guide/mac-help/mh43185/mac)

如果启动助手被系统拦截，请检查 **系统设置 → 通用 → 登录项与扩展 → 允许在后台**。如果之前单独做过启动 Pulse 的快捷指令，请在使用安装脚本前停用它，避免触发重叠。

### 更新或卸载

在 Pulse 的菜单栏菜单中选择 **Check for Updates…** 可立即检查。Pulse 运行期间也会每天向 GitHub 检查一次，发现新版后会在 Codex 切到前台时提示。如果 Pulse 已退出，会在下次启动时补查到期的更新。点击 **Update & Restart** 后，Pulse 会在应用内下载并校验安装包，安装完成后自动重启。

使用安装包的用户可双击新版安装包更新。源码安装的用户可在克隆的目录里运行 `git pull && ./install.sh` 更新。运行 `./install.sh --uninstall` 可停止已安装的启动助手并移除应用和登录项。卸载保留 Pulse 的偏好设置。

## 使用浮层

- 鼠标悬停在状态条上可查看总览。界面使用英文。
- 拖动状态条可固定在屏幕上。点击 **↘** 可恢复自动定位，吸附到 Codex 窗口右下角。移动或缩放 Codex 窗口后，Pulse 会更新位置，并留在屏幕可用区域内。
- **tok/s** 估算最近一条已完成回复的生成速度。**Ctx** 取最近一次请求的输入 token 数与上下文窗口之比。**Cache** 为当前聊天累计输入 token 中从缓存读取的比例。缺少数据时显示 **—**。
- **Waiting** 表示暂时无法识别当前聊天。如果 Codex 导航日志缺失，展开第一级概览即可看到恢复步骤。其他情况下，可在单个 Codex 窗口里切换聊天以刷新选择。分屏显示 **Side** 但无数据时，表示当前侧边聊天尚未匹配到唯一记录。

## 本地数据与开发

Pulse 读取本机的 Codex 导航日志、会话索引和 JSONL 记录。用量数据留在本机。Codex 切到后台时，浮层停止轮询。Codex 更新内部日志或数据库格式后，可能影响聊天识别。

开发时可用 `./build.sh` 编译，再运行 `open -g "build/Codex Pulse.app"` 直接启动。应用图标由 `Icon/make.swift` 绘制，在项目目录运行 `swift Icon/make.swift` 可重新生成 `AppIcon.icns`。

用 `packaging/build-package.sh` 生成正式安装包后，发布时把 `Codex-Pulse-update.json` 和安装包一起附到同一个 GitHub Release。若保留版本号、增大 build 号并覆盖发布，请同时替换这两个附件。

## 许可证

Codex Pulse 采用 [MIT + NO CLAUDE 许可证（MITNC-1.0）](LICENSE)（`SPDX-License-Identifier: LicenseRef-MITNC-1.0`）。MITNC v1.0 的规范文本也可在 [the-shop/mitnc v1.0 LICENSE](https://github.com/the-shop/mitnc/blob/v1.0/LICENSE) 查看。
