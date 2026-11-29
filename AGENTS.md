# MonicalPicTool 项目交接

MonicalPicTool 是独立的桌面截图工具项目，首版面向在 Mac 上看课程、读文章、留存项目素材和制作配图的用户。主要痛点是普通截图后还要切换窗口处理，长页面分散在多张图里，缩小后的长图又难以准确标注。

## 入口与目录

- [Mac 首版规格与验收场景](docs/plans/macos-capture/spec.md) 是已确认需求的依据。同一产品的新功能继续归入本项目。
- [技术设计](docs/plans/macos-capture/technical-design.md)记录 Mac 端技术基线、数据边界和实机验证计划。
- [外观与交互设计](docs/plans/macos-capture/appearance.md)包含取色、选区编辑、长图、翻译、卡片和钉图界面及[可操作外观稿](docs/plans/macos-capture/design/index.html)。
- [开发记录](docs/plans/macos-capture/progress.md) 按日期追加阶段结果、实际问题、处理经过、验证情况和下一步。
- [分批开发计划与任务单](docs/plans/macos-capture/development-plan.md)列出 Mac 首版的交付顺序、前置任务和每批的实机验收方式。单项开发状态维护在对应任务单中。

## 开发与验证注意事项

普通截图在当前选区下方原地编辑。滚动截图复用同一选区，进入独立的可缩放长图编辑区。选框前复制色值写纯文本，编辑区勾选复制图片，图钉将成图悬浮在桌面。各出口按规格分别验收。OCR 在本机离线工作，翻译服务只接收本次选择的待译文字。

原生应用入口在 `Sources/MonicalPicTool/`。普通选区和长图共用 `Picture` 和 `Canvas`，新增图像处理操作时应同时核对预览、复制、保存和钉图。验证从空白开始绘制、从形状边线或笔迹开始移动，以及点击已有对象修改其样式，文字输入应在画布原位获得键盘焦点。真实桌面截图依赖系统录屏授权，联网翻译依赖本机钥匙串中的个人 DeepL 密钥。测试样图和独立剪贴板可用于复现问题。

[运行与构建说明](README.md)给出打包和测试命令。[原生验收记录](docs/plans/macos-capture/native-acceptance.md)列出 11 个场景的实测证据、长图资源上限和剩余桌面验收项。
