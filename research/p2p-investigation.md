# AWDL / P2P 直连实验结论（2026-12-29 整理版）

设备：MacBook Air M1（macOS 14.8.10，8GB，无内屏唯一主屏）+ iPad Pro 11 M1（iPadOS 16.6，2388×1668 120Hz）。
硬约束：Mac 必须保持连接手机热点 Wi-Fi `Prom1seCN` 以维持模型/外网请求；未经明确同意不得关闭或断开 Mac Wi-Fi。

## 最终结论

当前日常稳定方案为 **USB-C 直连**（usbmux 本地回环（`lo0`），`quality=best`、`maxPendingEncodes=5`）：`e2e50≈17–22ms`、`e2e95≈20–45ms`，画面稳定。纯 AWDL（Apple Wireless Direct Link）可以连通并跑起来，但射频调度存在约 200–500ms 周期的真实发送空窗，仅靠在应用层加缓冲排程无法同时满足“低延迟 + 高流畅”。

已确认成立的底层能力：`NWParameters.includePeerToPeer = true` 配合 `_opensidecar._tcp` Bonjour 广播可以让 Network.framework 选择 `awdl0` 直连，物理上不经过外部路由器。

## 1. 干净基线对比

| 路径 | 配置 | 结果 |
|---|---|---|
| USB | HEVC 2388×1668@120Hz，36Mbps 档，`maxPendingEncodes=5` | `e2e50≈17–21ms`，`e2e95≈20–23ms`，零/极少丢帧 |
| 原版接收端纯 AWDL | `p2pOnly=true` 强制仅走 `awdl0` | `fps` 中位 67，`int50` 7–9ms，`int95` 20–39ms；但 `e2e50` 中位 31ms，`e2e95` 中位约 280ms（256–285ms）；每 5s 窗口 `net↓` 60–160 次 |

原版接收端设置 `DisplayImmediately` 立即上屏，帧在空窗后成批到达成批播放，体感是一顿一顿，而不是单纯平均帧率低。

## 2. AWDL 射频与调度实测

- `wdutil info` 在全部 iSurface TCP/UDP 测试中显示 `Real Time Mode: No`。即使设置 `includePeerToPeer=true` 和 `.interactiveVideo`，普通 TCP/UDP 也不会触发 AWDL 实时模式。
- ICMP 小包测试呈规则锯齿：约每 0.35–0.5s 一批回包在同一毫秒集中返回（tcpdump 确认 Echo Request 约每 53ms 发出，Echo Reply 在如 310.6ms、963.7ms、1356.6ms 同刻成批到达）。空窗来自底层无线时隙分配，不是编码器慢。
- `Schedule State` 在 `Data` 与 `Infra Priority` 间切换。处于 `Infra Priority` 时信道序列大量为 `0`（16 槽仅约 3 个非零，如 `153++ 0 149++ 0…`），ping 中位恶化到约 150ms、p95 400ms+。Mac `en0` 当时背景流量仅约 0.02Mbps，并非普通业务带宽抢占。
- Mac 的 `Prom1seCN` 是手机热点，5GHz ch153（40MHz 频宽覆盖 149+153），信号约 -36dBm；AWDL 主力社交信道为 ch149。
- AirDrop 从 `Contacts Only` 临时改为 `Off` 只能消除 >400ms 的极端尖峰（max 823→316ms），消不掉 200–250ms 常规周期空窗。
- UDP `.interactiveVoice` 小包流会让 AWDL 进入 `Infra Priority`，ping 中位从约 29ms 恶化到 183ms（p95 491ms），不要用高优先级语音类标记硬怼。

## 3. 已排除、不要重试的路线

1. **私有 `rtmode` 流量注册**：`WiFiPeerToPeer` 私有类 `WiFiP2PTrafficRegistrationReservation`（`initForService:`，常量 `'rtmode'`）需要 `com.apple.wifip2pd` 受限 entitlement。缺 entitlement 时 `wifip2pd` 拒绝；ad-hoc 强加 entitlement 会被 AMFI 以 `-420` 杀掉（`Killed: 9`）。
2. **AirPlay 音频触发实时模式**：实测均走 `Active AirPlay over Infrastructure`（普通基础设施 Wi-Fi），反而让 AWDL 掉进 `Infra Priority`、ping 中位升到 150ms+。AirPlay 屏幕镜像更不可用于本方案：iPad 已显示 Mac 画面，镜像回 Mac 会产生递归与亮度叠加异常。
3. **接收端过期帧丢弃 + `kf` 请求 IDR（stale-shed）**：虽把 `e2e50` 压到约 20ms，但丢 P 帧后 P 链断裂等 IDR，触发关键帧风暴与迟到 IDR 恶性循环；统计上报写在 `enqueueFrame` 内导致大量丢帧时约 10s 无统计，帧率跌到 3–30fps。代码保留在本地分支 `awdl-stale-shed` 仅作反面记录，不部署。
4. **`maxPendingEncodes=2` + AirDrop Off**：编码/发送管线在低并发下饿死，30s 0 条 `PHONE-STATS`、纯黑屏。M1 上保持 `maxPendingEncodes=5`。
5. **在 iPad 上开个人热点做固定信道 AP**：该台 iPad 系统设置里完全没有“个人热点”菜单项（蜂窝版 SIM 无套餐，用户也不打算充值），此路不可行。

