# MacMemoryCPUTempWidget

[English](README.en.md)

一个轻量的原生 macOS 桌面小组件，面向 Apple Silicon，用 AppKit 和 Liquid Glass 写成。常驻桌面，显示内存占用、CPU 温度、进度条和 60 秒趋势线。

![桌面效果](assets/screenshot.png)

在卡片上点一下切成白底黑字，3 秒后自动变回：

![点击演示](assets/demo.gif)

（图是从真实桌面合成截的，卡片上的读数是模拟数据。）

## 功能

- 内存占用：显示已用 / 总量和百分比，任意内存总量都能显示（整数 GB 不带小数，否则一位小数），超过 85% 变红。
- CPU 温度：从 SMC 读 CPU 核心传感器（`Tp*` / `Te*`），显示有效传感器中的最高读数，配 60 秒趋势线，超过 80°C 变红。
- 桌面卡片：常驻主屏右上角，压在桌面图标和普通窗口下面，不抢焦点，没 Dock 图标。
- 点击：点一下切成白底黑字，3 秒后自动变回 Liquid Glass；白底时再点一下马上切回。
- 界面语言：跟着系统语言走，系统是简体中文显示中文，其他语言（包括繁体中文）显示英文，没有手动切换。标签是「内存 / CPU 温度」或「Memory / CPU Temp」。
- 权限：不要 root，不需要请求辅助功能、屏幕录制等 TCC 权限（以实际权限检查为准）。

## 安装

两种装法，挑一个：

