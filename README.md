<p align="center">
  <img src="docs/cover.jpg" width="820" alt="本地番茄钟 LocalPomodoro，Mac 上的离线专注计时器。菜单栏面板和桌面悬浮窗都可以暂停计时。">
</p>

<p align="center">
  <strong><a href="https://github.com/WuMeng-NanC/LocalPomodoro/releases/download/v1.2.2/LocalPomodoro-1.2.2-macOS-arm64.zip">下载 Mac 版 ↓</a></strong>　·　<a href="https://github.com/WuMeng-NanC/LocalPomodoro/releases/tag/v1.2.2">版本说明与校验值</a>　·　<a href="https://github.com/WuMeng-NanC/LocalPomodoro/issues">反馈问题</a>
</p>

<p align="center">Apple 芯片 · macOS 13 及以上 · 简体中文界面</p>

**写到一半，番茄钟响了。** 你可以休息，也可以点「再学 5 分钟」，把这段话写完。多出来的时间会记在这一次专注里，番茄数仍然只加一。

LocalPomodoro 是一款用 SwiftUI 编写的 Mac 番茄钟。无需账号，离线运行，学习记录只保存在你的 Mac 上。

*An offline Pomodoro timer for the Mac menu bar. Keep a floating countdown on your desktop, extend a session without double-counting it, and see your year in a focus heatmap. The interface is in Simplified Chinese.*

## 专注四次，收下四颗番茄

默认用四个圆点表示进度。想看动画，打开「设置」→「本组进度」→「番茄小卫士大战小僵尸」。点「演示整组」就能看完下面这一轮，不会写入学习记录。

<p align="center">
  <img src="docs/four-tomatoes.gif" width="564" alt="番茄小卫士依次击中四个小僵尸。每完成一次专注，就多一颗番茄。">
</p>

每次学习默认 25 分钟，短休息 5 分钟，第四次完成后长休息 15 分钟。到时由你决定何时进入下一阶段。控制面板打开时，按空格可以暂停或继续。

## 这一年，时间花在哪几天？

在控制面板点「统计」或按 `⌘Y`，可以看最近 7 天、30 天和全部学习趋势。把指针停在热力图的某一天，就能看到那天学了多久。

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/stats-dark.png">
    <img src="docs/stats-light.png" width="650" alt="学习统计面板，包含专注时长、连续学习天数、学习趋势、年度热力图和下一个里程碑。截图使用演示数据。">
  </picture>
</p>

截图使用演示数据。也可以看看[深色模式下的原生圆点面板](docs/native-dark.png)。

## 安装与使用

1. [下载 1.2.2 压缩包](https://github.com/WuMeng-NanC/LocalPomodoro/releases/download/v1.2.2/LocalPomodoro-1.2.2-macOS-arm64.zip)，解压后把「本地番茄钟」拖进「应用程序」。
2. 打开应用，点屏幕右上角菜单栏里的计时器，选择「开始学习」。
3. 想把倒计时放在桌面上，进入「设置」→「显示方式」→「桌面悬浮窗」。

**首次打开**　本版本使用本地临时签名，未经 Apple 公证。若 macOS 提示无法验证开发者，可以先核对[发布页](https://github.com/WuMeng-NanC/LocalPomodoro/releases/tag/v1.2.2)上的 SHA-256 校验值，或自行从源码构建。

退出应用时，正在运行的计时会继续，已暂停的计时会保持暂停。学习记录保存在 `~/Library/Application Support/cn.local.pomodoro.timer/Pomodoro.sqlite3`。

## 从源码构建

在 Apple 芯片的 Mac 上安装 Xcode 或兼容的 Xcode 命令行工具，在仓库根目录运行以下命令。

```sh
./Tools/build-release.sh
./Tools/test.sh
```

生成的应用位于 `交付/本地番茄钟.app`。在已登录的 Mac 桌面运行 `./Tools/test.sh --ui`，还可以检查按钮、键盘操作和两种进度样式。

如果它陪你写完了一段话、读完了一篇论文，欢迎点右上角的 **Star ⭐** 收藏这个项目。
