# 内存 / 温度桌面挂件设计

2026-12-20

## 目标

一张贴在桌面上的小卡片，实时显示内存占用和 CPU 温度，附 60 秒趋势。个人自用，本机 Apple M5 / 16 GB / macOS 26.7.3。

## 需求

- 显示：内存已用 / 总量 / 百分比，CPU 温度，各一条进度条，底部两条 60 秒迷你折线
- 形态：贴在桌面右上角、桌面图标层下面的悬浮卡片；不可拖动；装一次（`./install.sh`）之后随登录自启
- 美观简约
- 零副作用：不抢焦点，无 Dock / Cmd-Tab / 菜单栏图标，无子进程、无网络、无 root、无辅助功能权限
- 资源：常驻物理内存 ≤ 40 MB，CPU 均值 ≤ 0.5%（原定 0.2% 达不到；HID 版 0.24–0.28%，SMC 版实测 0.37%）
- 启动快、刷新快（1 s）

## 数据来源（本机已实测）

### 内存

`host_statistics64(HOST_VM_INFO64)`，与活动监视器同口径：

    used = (active + inactive + speculative + wire + compressor − purgeable − external) × page_size
         = App + 联动 + 压缩

本机实测 12.29 GiB / 16 GiB，与活动监视器「已使用内存」一致。总量 `sysctlbyname("hw.memsize")`，页大小 `host_page_size`（16 KiB）。单次约 2–3 µs。

注意：六个 bucket 加起来比 `hw.memsize` 少约 0.6 GB，不能用 `total − (free + cached)` 的算法。

### 温度

只读 AppleSMC（`IOKit`，`IOServiceOpen("AppleSMC")` + `IOConnectCallStructMethod(selector 2)`，不需要 root）：启动时在后台枚举一次 4 字符 key（约 0.45 秒，本机 2432 个），筛出 CPU 核心传感器（`T` 开头、第二字符 `p`/`e`、第三字符不是 `D`，排除 M1 的 `TpD*` 供电芯片键；本机 M5 是 14 个 `Tp*` + 4 个 `Te*`，全部 `flt ` / 4 字节），缓存类型和长度。之后每秒读取全部已发现的 CPU 传感器 key（`flt ` 小端 Float32 / `sp78` 大端 Int16/256），过滤 10–120°C，显示有效传感器中的最高读数。18 个 key 全读实测约 0.25 ms CPU / 3.5 ms 墙钟。

SMC 读不到时退回原来的 HID 接口兜底：`IOHIDEventSystemClientCreate` → `IOHIDEventSystemClientCopyServices`，筛 usage page 0xff00 / usage 5，`IOHIDServiceClientCopyEvent(type 15)` + `IOHIDEventGetFloatValue(15 << 16)`，取名字含 `tdie` 的传感器（本机 24 个：PMU tdie1..14、PMU2 tdie1..10），符号用 dlopen/dlsym 取。每个传感器的 CopyEvent 是一次同步 IPC（墙钟 ~0.8 ms、CPU ~0.05 ms），24 个全读一次要 ~20 ms，所以兜底时首次全量扫描后每 tick 只轮询 1 个传感器（~24 s 转完一轮），显示最近一次有效读数的最大值。休眠唤醒时重开 SMC 连接（已缓存的 key 不变）。

不用 powermetrics：M5 上无 smc 采样器，提权也只有功耗 / 压力，没有度数。

### 明确不做

- WidgetKit 小组件（一天只刷新 40–70 次，做不了实时）
- Electron / Tauri / Übersicht（内存开销或维护问题）
- 活动监视器没有数据出口，不依赖它

## 实现结构

纯 Swift + AppKit，无第三方依赖，swiftc 编译（本机只有命令行工具，无完整 Xcode）。

    Sources/
      Model.swift          数据结构、环形缓冲、纯函数（阈值、格式化、折线坐标）
      MemorySampler.swift  内存采样
      TempSampler.swift    温度采样（SMC 优先 + HID 兜底 + 纯过滤函数）
      CardView.swift       卡片绘制
      AppDelegate.swift    窗口、定时器、位置记忆、休眠暂停、右键菜单
      main.swift           入口（支持 --dump 打印一次采样后退出）
    Tests/main.swift       无依赖断言测试
    build.sh               编译 + 组装 MacMemoryCPUTempWidget.app + ad-hoc 签名
    install.sh             构建后装到 ~/Applications 并注册 LaunchAgent（`uninstall` 反向清理）
    test.sh                编译并跑测试

## 界面

