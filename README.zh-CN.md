# maccy-pro

[English](./README.md) | 简体中文

基于 [Maccy](https://github.com/p0deje/Maccy) 深度重构与性能优化的高速 macOS 双栏剪贴板管理器。安装后的应用名与数据路径保持为 **Maccy**，可直接无缝延续现有剪贴板历史与系统权限配置。

支持 **macOS Sonoma 14** 及更高版本。

## 切换界面语言

打开 Maccy 面板后按 ⌘,，在**通用 → 语言**中选择“跟随系统”“简体中文”或“English”，然后点按**重启 Maccy**。英文界面中的对应选项为 **General → Language → Restart Maccy**。此设置只影响 Maccy，切换语言时会保留剪贴板历史记录。

## 相对原版 Maccy 的核心改进

| 维度 | 原版 Maccy | maccy-pro |
| --- | --- | --- |
| **界面与预览** | 单栏下拉列表 + 独立滑出预览窗口（`SlideoutView`），搜索筛选时窗口高度反复跳动 | 稳定不跳动的**一体化双栏布局**，支持拖拽调整预览栏宽度，按 `⌃Space` 原地显示/隐藏预览栏 |
| **内容类型筛选** | 仅支持关键词搜索 | 右上角内置**类型筛选器**（全部 / 图片 / 文本 / 链接 / 文件 / 颜色），支持 `⌘P` 快速循环切换 |
| **顺序锁定工作流** | 每次粘贴把条目顶到最前（`lastCopiedAt`），连续粘贴容易乱序 | 默认按首次复制顺序（`Order Locked`）+ 回车自动粘贴，重新打开时精准保留光标位置 |
| **多选与批量粘贴** | 仅支持基础 PasteStack | 支持 **全部粘贴** 自动顺序全贴（`↵`）、**粘贴队列** 手动逐条粘贴队列（`⌘↵`）、智能**复制**（`⌘C` 纯文本自动换行合并、图片/文件自动装队），底栏实时显示选中数与快捷键提示 |
| **富媒体预览体验** | 基础文本/图片预览 | 大画布预览：双击或按钮用系统“预览”打开图片（自动匹配 `.png`/`.jpg`/`.heic`/`.tiff`）、HEX 色卡展示、文件卡片、链接一键打开、紧凑两行元信息栏与行内悬停删除按钮 |
| **Electron / 微信图片粘贴** | 仅提供 TIFF 的截图（如 PixPin）在 Electron/微信 中常无法粘贴；非激活面板关闭后偶发丢焦点 | 通过 ImageIO 自动生成并缓存 `public.png`、粘贴前显式恢复上一个前台应用焦点、立即同步 `changeCount` 防止自写入重复入库 |
| **图片渲染与内存** | 检查 `hasImage`、读尺寸、生成缩略图都会在 `@MainActor` 全量解码整张大图 | 用 `CGImageSource` 仅读文件头获取像素尺寸（~0.02 ms）、后台线程硬件加速降采样生成 Retina 缩略图与预览图，列表渲染零全图解码 |
| **启动与滚动性能** | 启动时一次性加载全部 SwiftData `contents` 并解析 RTF/HTML；滚动每帧重复 `lockFocus()` 画色卡、反复调用 LaunchServices 查应用名 | `previewText` 惰性加载、零解码判断文本/富文本/图片、色卡 O(1) 快筛 + `NSCache` 缓存、应用名缓存、移除全列表隐式 diff 动画、仅在 macOS 26 启用离屏 `.drawingGroup()` |
| **搜索与写入速度** | `Throttler` 符号 Bug 导致每次按键强行卡顿 200 ms；单线程模糊搜索；每条记录重复编译正则；每次复制全量 `O(N log N)` 重排 | 修复 `Throttler`（首击 0 ms 响应、30 ms 防抖、清空零延迟）、正则预编译、大数据量多核并行模糊搜索、新复制 O(1) 插头、历史裁剪单次批量落库、去掉删除时的 4 次冗余 SQL 统计查询 |
| **稳定性与代码精简** | 非激活面板下 `NSApp.keyWindow == nil` 导致中文输入法与搜索框 `⌘C` 异常；固定键位与 `⌘C`/`⌘P` 冲突；残留大量旧版滑出窗口代码 | 统一 `activeFirstResponder` 修复中文输入法与搜索框复制、弹窗/Sheet 安全回车拦截、保留键位排除 `c`/`p`、筛选状态下 Pin 实时同步、修复分栏光标栈失衡、更新 Sparkle `SUFeedURL` 防止被原版覆盖，并删除 4 个废弃文件（精简 470+ 行死代码） |

## 常用快捷键

| 快捷键 | 功能 |
| --- | --- |
| `⌘⇧V` | 唤出 / 关闭 Maccy 面板 |
| `↵` | 粘贴当前选中项（多选时自动依次粘贴全部选中项） |
| `⌘↵` | 启动粘贴队列，按 `⌘V` 手动逐个粘贴（多选模式） |
| `⌘C` | 仅复制选中项（搜索框有选中文本时优先复制搜索文本） |
| `⌘P` | 切换内容类型筛选 |
| `⌥P` / `⌘⇧P` | 置顶 / 取消置顶 |
| `⌃X` / `⌥⌫` | 删除选中项 |
| `⌃Space` | 显示 / 隐藏右侧预览栏 |
| `⇧↑` / `⇧↓` / `⌘+点击` | 多选历史记录 |
| `⌘,` | 打开偏好设置 |
| `⌘⌥⌫` | 清空未置顶历史 |
| `⌘⌥⇧⌫` | 清空全部历史（含置顶） |
| `Esc` | 退出多选 → 清空搜索 → 重置筛选 → 关闭面板 |

## 下载或从源码编译安装

### 直接下载可执行文件（macOS 14+，Apple Silicon）

前往 [GitHub Releases](https://github.com/mali20040111/maccy-pro/releases/latest) 下载 `Maccy.dmg`（或 `Maccy.app.zip`），打开镜像并将 `Maccy.app` 拖入 `Applications` 即可使用。

### 从源码编译安装

```bash
./scripts/build-and-install.sh
```

脚本编译 Release 并深度签名（优先使用钥匙串里的 `Maccy Local Dev`，否则使用临时签名）。它先在安装卷上复制并验签，再停止目标进程、原子交换两个应用包。只有确认安装路径下的新进程已完成启动并持续存活一小段时间，才清理已核验的旧包和构建副本。原版有证书签名时，新版必须符合原签名要求。若新版启动失败，脚本恢复旧包，并尽量恢复安装前的运行状态；失败的构建产物保留。它不发送会触发「退出时清空历史」的应用退出命令。

运行 `./scripts/test-install.sh` 可以用隔离的临时签名包验证安装过程，不覆盖正式应用。失败现场及恢复边界见[安装与恢复说明](docs/installation-recovery.md)。

### 运行单元测试

```bash
xcodebuild \
  -project Maccy.xcodeproj \
  -scheme Maccy \
  -derivedDataPath .build/DerivedData \
  -destination 'platform=macOS' \
  -only-testing:MaccyTests \
  CODE_SIGN_IDENTITY="-" \
  CODE_SIGNING_REQUIRED=NO \
  DEVELOPMENT_TEAM="" \
  test
```

## 致谢与许可证

本项目最初源自 Alexey Rodionov 的开源项目 [p0deje/Maccy](https://github.com/p0deje/Maccy)，经深度重构后作为独立项目维护，沿用 [MIT License](./LICENSE)。
