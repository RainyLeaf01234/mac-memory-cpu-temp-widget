# MemTempWidget

贴在桌面上的内存 / 温度小卡片。显示内存占用、CPU 温度、进度条和 60 秒趋势线。

## 用法

    ./install.sh

装到 ~/Applications/MemTempWidget.app，并注册登录自启（~/Library/LaunchAgents/local.memtemp.widget.plist）。
跑起来以后不用管：每次登录自动开，崩溃或被杀会自动拉起。改了代码重新跑一次 ./install.sh 就行。

卡片出现在桌面右上角，按住拖动，右键退出，位置会记住。
右键退出是正常退出，本次登录不再拉起，下次登录照常启动。不想用了：

    ./install.sh uninstall    # 停掉并删除程序和自启项

    ./test.sh    # 跑测试
    ./build/MemTempWidget.app/Contents/MacOS/MemTempWidget --dump    # 打印当前读数（内存和温度）

## 说明

- 纯 AppKit，无依赖，swiftc 直接编译，不需要 Xcode。
- 内存口径和活动监视器「已使用内存」一致（App + 联动 + 压缩）。
- 温度走 Apple Silicon 的私有 HID 传感器接口（PMU tdie），不用 root；系统升级后如果读不到会显示 --°C，内存照常。
- 贴在桌面（普通窗口下面），不抢焦点，没 Dock 图标，不联网，无子进程。
- 实测常驻内存约 14 MB，CPU 约 0.28%（top 一分钟均值）。
- 毛玻璃用的是 macOS 26 原生 Liquid Glass（NSGlassEffectView，clear 样式），清透透出壁纸配白字，和系统桌面小组件一个观感，不随浅色 / 深色模式变。
- 温度每秒轮询一个传感器，约 24 秒转完一轮，显示最近读数的最大值。
