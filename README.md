# MacMemoryCPUTempWidget

[English](README.en.md)

贴在桌面上的内存 / 温度小卡片。显示内存占用、CPU 温度、进度条和 60 秒趋势线。

![桌面效果](assets/screenshot.png)

在卡片上点一下切成白底黑字，3 秒后自动变回：

![点击演示](assets/demo.gif)

（图是从真实桌面合成截的，卡片上的读数是模拟数据。）

## 用法

两种装法，挑一个：

预编译版（不用装 Xcode 命令行工具）：去 [Releases](https://github.com/RainyLeaf01234/mac-memory-cpu-temp-widget/releases) 下载 `MacMemoryCPUTempWidget-1.0.1-arm64.zip`，解压后进目录运行：

    ./install-prebuilt.sh

从源码构建（不用完整 Xcode，装带 macOS 26 SDK 的 Xcode 命令行工具就行）：

    ./install.sh

都装到 ~/Applications/MacMemoryCPUTempWidget.app，并注册登录自启（~/Library/LaunchAgents/local.macmemorycputempwidget.plist）。
跑起来以后不用管：每次登录自动开，崩溃或被杀会自动拉起。改了代码重新跑一次 ./install.sh 就行。

卡片固定在桌面右上角，压在桌面图标下面（那位置有图标的话图标会盖在卡片上）。它自己收不到点击，靠全局鼠标监听感知：在卡片上点一下切成白底黑字，过 3 秒自动变回玻璃；白底时再点一下也能马上切回。
不想用了：

    ./install.sh uninstall    # 或者 ./install-prebuilt.sh uninstall；停掉并删除程序和自启项

    launchctl bootout gui/$(id -u)/local.macmemorycputempwidget    # 只临时停掉，下次登录还会起来

    ./test.sh    # 跑测试
    ./build/MacMemoryCPUTempWidget.app/Contents/MacOS/MacMemoryCPUTempWidget --dump    # 打印当前读数（内存和温度）

## 适用范围

只在一台机器上实测过：M5（10 核）/ 16 GB / macOS 26.7.3 / 单屏。下面没写「实测」的都只是没测过，别当成支持。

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

硬条件：

- macOS 26.0 及以上（二进制 minos 26.0）。玻璃用的是 NSGlassEffectView（Liquid Glass），不是弱链接，系统低了直接加载失败，不是退化成纯色。26.0–26.6 和 macOS 27 没测。
- Apple Silicon（arm64）。build.sh 编出来是单架构 arm64，Intel 跑不了；就算自己重编，Intel 的温度也不走这套 HID 接口，只会显示 --°C。
- 能登录桌面的图形会话。LaunchAgent 装在当前用户的 Aqua 会话里，每个用户一份。

各项功能：

- 内存：任意内存总量都能显示（整数 GB 不带小数，否则一位小数），超过 85% 变红。口径同活动监视器「已使用内存」，只在 macOS 26.7.3 上比对过。
- 温度：读 Apple Silicon PMU 的 HID 传感器（usage page 0xff00 / usage 5，名字含 tdie）。本机 M5 是 PMU tdie1..14 + PMU2 tdie1..10 共 24 个；社区资料说 M1–M4 也是这套命名，但没实测过。它其实是 PMU 芯片自己的 die 温度，不是 CPU 核心温度：绝对值比核心低 15–20°C，看趋势没问题，80°C 变红基本只在长时间重载才碰得到。读数只认 10–120°C。没有 tdie 就退到该 usage 下全部传感器；再读不到（虚拟机、以后系统改了接口之类）就显示 --°C，内存照常。传感器越多轮一圈越久，本机约 24 秒。
- 屏幕：只有一张卡片，贴主屏（NSScreen.main，取不到就用 screens.first，一般就是带菜单栏那块）右上角；不会每屏复制，也不跟鼠标走。卡片在桌面图标和所有窗口下面，全屏 / 最大化的 App 会把它盖住。代码里监听了屏幕参数变化，改 Dock 位置 / 分辨率 / 换显示器后会重新贴回右上角（没实测）；多显示器、Stage Manager 都没测。
- 点击：全局监听左键单击第一下，鼠标事件不要辅助功能权限；右键、双击第二下都不算。不判断点到了谁——点盖住卡片区域的别的窗口右上角或桌面图标也会切白底（看不见，3 秒自己恢复）。锁屏 / 休眠时忽略（没实测）。
- 界面：跟着系统语言走：系统语言是简体中文显示中文，其他语言（包括繁体中文）显示英文，没有手动切换。标签是「内存 / CPU 温度」或「Memory / CPU Temp」。温度只显示 °C；单位写 GB 其实是 GiB；固定深色玻璃白字，不随系统深浅色变；「降低透明度 / 增强对比度」交给系统玻璃自己处理，没单独测。
- 权限：不要 root，不要任何 TCC 权限。

## 隐私

- 只全局监听左键按下（`leftMouseDown`），不读键盘输入。
- 点击只用来判断鼠标坐标在不在卡片范围内，不关心点到了哪个窗口或图标。
- 不记录点击历史；不联网，不上传任何数据。

分发：

- 预编译 zip 在 Releases 里（里面是 app + install-prebuilt.sh）：解压后跑 ./install-prebuilt.sh 就装好了，不用装命令行工具；每用户装到自己的 ~/Applications 和 ~/Library/LaunchAgents，./install-prebuilt.sh uninstall 卸掉。
- 产物是 ad-hoc 签名、没公证。浏览器下载的 zip 会带 quarantine，install-prebuilt.sh 会把它去掉再装，由 launchd 直接拉起，不弹 Gatekeeper；要是自己直接双击 .app 会被拦，得去「系统设置 → 隐私与安全性 → 仍要打开」，或者手动 `xattr -dr com.apple.quarantine MacMemoryCPUTempWidget.app`。从源码构建没这个问题。
- 也可以用源码装：装好 Xcode 命令行工具（带 macOS 26 SDK）后 clone 下来跑 ./install.sh。
- 发新版：改 Resources/Info.plist 里的版本号，跑 ./package.sh 会生成 build/MacMemoryCPUTempWidget-<版本>-arm64.zip，传到 Release 就行。
- 仓库带 GitHub Actions（macos-26 runner）：推代码、打 tag 会自动跑 ./test.sh 和 ./package.sh，构建出的 zip 在 Actions 的 artifact 里也能下。
- 系统升级后 HID 温度接口可能失效（只丢温度）；macOS 27 没测。

## 资源占用

本机（M5 10 核 / 16 GB / macOS 26.7.3）静止状态下实测，测了约 2 分钟：

- 内存：`footprint` 的 phys_footprint 稳定在 14 MB（峰值 15 MB），16 GB 的 0.1% 不到；隔 30 秒采 5 次没波动。`ps` 的 RSS 显示 ~50 MB 是把共享系统库也算进去了，不是它自己占的。
- CPU：`top` 1 秒一个样本，120 个样本均值 0.259%（约 0.26%；top 的百分比按单个核心算，折合 10 核整机约 0.026%）。中位数 0.2%，最低 0.1%，最高 0.7%，没有一秒超过 1%。主要开销是每秒一次整卡重绘（约 2–3 ms）。
- 4 个线程；没有子进程，不联网（没有 socket，标准输入输出都指向 /dev/null），不写数据。点卡片切白底只换外观，不会多占资源。

## 说明

- 纯 AppKit，无依赖，用系统自带的 swiftc 直接编译，不需要完整的 Xcode IDE（装 Xcode Command Line Tools 就行）。
- 内存口径和活动监视器「已使用内存」一致（App + 联动 + 压缩）。
- 温度走 Apple Silicon 的私有 HID 传感器接口（PMU tdie），不用 root。
- 贴在桌面图标下面、普通窗口下面，不抢焦点，没 Dock 图标。
- 毛玻璃用的是 macOS 26 原生 Liquid Glass（NSGlassEffectView，clear 样式，深色外观），全强度、不动透明度，白字单独叠在上面，固定白字，不随浅色 / 深色模式变。边缘折射、高光和阴影都是系统原生的，没有自己叠装饰层。
- 点卡片切白底：隐藏玻璃，垫纯白圆角底，外观切浅色变黑字，图标重建，进度条颜色不变。3 秒后自动切回玻璃（休眠 / 锁屏时也会立刻切回）。全局监听鼠标点击，不需要辅助功能权限。只认单击的第一下（`clickCount == 1`），双击 / 连点的后几下忽略，不会来回抵消。
- 温度每秒轮询一个传感器，约 24 秒转完一轮，显示最近读数的最大值。

## 许可

MIT，见 [LICENSE](LICENSE)。
