# 护眼提醒 EyeCareReminder

Windows 上常驻的小工具：用电脑久了，屏幕右下角弹一张圆角卡片，让你起来走走。它会检查你是不是真的离开过键盘。

不联网，不要账号，不弹模态窗，不改系统护眼设置。一个 PowerShell 脚本 + 一个计划任务，装完就忘。

![90 分钟提醒卡](screenshots/cute-normal.png)

## 它怎么提醒

按累计用电脑的时长分四档，强度递增。

| 档位 | 触发 | 长什么样 | 停留 |
| --- | --- | --- | --- |
| 1 | 40 分钟 | 右下角胶囊小条，不抢焦点 | 5 秒自动消失 |
| 2 | 90 分钟 | 奶油色卡片，粉按钮 | 40 秒自动收起 |
| 3 | 120 分钟 | 橙按钮卡片 | 不自动消失，要手动处理 |
| 4 | 180 分钟 | 全屏倒数遮罩，20 秒 | 倒数或按钮结束 |

卡片上有两个选择：**我休息好了**（清零重来）、**再玩 5 分钟**（延后，到点再弹）。

计时只算你真的在用的时间。连续 5 分钟没有键鼠输入就当人走了，暂停累加。

## 和别的提醒软件不一样的地方

**打游戏时它不打断你。** 工具会判断前台窗口是不是铺满整块屏幕。是的话，第一档提前到 25 分钟，前两档只弹一种不夺取焦点的静默小卡，你在游戏里不会掉操作。第三、四档照常遮屏，这两档本来就该打断。

**它会抓你假休息。** 点"我休息好了"不代表放过你，接着有 150 秒的观察窗。这期间累计空闲到 40 秒才算有效休息，弹一句"休息有效，眼睛记你一功"；没走够就记一次假休息。周末复盘会把真休和假休摆在一起给你看。

**有每周账本。** 每周日 20:00 弹一张小报告：本周总时长、日均、最长一口气坐了多久、真休几次假休几次、最集中在哪个时段。

| 静默小卡（全屏时） | 120 分钟卡 |
| --- | --- |
| ![](screenshots/cute-quiet.png) | ![](screenshots/cute-strict.png) |

## 安装

需要 Windows 10 / 11，自带 PowerShell 5.1 就行。**不需要管理员权限。**

1. 下载仓库（`Code → Download ZIP`）并解压
2. 双击 `install.bat`
3. 看到"装好了"就完事了

安装脚本做四件事：复制程序到 `%LOCALAPPDATA%\EyeCareReminder`、写入默认配置（已有则不动）、按当前用户装一份可爱字体、注册登录自启的计划任务并立即启动。

想先看看效果，不用等 90 分钟：

```
powershell -ExecutionPolicy Bypass -File "%LOCALAPPDATA%\EyeCareReminder\EyeCareReminder.ps1" -Test normal
```

`-Test` 后面可以跟 `light`、`quiet`、`normal`、`strict`、`overlay`、`stats`，对应六种卡片。

## 常用命令

```
Start-ScheduledTask -TaskName EyeCareReminder    # 启动
Stop-ScheduledTask  -TaskName EyeCareReminder    # 停止
```

```
powershell -File EyeCareReminder.ps1 -Status        # 当前状态
powershell -File EyeCareReminder.ps1 -Stats         # 近 7 天明细
powershell -File EyeCareReminder.ps1 -Week          # 本周复盘
powershell -File EyeCareReminder.ps1 -RestoreScreen # 还原被压暗的屏幕
```

## 配置

改 `%LOCALAPPDATA%\EyeCareReminder\config.json`，**改完要重启任务**才生效。

| 字段 | 默认 | 说明 |
| --- | --- | --- |
| `Tiers` | `40,90,120,180` | 四档分钟数，嫌烦就改成 `60,120` |
| `IdleMinutes` | `5` | 多久没输入算离开 |
| `FullscreenFirstMinutes` | `25` | 全屏时第一档提前到的分钟数 |
| `RestCheckSeconds` | `40` | 算有效休息所需的连续空闲秒数 |
| `RestCheckWindowSeconds` | `150` | 点休息后的观察窗口 |
| `NightStart` / `NightEnd` | `22` / `6` | 夜间时段 |
| `NightDim` | `false` | 夜间自动压暗屏幕（默认关，见下方说明） |
| `AnimationMs` | `420` | 弹入动画时长，设 `0` 不动画 |
| `Frosted` / `FrostedAlpha` | `true` / `230` | 毛玻璃底及其不透明度 |

`NightDim` 默认关闭是有意的：开启后会把屏幕亮度和蓝光一起压下去，做设计、修图、调色的人会很难受。要开就自己改成 `true`，退出时会自动还原。

## 它动你电脑的哪些地方

全部列清楚，没有别的：

- 新建目录 `%LOCALAPPDATA%\EyeCareReminder\`（程序、配置、记录、日志）
- 注册一个计划任务 `EyeCareReminder`，触发器是当前用户登录
- 在 `HKCU\Software\Microsoft\Windows\CurrentVersion\Fonts` 加一条字体记录，字体文件放在 `%LOCALAPPDATA%\Microsoft\Windows\Fonts\`

不写 `HKLM`，不改组策略，不动注册表启动项，不开服务，不联网。

## 卸载

双击 `uninstall.bat`，会先还原屏幕颜色、停掉任务、删除任务和目录。字体会保留（别的程序可能在用）；想一起删就在 PowerShell 里跑 `uninstall.ps1 -RemoveFont`。

## 常见问题

**杀毒软件报警。** 隐藏窗口 + 注册计划任务 + 修改屏幕色彩，这三样凑一起很像恶意软件的行为，360 和火绒大概率会拦。代码全在这里，可以自己读；也可以先把 `Frosted` 关掉试试是否还报。

**卡片字体不对，变成普通黑体。** 字体没装上。手动双击 `fonts\ZCOOLKuaiLe-Regular.ttf` 选"安装"即可。脚本有回退逻辑，字体缺失不会崩。

**独占全屏的游戏看不到提示。** 桌面窗口盖不到独占全屏层上。把游戏改成"无边框窗口"模式就正常了。

**毛玻璃看起来是糊的静态图。** 是的。它在卡片出现前抓一张桌面快照做模糊，不是实时模糊。换来的是不吃显卡、不掉帧。背后放视频时不会跟着动。

![180 分钟全屏遮罩](screenshots/cute-overlay.png)

## 实现说明

单个 PowerShell 5.1 脚本，约 1800 行，界面用 WinForms 手绘。

| 关注点 | 做法 |
| --- | --- |
| 空闲判定 | `GetLastInputInfo` 取系统级空闲时长 |
| 全屏判定 | `GetForegroundWindow` + `GetWindowRect` + `MonitorFromWindow` |
| 圆角 | `GraphicsPath` 赋给 `Form.Region`，`Paint` 里画描边 |
| 不抢焦点 | 扩展样式加 `WS_EX_NOACTIVATE`、`WS_EX_TOOLWINDOW`，重写 `ShowWithoutActivation` |
| 弹窗不卡计时 | 弹窗期间 `Application::DoEvents()` 泵消息，计时循环照走 |
| 单实例 | 互斥体 `Local\EyeCareReminder_SingleInstance` |
| 弹入动效 | 欠阻尼弹簧 `1 - e^(-5p)·cos(14p)`，420ms 过冲回弹 |

## 字体与许可

界面字体是[站酷快乐体](https://www.zcool.com.cn/special/zcoolfonts/)，免费可商用，随仓库附带。

代码 MIT 许可，随便改随便发。
