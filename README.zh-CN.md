# maccy-pro

[English](./README.md) | 简体中文

基于 [Maccy](https://github.com/p0deje/Maccy) 深度优化和重构的高性能 macOS 分栏剪贴板管理器。安装后的应用名称保持为 **Maccy**，可直接复用你现有的剪贴板历史数据库与系统权限配置。

支持 **macOS Sonoma 14** 及更高版本。

## 核心特性

- **双栏实时预览**：左侧历史列表 + 右侧可拖拽调宽的实时预览面板（支持图片双击用系统预览打开、HEX 色卡预览、文件卡片、链接直达以及大文本原生流畅渲染），随时按 `⌃Space` 显示/隐藏预览栏。
- **按内容类型筛选**：按 `⌘P` 或点击右上角筛选菜单，一键切换 **全部 / 图片 / 文本 / 链接 / 文件 / 颜色**。
- **顺序锁定工作流**：默认按首次复制时间排序（Order Locked）并开启回车自动粘贴，连续粘贴多条记录或图片时列表不会乱跳。
- **多选与队列粘贴**：支持 `⇧↑`/`⇧↓` 和 `⌘+点击` 多选：
  - `↵`：进入 **Paste Queue**（按 `⌘V` 逐条粘贴）
  - `⌘↵`：**Paste All** 自动依次粘贴全部选中项
  - `⌘C`：纯文本多选自动合并复制，含图片/文件时自动装入粘贴队列
- **Electron / 微信图片粘贴兼容**：针对仅提供 TIFF 的截图工具自动用 ImageIO 生成并缓存 PNG 数据，粘贴前可靠恢复前台应用焦点。
- **高性能架构**：基于 ImageIO 的后台硬件降采样缩略图与预览图、仅读文件头获取图片尺寸、SwiftData 预览文本惰性加载、色卡 `NSCache` 缓存、多核并行模糊搜索、零首击延迟节流器。

## 常用快捷键

| 快捷键 | 功能 |
| --- | --- |
| `⌘⇧V` | 唤出 / 关闭 Maccy 面板 |
| `↵` | 粘贴当前选中项（多选时启动队列粘贴） |
| `⌘↵` | 依次粘贴全部选中项（多选模式） |
| `⌘C` | 仅复制选中项（不自动粘贴） |
| `⌘P` | 切换内容类型筛选 |
| `⌥P` / `⌘⇧P` | 置顶 / 取消置顶 |
| `⌃X` / `⌥⌫` | 删除选中项 |
| `⌃Space` | 显示 / 隐藏右侧预览栏 |
| `⌘,` | 打开偏好设置 |
| `⌘⌥⌫` | 清空未置顶历史 |
| `⌘⌥⇧⌫` | 清空全部历史（含置顶） |
| `Esc` | 退出多选 → 清空搜索 → 重置筛选 → 关闭面板 |

## 编译与安装

```bash
./scripts/build-and-install.sh
```

脚本会自动编译 `Release` 版本、对应用包深度签名（如钥匙串存在 `"Maccy Local Dev"` 证书则自动使用，否则使用临时签名 `-`）、替换 `/Applications/Maccy.app` 并启动。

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

本项目基于 Alexey Rodionov 的开源项目 [p0deje/Maccy](https://github.com/p0deje/Maccy) 演进，沿用 [MIT License](./LICENSE)。
