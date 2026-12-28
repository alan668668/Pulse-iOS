# Pulse for iOS

Pulse 是一款用 SwiftUI 编写的 iPhone 网络诊断工具，支持网络测速、节点对比和 3D 路径展示。最低支持 iOS 17。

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

当前构建直接使用仓库中的[源码](Pulse/)。[Pulse-iOS-Build.zip](Pulse-iOS-Build.zip) 保留了 2.2（Build 5）的源码快照。