预编译版（不用装 Xcode 命令行工具）：去 [Releases](https://github.com/RainyLeaf01234/mac-memory-cpu-temp-widget/releases) 下载 `MacMemoryCPUTempWidget-1.1.0-arm64.zip`，解压后进目录运行：

    ./install-prebuilt.sh

注意：预编译包是 ad-hoc 签名、没公证的。脚本会去掉 macOS 给下载文件打的 quarantine 隔离标记再装，跑之前请确认你信任脚本和这个包；介意的话自己看 [install-prebuilt.sh](install-prebuilt.sh)，或者走下面的源码构建。

从源码构建（需要带 macOS 26 SDK 的 Xcode 命令行工具，见「环境要求」）：

    ./install.sh

两种装法都会装到 ~/Applications/MacMemoryCPUTempWidget.app，并注册登录自启（~/Library/LaunchAgents/local.macmemorycputempwidget.plist）。跑起来以后不用管：每次登录自动开，崩溃或被杀会自动拉起。改了代码重新跑一次 ./install.sh 就行。

不想用了：

    ./install.sh uninstall    # 或者 ./install-prebuilt.sh uninstall；停掉并删除程序和自启项

    launchctl bootout gui/$(id -u)/local.macmemorycputempwidget    # 只临时停掉，下次登录还会起来

    ./test.sh    # 跑测试
    ./build/MacMemoryCPUTempWidget.app/Contents/MacOS/MacMemoryCPUTempWidget --dump    # 打印当前读数（内存和温度）

## 环境要求

- macOS 26.0 及以上（二进制 minos 26.0）。玻璃用的是 NSGlassEffectView（Liquid Glass），不是弱链接，系统低了直接加载失败，不会退化成纯色。
- Apple Silicon（arm64）。build.sh 编出来是单架构 arm64，Intel 跑不了；就算自己重编，Intel 的 SMC key 和 HID 传感器也不是这套，只会显示 --°C。
- 能登录桌面的图形会话。LaunchAgent 装在当前用户的 Aqua 会话里，每个用户一份。
- 从源码构建需要带 macOS 26 SDK 的 Xcode 命令行工具（不用完整 Xcode IDE）；预编译版不需要。

## 兼容性

只在一台机器上实测过：M5（10 核）/ 16 GB / macOS 26.7.3 / 单屏。没写「实测」的都只是没测过，别当成支持。

| 平台 / 情况 | 状态 |
| --- | --- |
| M5（本机） | 实测 |
| M1–M4、M 系列的 Pro / Max / Ultra | 没测，不保证 |
| Intel | 不支持 |
| macOS 26.7.3（本机） | 实测 |
| macOS 26.0–26.6、macOS 27 | 没测，不保证 |
| 多显示器、Stage Manager、改分辨率 / 换 Dock 位置 | 没测，不保证 |
| 休眠 / 锁屏暂停恢复 | 没实测（代码里处理了通知） |
| 快速切换用户 | 没测，不保证 |
| 虚拟机、SSH / 无头环境 | 不支持 |

## 隐私

- 只全局监听左键按下（`leftMouseDown`），不读键盘输入。
- 点击只用来判断鼠标坐标在不在卡片范围内，不关心点到了哪个窗口或图标。
- 不记录点击历史；不联网，不上传任何数据。

## 资源占用

本机（M5 10 核 / 16 GB / macOS 26.7.3）静止状态下实测，测了约 2 分钟：

- 内存：`footprint` 的 phys_footprint 在 13–14 MB（峰值 14 MB），16 GB 的 0.1% 不到；隔 30 秒采 5 次，14、14、14、13、13 MB。`ps` 的 RSS 显示 ~50 MB 是把共享系统库也算进去了，不是它自己占的。
- CPU：`top` 1 秒一个样本，120 个样本均值 0.368%（约 0.37%；top 的百分比按单个核心算，折合 10 核整机约 0.037%）。中位数 0.4%，最低 0.0%，最高 0.8%，没有一秒超过 1%。主要开销是每秒一次整卡重绘（约 2–3 ms）；SMC 读取实测约 0.25 ms CPU 时间/秒。
- 5 个线程；没有子进程，不联网（没有 socket，标准输入输出都指向 /dev/null），不写数据。点卡片切白底只换外观，不会多占资源。

## 技术细节

- 纯 AppKit，无依赖，用系统自带的 swiftc 直接编译，不需要完整的 Xcode IDE（装 Xcode Command Line Tools 就行）。
- 内存口径：和活动监视器「已使用内存」一致（App + 联动 + 压缩），只在 macOS 26.7.3 上比对过。
- 温度：读 SMC 的 CPU 核心传感器（key 以 `Tp` / `Te` 开头，排除 M1 的 `TpD*` 供电芯片键；本机 M5 是 14 个 `Tp*` + 4 个 `Te*`），显示 10–120°C 内有效传感器中的最高读数。只读 AppleSMC，不需要 root；启动时在后台枚举一次 SMC key（约 0.45 秒）并缓存类型和长度，之后每秒读取全部已发现的 CPU 传感器（`flt ` 小端 / `sp78` 大端）。SMC 读不到时退回原来的 HID PMU `tdie`（page 0xff00 / usage 5，名字含 tdie，每秒轮询一个、约 24 秒一轮）；再读不到（虚拟机、以后系统改了接口之类）就显示 --°C，内存照常。
- Liquid Glass：用 macOS 26 的原生 Liquid Glass（NSGlassEffectView，clear 样式，深色外观），全强度、不动透明度；白字单独叠在上面，固定白字，不随浅色 / 深色模式变。边缘折射、高光和阴影都是系统原生的，没有自己叠装饰层。
- 屏幕：贴主屏（NSScreen.main，取不到就用 screens.first，一般就是带菜单栏那块）右上角。代码里监听了屏幕参数变化，改 Dock 位置 / 分辨率 / 换显示器后会重新贴回右上角（没实测）。
- 点击：全局鼠标监听（`NSEvent.addGlobalMonitorForEvents`，`.leftMouseDown`），不需要辅助功能权限；只认单击的第一下（`clickCount == 1`），右键和双击后几下忽略，不会来回抵消。
- 切白底：隐藏玻璃层，垫纯白圆角底，外观切浅色变黑字，图标重建，进度条颜色不变；3 秒后切回 Liquid Glass（休眠 / 锁屏时也会立刻切回）。
- 显示：温度只显示 °C；单位写 GB 其实是 GiB；界面固定深色 Liquid Glass 白字，不随系统深浅色。
- 发版：改 Resources/Info.plist 里的版本号，跑 ./package.sh 会生成 build/MacMemoryCPUTempWidget-<版本>-arm64.zip（里面是 app + install-prebuilt.sh），传到 Release 就行。
- CI：仓库带 GitHub Actions（macos-26 runner），推代码、打 tag 会自动跑 ./test.sh 和 ./package.sh，构建出的 zip 在 Actions 的 artifact 里也能下。

## 已知限制

- 温度是 SMC 里离 CPU 核心最近的传感器（`Tp*` / `Te*`）中的最高读数，不是每核一个读数，也不一定等于别的工具显示的平均值。只在本机 M5 基版上实测过（14 个 `Tp*` + 4 个 `Te*`）；M1–M4、M5 Pro / Max 的 key 命名和覆盖范围来自社区资料，没实测，找不到 `Tp`/`Te` key 时会退回 HID 的 PMU 温度（比核心温度低一截）。
- 只有一张卡片，不会每屏复制，也不跟鼠标走；全屏 / 最大化的 App 会把它盖住。
- 全局点击监听不判断点到了谁——点盖住卡片区域的别的窗口右上角或桌面图标也会切白底（看不见，自己会恢复）。
- SMC 和 HID 温度接口都是 Apple Silicon 私有的，系统升级后可能失效；失效时退回另一个，都读不到就显示 --°C（只丢温度）。
- 「降低透明度 / 增强对比度」交给系统玻璃自己处理，没单独测。
- 预编译包是 ad-hoc 签名、没公证的。直接双击没去掉 quarantine 的 .app 会被 Gatekeeper 拦，得去「系统设置 → 隐私与安全性 → 仍要打开」，或者自己跑 `xattr -dr com.apple.quarantine MacMemoryCPUTempWidget.app`；源码构建不涉及这一步。

## 许可

MIT，见 [LICENSE](LICENSE)。