## 4. PTS 排程平滑实验（分支 `awdl-smooth-pts`）

做法：Wi-Fi 路径用 `AVSampleBufferDisplayLayer`（`controlTimebase=NULL`，按 `CACurrentMediaTime()` 解释 PTS），去掉 `DisplayImmediately`，按“捕获年龄 `ageMs` + 目标缓冲延迟”计算输出 PTS；USB 路径保持立即上屏。

- v1（首帧锚点累加 + 300ms）：`lead50` 从 300ms 漂移到 604ms，时钟锚定不可靠。
- v2（每帧 `ageMs` + clockOffset，250ms，`schedV:2`）：`lead50` 稳定在 228ms，`schedLate` 中位仅 1 帧/窗，排程本身有效；但用户实测触摸板滑动延迟高、打字粘手，固定 250ms 缓冲代价不可接受。
- v3（60ms 目标、超时立即显示，`schedV:3`）：`lead50` 中位 19.5ms，输入延迟明显下降；但超过 60ms 预算的帧占比大（`schedLate` 中位 39 帧/窗），`int95` 回到约 92ms，`fps` 中位 47.5，空窗期仍卡。

结论：小预算排程只能平滑空窗之外的抖动，解决不了空窗本身。USB 路径不经过这段排程，代码对 USB 零影响。

## 5. 测试方法红线（避免重蹈黑屏/闪烁）

- **绝不靠杀进程或 `launchctl kickstart` 切换无线测试**：每次重启 `OpenDisplay` 都会销毁并重建虚拟显示器（display ID 变化），导致唯一主屏黑屏闪烁，并可能让 `lo0` 与 `en6`（USB 以太网）/ `awdl0` 两条会话互抢。
- **双会话互抢**：若 Bonjour TXT 缺 `id`（`txtID=nil`）且名称不一致，去重 `sameDevice` / `liveCableTwin` 可能失效，Mac 同时维持 USB 和无线两条会话，每 6–8s 互踢导致屏幕狂闪。排查时确保 `p2pOnly=false`、`awdlOnlyWireless=false`（日常 USB 态）。
- **正确原地切换**：发送端已有 `switchTransport`；物理拔插 USB 触发 `failover(detachedUDIDs:)` 时，在同一个 `DeviceSession`、同一个虚拟屏上原地切换 `lo0` ↔ `awdl0`，不重建显示器。切换交给用户物理拔插线，脚本只被动收集日志。
- **AirPlay 接收器残留**：若曾因 AirPlay 残留会话污染 AWDL 而关闭 Mac 的“AirPlay 接收器”，恢复路径是“系统设置 → 通用 → 隔空投送与接力 → AirPlay 接收器”。

## 6. 未来若有价值可继续的方向（优先级排序）

1. **Mac 普通 Wi-Fi 与 AWDL 同信道减少跳频**：当前 `Prom1seCN` 在 5GHz ch153。若手机热点能锁定到 AWDL 社交信道 ch149（或 2.4GHz ch6，但 2.4GHz 吞吐低），用被动 `ping6` + `wdutil` 观察 `Infra Priority` 是否消失。测试全程保持屏幕在 USB，绝不动 Mac Wi-Fi 开关。
2. **无线下的输入与光标体验**：本地光标叠加已显著降低光标迟滞感；无线若要可用，重点在局部刷新 / 帧外丢包策略（避免 P 链雪崩）和固定信道射频条件，而不是加大显示缓冲。
3. **UDP 传输层（谨慎评估）**：若重做无线传输，避免 TCP 队头阻塞、控制单包 ≤1200B、配合码率突发限制（单帧字节上限）和周期 Intra-Refresh；但射频空窗不解决前，单纯换 UDP 收益有限。
