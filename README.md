# MemTempWidget

贴在桌面上的内存 / 温度小卡片。显示内存占用、CPU 温度、进度条和 60 秒趋势线。

## 用法

    ./install.sh

装到 ~/Applications/MemTempWidget.app，并注册登录自启（~/Library/LaunchAgents/local.memtemp.widget.plist）。
跑起来以后不用管：每次登录自动开，崩溃或被杀会自动拉起。改了代码重新跑一次 ./install.sh 就行。

卡片固定在桌面右上角，压在桌面图标下面（那位置有图标的话图标会盖在卡片上）。它自己收不到点击，靠全局鼠标监听感知：在卡片上点一下切成白底黑字，过 4 秒自动变回玻璃；白底时再点一下也能马上切回。
不想用了：

    ./install.sh uninstall    # 停掉并删除程序和自启项

    launchctl bootout gui/$(id -u)/local.memtemp.widget    # 只临时停掉，下次登录还会起来

    ./test.sh    # 跑测试
    ./build/MemTempWidget.app/Contents/MacOS/MemTempWidget --dump    # 打印当前读数（内存和温度）

## 说明

- 纯 AppKit，无依赖，swiftc 直接编译，不需要 Xcode。
- 内存口径和活动监视器「已使用内存」一致（App + 联动 + 压缩）。
- 温度走 Apple Silicon 的私有 HID 传感器接口（PMU tdie），不用 root；系统升级后如果读不到会显示 --°C，内存照常。
- 贴在桌面图标下面、普通窗口下面，不抢焦点，没 Dock 图标，不联网，无子进程。
- 实测常驻内存约 15 MB，CPU 约 0.26–0.28%（top 一分钟均值）。
- 毛玻璃用的是 macOS 26 原生 Liquid Glass（NSGlassEffectView，clear 样式），玻璃层只留 60% 不透明度、白字单独叠在上面，壁纸透得更明显；固定白字，不随浅色 / 深色模式变。
- 玻璃上面另叠了一层静态高光装饰：左上最亮的 1 pt 高光边、顶部斜向反光、左上柔光、底部压暗、内外细线。原生 clear 玻璃自带折射和高光，但 alphaValue 会一起压暗，所以用这层补回来（不走私有 API）。
- 点卡片切白底：隐藏玻璃和装饰层，垫纯白圆角底，外观切浅色变黑字，图标重建，进度条颜色不变。4 秒后自动切回玻璃（休眠 / 锁屏时也会立刻切回）。全局监听鼠标点击，不需要辅助功能权限。只认单击的第一下（`clickCount == 1`），双击 / 连点的后几下忽略，不会来回抵消。
- 温度每秒轮询一个传感器，约 24 秒转完一轮，显示最近读数的最大值。
