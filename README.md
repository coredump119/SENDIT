# SENDIT

微信扣号分发助手：把一批编号图片 + 一段群聊记录，变成按人拆好的文件夹 / 相册分组。

发送仍走微信本身，工具不碰微信客户端。**纯本地，零网络。**

## 能做什么

1. 导入编号图片（拖文件夹 / 选文件 / 从相册多选）
2. 粘贴微信群聊「多选 → 复制」的文本
3. 按先到先得 + 每人限量 + 作者自留，算出每个编号归谁
4. 支持取消、换号、待确认、手动改归属、多轮补发
5. 导出：
   - **macOS**：按人拆成子文件夹，可直接在 Finder 里发给微信
   - **iOS / Android**：一人一卡，保存原图到相册后再在微信里选图发送
   - **Web**：打包 ZIP 下载（方便 Windows 等环境）
6. 断点恢复（手机 / macOS / Windows）：做到一半退出、被系统回收或闪退，再打开会回到上次那一步；点「新批次」即清掉。网页版不保存。
7. 记住常用设置（手机 / macOS / Windows）：每人限量、开始时间、作者昵称、导出选项改过之后自动记住，新批次直接带上，随时可改。作者自留的编号每批不同，不记。

## 平台

| 平台          | 状态                 |
| ------------- | -------------------- |
| macOS         | 桌面版               |
| iOS / Android | 手机版               |
| Web           | 浏览器版（ZIP 导出） |

在线试用（Web）：https://sendit-73d.pages.dev

## 快速开始

需要本机已安装 [Flutter](https://docs.flutter.dev/get-started/install)（建议 3.x）。

```bash
git clone https://github.com/coredump119/SENDIT.git
cd SENDIT
flutter pub get
flutter test                 # 核心引擎单测
flutter run -d macos         # 桌面
flutter run                  # 连着的手机 / 模拟器
flutter run -d chrome        # 网页
```

Release 构建示例：

```bash
flutter build macos --release
flutter build apk --release
flutter build ipa --release
flutter build web --release
```

## 怎么用

1. **图片**：拖入或选择编号好的图片（如 `001.png` …）；也可按顺序自动编号，并拖动缩略图调整。
2. **聊天**：从微信多选消息复制，粘贴进 App，点解析；可设起点、每人限量、作者自留。
3. **归属**：核对网格，点编号可改人；处理待确认项。
4. **拆分 / 导出**：选输出目录，或保存到相册，或下载 ZIP；可复制「分配公告」贴回群里。

示例聊天文本见 [`samples/chat_sample.txt`](samples/chat_sample.txt)。

## 隐私

- 不联网、不上传、不需要账号。
- macOS 沙盒仅申请「用户选择的文件」读写，不申请网络权限。
- Android 主清单不申请 `INTERNET`。
- 断点恢复的存档是 App 私有目录里的一个小文件（聊天文本和各步设置，不含图片），不进 iCloud / 系统备份；点「新批次」或卸载即删除。
- 手机上选图、保存时产生的临时副本会自动清理。
- 重开后读不到的图：手机按相册里的原图重新取，macOS 需要重新选一次原来的文件夹；编号和归属不变，确实找不回的那张保存时跳过，也可以从相册补选。
- 示例与测试仅使用虚构昵称。

## 项目结构

```
lib/
  core/       # 解析、编号、分配、报告（纯 Dart，可单测）
  platform/   # 桌面 / 手机 / Web 平台差异
  ui/         # 界面与状态
samples/      # 示例聊天文本与演示图
test/         # 单测与 golden
```

## 贡献

Issue / PR 欢迎。改核心逻辑时请先跑：

```bash
flutter test
```

## License

[MIT + Commons Clause](LICENSE)：源码公开，免费。

- **可以**：自己用（包括跑图、售图时拿它整理和分发）、改、转发给别人。
- **必须**：二传、二改时保留原作者署名和 LICENSE 全文，不要当成自己的出品。
- **不可以**：把 SENDIT 或基于它改出来的工具、服务拿去收费出售。

`4f5950d`（2026-12-14）及之前的版本当时以纯 MIT 发布，那些版本仍按 MIT 授权；之后的版本适用本许可。

## 下载 / Download

- **Windows**：到 [Releases](../../releases/latest) 下载 `SENDIT-x.y.z-windows-setup.exe`（安装版）或 `-windows-portable.zip`（解压即用）。首次运行 SmartScreen 可能提示"未知发布者"，点"更多信息 → 仍要运行"即可（没有购买代码签名证书）。
- **网页版**：https://sendit-73d.pages.dev （任何浏览器，纯本地计算）
- **iOS**：TestFlight（联系作者）
- **Android**：Releases 页下载 APK
- **macOS**：`flutter build macos --release` 自行编译，或联系作者

### 发布流程（维护者）
```bash
# 改 pubspec.yaml 的 version，然后：
git tag v0.9.1 && git push origin v0.9.1
```
GitHub Actions 会自动编译 Windows 安装包和 zip，并创建 Release。
