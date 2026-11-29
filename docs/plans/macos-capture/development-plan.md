# Mac 首版分批开发计划

2026-11-29 · 5 批，16 项原生开发与验收任务。任务 01–15 的功能已进入 Mac 0.1.0 原生构建。任务 16 已复测普通截图、原生窗口滚动、钉图与系统另存为，修复了钉图拖动问题。剩余环境与真实翻译验收见记录。[逐场景验收记录](native-acceptance.md)

| 批次 | 本批开发任务 | 批末在 Mac 上怎么试 |
|---|---|---|
| 1 · 日常截图、保存与取色 | [01 用快捷键截取矩形并复制](tasks/01-native-capture.md)<br>[02 通过系统窗口给截图命名和另存为](tasks/02-save-as.md)<br>[03 选框前复制指针处的色值](tasks/03-sample-color.md) | 在浏览器里按快捷键，框住一段正文，点勾后粘贴到笔记；再试一次另存为，最后单独取走页面上的一个色值。 |
| 2 · 原地标注、打码与钉图 | [04 截取圆角矩形和手绘轮廓](tasks/04-shape-selection.md)<br>[05 绘制并逐个修改标注](tasks/05-annotations.md)<br>[06 手动涂抹隐私区域](tasks/06-manual-mosaic.md)<br>[07 把当前成图钉在桌面](tasks/07-desktop-pin.md) | 给截图画箭头、改文字、遮住两处个人信息，把成图钉在桌面，切到写作软件继续对照。 |
| 3 · 滚动长截图 | [08 手动滚动截取正文并输出基础长图](tasks/08-scroll-capture.md)<br>[09 处理滚动接缝、回滚与长图资源占用](tasks/09-stitch-recovery.md)<br>[10 放大标注长图并复制、保存或钉住全幅](tasks/10-long-editor.md) | 在真实阅读器里截三屏以上正文，放大标记中间一段，再粘贴出完整长图。 |
| 4 · 文章配图与水印 | [11 将截图做成浮起的卡片](tasks/11-card-style.md)<br>[12 添加自选 Logo 并复用上次样式](tasks/12-logo-watermark.md) | 把截图做成带底色与阴影的卡片，加上自己的 Logo；下一张图能沿用样式并继续修改。 |
| 5 · 本地提字、翻译与首版验收 | [13 离线提取整张图或框选区域的文字](tasks/13-offline-ocr.md)<br>[14 仅发送选中文字并提供中英对照](tasks/14-translation-service.md)<br>[15 默认原位回填译文并输出翻译图](tasks/15-in-place-translation.md)<br>[16 在当前 Mac 完成首版场景验收](tasks/16-mac-acceptance.md) | 断网摘出一句话；联网后仅翻译选中的段落，微调译文框后复制成图；复核首版全部验收场景。 |

## 顺序与依赖

第一批先产出能被其他 App 使用的真实截图，验证权限、屏幕坐标和剪贴板。第二批结束时就有一个能用于日常标注和对照的版本。第三批单独安排滚动截图，因为跨 App 滚动与接缝质量需要用真实内容验证，后续卡片和翻译都可沿用此前的成图与编辑能力。

批次给出建议交付顺序；单项的硬依赖写在任务单里。01 完成即可用任务 08 的连续行号样例提前验证滚动风险。第三批先交付慢滚的完整路径（08），再分别处理异常接缝（09）与缩放编辑（10）。若翻译供应商尚未确定，14 可先验证网络请求边界，15 可用固定译文完成排版；真实翻译仍是首版总验收的一项。

## 产品规格覆盖

| 已确认的验收场景 | 承接任务编号 |
|---|---|
| 截图启动和取色 | [01](tasks/01-native-capture.md)、[03](tasks/03-sample-color.md) |
| 钉在桌面 | [07](tasks/07-desktop-pin.md)、[10](tasks/10-long-editor.md) |
| 跨应用选区 | [01](tasks/01-native-capture.md)、[04](tasks/04-shape-selection.md) |
| 标注可改 | [05](tasks/05-annotations.md)、[10](tasks/10-long-editor.md) |
| 手动马赛克 | [06](tasks/06-manual-mosaic.md) |
| 卡片与水印 | [11](tasks/11-card-style.md)、[12](tasks/12-logo-watermark.md) |
| 滚动、缩放与输出 | [08](tasks/08-scroll-capture.md)、[09](tasks/09-stitch-recovery.md)、[10](tasks/10-long-editor.md) |
| 离线提字 | [13](tasks/13-offline-ocr.md) |
| 翻译的数据范围 | [13](tasks/13-offline-ocr.md)、[14](tasks/14-translation-service.md) |
| 两种翻译结果 | [14](tasks/14-translation-service.md)、[15](tasks/15-in-place-translation.md)、[16](tasks/16-mac-acceptance.md) |
| 复制与另存为 | [01](tasks/01-native-capture.md)、[02](tasks/02-save-as.md)、[10](tasks/10-long-editor.md) |

## 执行与交接

每次可按批次或任务编号开工。以具体任务单的状态为准，完成时勾选已验证的条件，在[开发记录](progress.md)追加实际构建命令、实机结果、阻塞和下一项。任务 16 汇总跨功能组合的首版验收。当前尚无原生工程实测工期，批次大小按可验证交付划分。

Windows 与用户自定义快捷工作流留到后续。第一批的截图启动快捷键只负责进入捕获状态；工作流如何组合、保存和绑定按键，待基础工具实际使用后再定。