- NSGlassEffectView（macOS 26 Liquid Glass，clear 风格）圆角 18，约 232×112 pt，全强度（不设 alphaValue）；白字和线条画在上面一层不透明视图里；容器固定深色外观（darkAqua），`labelColor` 等语义色解析成白色，不随系统明暗切换
- 玻璃质感全部交给系统，不叠装饰层。调研过 NSGlassEffectView 内部：`.clear` 原生是 blur 9.44 + 边缘折射（20 pt）+ 5% 白色面 + 白色 key-fill 高光 + 阴影；`alphaValue` 会把它们整体乘 0.6 一起压暗，自绘高光边是静态贴纸、不随背景和辅助功能自适应，两者都不用。`.regular`（35% 黑面 + 39.2 bleed）实测发暗发灰，不用；桌面小组件的 vibrant 玻璃走 Chrono 私有参数，公开 API 拿不到；私有 API（CASDF / CAPortalLayer 等）不碰
- 白底模式：点卡片切换。切白底时隐藏玻璃，垫一层纯白圆角底（r 18），容器外观切 aqua，语义色变黑字、图标重建；进度条蓝 / 绿 / 红不变。白底 3 秒后自动切回玻璃（白底时再点一下立刻切回；休眠 / 锁屏也切回）
- 内存行：memorychip 图标 + 「内存」+ `12.3 / 16 GB` 大号等宽数字 + 右侧 `77%`，下方 4 pt 胶囊进度条
- 温度行：thermometer.medium 图标 + 「CPU 温度」+ `42°C`，进度条按 0–100°C
- 底部：60 秒迷你折线，左右各一条（内存 / 温度），1.5 pt 线 + 淡渐变填充，无坐标轴
- 刻度：内存 0–100% 固定；温度动态，最小跨度 10°C，上下各留 1°C
- 颜色都是语义色，在固定深色外观下解析成白字：正常 systemBlue（内存）/ systemGreen（温度）；内存 > 85% 或温度 ≥ 80°C 转 systemRed；文字 labelColor / secondaryLabelColor；读不到温度显示 `--°C`
- 首次出现在主屏右上角（visibleFrame 内缩 16 pt）

## 行为

- NSPanel：无边框、nonactivatingPanel（canBecomeKey / canBecomeMain = false）
- 层级：`CGWindowLevelForKey(.desktopIconWindow) - 1`（桌面图标之下、壁纸之上、普通窗口之下）；在 Finder 的全屏桌面窗口下面，收不到鼠标点击，点击会穿透给 Finder 桌面
- collectionBehavior：canJoinAllSpaces、stationary、ignoresCycle
- 1 s Timer（tolerance 0.2 s，common modes），启动立即采一次；温度每 tick 全读一遍缓存的 CPU key（SMC 不可用时退回 HID 轮询 1 个传感器）
- 屏幕休眠 / 锁屏暂停定时器，唤醒 / 解锁清空缓冲重新开始
- 位置固定在主屏右上角（visibleFrame 内缩 16 pt），不可拖动；屏幕参数变化（分辨率、显示器）时重新贴回右上角
- 不抢焦点；点击切换用 `NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown])` 全局监听（鼠标事件不需要辅助功能权限），只处理 `clickCount == 1` 的单击（双击 / 三击的后几下也各是一次 leftMouseDown，不滤掉会连切两次把切换抵消），`NSEvent.mouseLocation` 落在 panel.frame 内就切换玻璃 / 白底；切白底时起一个 3 s 一次性 Timer 自动切回（再点或休眠 / 锁屏会取消它）；休眠 / 锁屏暂停期间忽略点击
- 停掉用 `./install.sh uninstall` 或 `launchctl bootout gui/$(id -u)/local.macmemorycputempwidget`
- 安装与自启：`./install.sh` 构建后把 app 拷到 ~/Applications/MacMemoryCPUTempWidget.app，写 ~/Library/LaunchAgents/local.macmemorycputempwidget.plist（RunAtLoad + KeepAlive SuccessfulExit=false，Aqua 会话）并 bootstrap；登录自动启动，崩溃或被 kill 自动拉起。Info.plist 加 LSMultipleInstancesProhibited 防重复实例

## 验收

1. `./test.sh` 全绿；`./build.sh` 产出 `build/MacMemoryCPUTempWidget.app`
2. `--dump` 输出的内存值与 vm_stat 公式一致，温度在 20–100°C 合理范围
3. `footprint` 物理内存 ≤ 40 MB（SMC 版实测 13–14 MB）；`top` 采 2 分钟 CPU 均值 ≤ 0.5%（SMC 版 120 样本均值 0.37%）；ps 无子进程
4. 截屏目检：卡片清晰好看（玻璃态清透，有边缘折射和高光，白底态白底黑字）；连续观察折线每秒在动；点卡片切成白底黑字，约 3 秒后自动恢复玻璃
5. 启动后固定在主屏右上角，窗口层级在桌面图标层之下；Dock 无图标

## 风险

SMC 和 HID 温度接口都是 Apple Silicon 私有的，未来 macOS 升级可能失效 → 失效时退回另一个，都读不到就显示 `--°C`，内存部分不受影响。
