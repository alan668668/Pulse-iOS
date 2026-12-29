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
- 工具（Toolbox.swift）分成四组，共 20 个入口。DNS 查询与泄漏排查共享 DNS 对照，地址查询同时检查 IPv4 和 IPv6，测速和负载延迟共用带宽测试。WebRTC 在外部浏览器检测。
- 历史（Records.swift）支持近 7、30、90 天趋势和报告筛选。原版报告的日期格式随语言而异，故原文归入旧版记录。导出前请检查是否仍含敏感信息。

## 局域网

### Wi-Fi 设备

连接 Wi-Fi 后，点首页的 Wi-Fi 标识或「工具 → 局域网 → Wi-Fi 设备」，首次使用时允许本地网络访问。页面监听当前 Wi-Fi 接口上的常见 Bonjour 服务，显示设备名称、本地主机名、地址和服务。离开页面或进入后台会停止发现并清空列表。

数量按已解析的 Bonjour 主机名去重，排除匹配本机地址的记录。同一局域网的有线设备也可能出现。未广播、休眠、无法解析或被路由器隔离的设备可能缺失。查看完整的无线客户端列表请使用路由器管理界面。

### DNS 日志

在「工具 → 局域网 → DNS 日志」选择已获授权的本地文件。按设备标识或 IP 搜索客户端，点开后可筛选域名并查看每次查询的本地时间。地址可能被复用，查询也可能由后台应用发起。日志仅反映记录中的 DNS 查询，无法确认网页访问、HTTPS 请求内容或当前在线状态。数据仅在内存中处理，可随时清空。

每份文件使用 UTF-8 编码，最大 5 MiB、20,000 条记录。支持以下格式。

- CSV 每行一条，首行可用 `time,client,domain` 或 `时间,设备,域名`，也可用制表符或分号分隔。
- JSON 数组或 JSONL 对象使用 `time`、`client`、`domain` 字段。也支持 AdGuard Home 常见的 `data` 数组和 `T`、`IP`、`QH` 行记录。
- 时间支持带时区的 ISO 8601、Unix 秒或毫秒，以及按本机时区解释的 `yyyy-MM-dd HH:mm:ss`。

```csv
time,client,domain
2026-12-28T12:00:00Z,192.0.2.8,example.org
2026-12-28T12:01:00Z,192.0.2.8,example.net
2026-12-28T12:02:00Z,192.0.2.9,example.org
```

## 阅读源码

从 [PulseApp.swift](Pulse/PulseApp.swift) 进入应用，再看 [Screens.swift](Pulse/Screens.swift) 中的 `Shell`，了解各个页面如何切换。

| 功能 | 相关文件 |
| --- | --- |
| 网络测速与探测 | [Monitor.swift](Pulse/Monitor.swift) · [Network.swift](Pulse/Network.swift) · [Probe.c](Pulse/Probe.c) |
| 节点导入与检测 | [Nodes.swift](Pulse/Nodes.swift) · [NodeChecks.swift](Pulse/NodeChecks.swift) |
| 局域网与日志 | [WiFiDevices.swift](Pulse/WiFiDevices.swift) · [DNSLog.swift](Pulse/DNSLog.swift) · [DNSLogView.swift](Pulse/DNSLogView.swift) |
| 3D 路径展示 | [Globe.swift](Pulse/Globe.swift) |
| 测试 | [节点测试](Tests/NodeTests.swift) · [数据包解析测试](Tests/PacketTests.c) |

## 构建

在 Mac 上用 Xcode 打开 [Pulse.xcodeproj](Pulse.xcodeproj)。如需在真机运行，请先在 Xcode 中配置开发签名。

也可以在仓库根目录运行 `python3 build_ipa.py`，执行节点测试并生成未签名的 `Pulse-Unsigned.ipa`。完整测试和打包步骤见 [GitHub Actions 工作流](.github/workflows/ipa.yml)。

当前构建直接使用仓库中的[源码](Pulse/)。[Pulse-iOS-Build.zip](Pulse-iOS-Build.zip) 保留了改版前 2.2（Build 5）的源码快照。
