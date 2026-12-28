# Pulse for iOS

Pulse 是一款用 SwiftUI 编写的 iPhone 和 iPad 网络诊断工具，支持网络测速、节点对比和 3D 路径展示。最低支持 iOS 17。

## iPhone 与 iPad 通用版

- 最低支持 iOS 17 和 iPadOS 17。iPhone 保持竖屏，iPad 可使用四个方向，支持可调整大小的窗口。
- 可用宽度达到 744 点且系统字号不大于 XX Large 时，首页、节点、历史、网络探测和路径地图自动使用双栏。窄窗口及更大字体保留单栏。工具页宽屏每行 6 个，窄屏每行 3 个，辅助字号下每行 2 个。
- 本地验收建议：在 iPad 模拟器或真机上横竖切换，拖动窗口边界，检查输入的节点、已选节点、历史时间范围和运行中的任务是否保留。检查两种地图、图表、报告分享弹窗和取消操作。再用窄屏 iPhone 检查四个标签页。

## 四栏界面改版

基于提交 bc2b057。打开 Pulse.xcodeproj 即可查看工程，最低 iOS 17。直接构建当前目录的源码，旧版快照不参与编译。

- 首页（Overview.swift）显示最后一次查询的出口，默认隐藏部分 IP。体检、带宽测试与 Ping 分别执行，指标来自各自最近一次结果。设置里可关闭动画。
- 节点（NodeList.swift）提供导入、筛选、会话收藏、排序、批量采样、对比和追踪。波形来自成功采样，带宽仅在支持的协议完成扩展对比后显示。
- 工具（Toolbox.swift）分成三组，共 18 个入口。DNS 查询与泄漏排查共享 DNS 对照，地址查询同时检查 IPv4 和 IPv6，测速和负载延迟共用带宽测试。WebRTC 在外部浏览器检测。
- 历史（Records.swift）支持近 7、30、90 天趋势和报告筛选。原版报告的日期格式随语言而异，故原文归入旧版记录。导出前请检查是否仍含敏感信息。

## 阅读源码

从 [PulseApp.swift](Pulse/PulseApp.swift) 进入应用，再看 [Screens.swift](Pulse/Screens.swift) 中的 `Shell`，了解各个页面如何切换。

| 功能 | 相关文件 |
| --- | --- |
| 网络测速与探测 | [Monitor.swift](Pulse/Monitor.swift) · [Network.swift](Pulse/Network.swift) · [Probe.c](Pulse/Probe.c) |
| 节点导入与检测 | [Nodes.swift](Pulse/Nodes.swift) · [NodeChecks.swift](Pulse/NodeChecks.swift) |
| 3D 路径展示 | [Globe.swift](Pulse/Globe.swift) |
| 测试 | [节点测试](Tests/NodeTests.swift) · [数据包解析测试](Tests/PacketTests.c) |

## 构建

在 Mac 上用 Xcode 打开 [Pulse.xcodeproj](Pulse.xcodeproj)。如需在真机运行，请先在 Xcode 中配置开发签名。

也可以在仓库根目录运行 `python3 build_ipa.py`，执行节点测试并生成未签名的 `Pulse-Unsigned.ipa`。完整测试和打包步骤见 [GitHub Actions 工作流](.github/workflows/ipa.yml)。

当前构建直接使用仓库中的[源码](Pulse/)。[Pulse-iOS-Build.zip](Pulse-iOS-Build.zip) 保留了改版前 2.2（Build 5）的源码快照。
