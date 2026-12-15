# 流体云 FlowCloud

流体云是一个运行在 macOS 顶部的原生效率工具，把任务进度、消息提醒、文件暂存、网页收藏、图片灵感和文件转换放到同一个可展开的浮窗里。核心是及时展示真实任务状态，并让通知与对应任务、应用或文件直接关联。

项目使用 Swift / SwiftUI / AppKit，要求 **macOS 26.0 或以上**。它需要安装到本机运行。

## 文档

- [详细功能说明](docs/功能说明.md)：功能入口、操作流程、支持格式、数据保存与当前能力边界。
- [安装、更新与卸载指南](docs/安装指南.md)：智能体安装指令、系统依赖、权限设置、浏览器扩展和故障处理。
- [通知与任务接入](FlowCloud/通知接入说明.md)：第三方通知、自动任务读取和脚本上报。
- [浏览器扩展说明](FlowCloud/BrowserExtension/使用说明.md)：Chrome / Edge 网页和图片收集。
- [智能体工作约定](AGENTS.md)：安装流程和随源码改动同步维护文档的规则。

**功能说明随代码改动自动更新。** 向 `main` 推送相关源码后，GitHub Actions 会读取支持格式、默认参数、依赖及可选模块，更新本页和详细文档。新增交互流程由智能体同步维护模板；具体机制见[自动更新说明](docs/自动更新说明.md)。

[查看自动更新运行结果](https://github.com/zhechuan358-hash/jsidsianfsaifjsa-jfaos-/actions/workflows/sync-docs.yml)

## 把链接发给智能体安装

仓库地址：

```text
https://github.com/zhechuan358-hash/jsidsianfsaifjsa-jfaos-
```

把下面这段话和链接一起发给可以操作本机终端、访问仓库的智能体：

```text
请把这个仓库里的流体云安装到我的 Mac：
https://github.com/zhechuan358-hash/jsidsianfsaifjsa-jfaos-

先阅读根目录 README.md、AGENTS.md 和 docs/安装指南.md。
检查 macOS、Xcode Command Line Tools 和 /usr/bin/python3，按文档安装依赖、
构建源码并安装到 ~/Applications/FlowCloud.app，启动后验证实际运行路径。
如果已有流体云，先检查本地改动，退出旧应用并保留旧版和用户数据。
系统授权或浏览器扩展启用需要我操作时，带我完成对应步骤。
最后告诉我安装的分支和提交、运行路径、已验证功能及尚未完成的授权。
```

安装可由智能体完成，但它必须具备本机操作能力。辅助功能、蓝牙、自动化、屏幕录制及浏览器扩展的确认受系统或浏览器管理，需要用户参与。只发送一个裸链接不一定能让智能体判断出安装意图，建议附上“按仓库文档安装流体云”。

**链接只能安装已经推送到仓库的代码。** 本地未提交、未推送的功能和文档不会自动出现在其他电脑上。

## 源码快速安装

首次安装、目标目录不存在且开发工具已就绪时：

```bash
mkdir -p "$HOME/Developer"
git clone https://github.com/zhechuan358-hash/jsidsianfsaifjsa-jfaos-.git "$HOME/Developer/FlowCloud"
cd "$HOME/Developer/FlowCloud/FlowCloud"
bash OfficeConversion/prepare.command
BUILD_ONLY=1 bash build.command
bash "安装网页收藏.command"
```

安装前退出已运行的 FlowCloud。已有安装、系统依赖缺失及完整 Office 转换配置，请按[安装指南](docs/安装指南.md)处理。安装脚本会启动应用并注册 Chrome / Edge 本机通道；浏览器扩展仍需用户手动加载。

## 完整功能说明

流程说明最后人工核对：2026-12-15。格式、默认值和可选模块根据当前源码自动生成。操作流程与能力边界由修改代码的智能体同步维护；自动生成不代表功能已通过实机验证。

### 0. 当前源码范围（自动更新）

源码核对指纹：`5791c04eea3b`，用于核对参与文档生成的源码，不代替应用版本号。

| 可选能力 | 当前源码 |
| --- | --- |
| 自动下载暂存 | 未接入 |
| 结构化自动任务读取 | 未接入 |
| 图片 / 文件压缩 | 未接入 |
| 审美图片分组 | 未接入 |

每次向 `main` 推送相关源码或文档模板后，GitHub Actions 会更新本说明、安装指南和仓库首页。新增交互与新模块需更新模板及解析规则，见[自动更新说明](docs/自动更新说明.md)。

### 1. 产品定位与功能总览

流体云是 macOS 顶部的原生浮窗工具。平时保持紧凑状态，需要时展开；任务状态、消息和设备事件在固定位置呈现，进一步操作可直达应用、任务或文件。

重点是**真实任务进度和消息提醒**。客户端没有提供明确步骤或百分比时，流体云显示当前可确认的状态，不编造进度。

| 区域 | 主要用途 | 常用操作 |
| --- | --- | --- |
| 收起态 | 查看电量、提醒与进行中的任务 | 悬停或点击展开；点击任务来源图标 |
| 通知 | 查看消息、任务、设备及本机活动 | 按来源筛选、查看步骤、打开来源、移除记录 |
| 暂存 | 临时保留文件入口 | 拖入、拖出、打开、在 Finder 定位 |
| 收藏 | 保存网页链接、分享文案和纯文本 | 粘贴回车保存、点击打开、重新抓取 |
| 审美 | 收集图片灵感及来源 | 上传、拖入、预览、拖出 |
| 转换 | 文档 / 图片 / 音视频转换 | 选工具、加文件、选格式、执行、查看输出 |
| 工具与设置 | 截图、录屏、专注、主题 | 面板或菜单栏操作 |

应用需要 macOS 26.0 或以上。安装方式见[安装指南](docs/安装指南.md)。

### 2. 浮窗与基础交互

#### 2.1 打开与收起

- 指针停留在顶部触发区域约 **150 ms** 后展开，也可点击或按 **⌥⌘F**。
- 当前源码在浏览器前台禁用悬停，使用点击或快捷键打开。
- 指针离开浮窗后约 **240 ms** 收起；拖放、输入、调整尺寸或打开子浮窗等操作会保持当前交互。
- 手动收起后，需要先移出触发区域再移入，避免立即重新展开。
- Mission Control / 三指上滑总览期间禁用悬停并收起，退出后恢复。
- 快捷键打开后有约 3 秒时间将指针移入。

#### 2.2 尺寸、页签与外观

- 展开页默认宽度为 **472 pt**，不同页签切换时保持宽度。左右边缘可拖动调整，最小约 340 pt，最大受当前屏幕限制且不超过 720 pt。
- 顶部提供通知、暂存、收藏、审美、转换入口；可点击或拖动选择滑块切换。
- 面板可切换亮色 / 暗色；快速折返从当前画面继续。搜索、数量、清除及工具操作按各页实际入口使用。
- 菜单栏可显示 / 隐藏浮窗、展开 / 收起、截图、录屏、管理通知连接及退出。

### 3. 通知与消息提醒

#### 3.1 第三方应用通知

流体云通过 macOS 辅助功能接口读取**系统当前正在展示的小型通知横幅**，按应用标识或横幅标题匹配来源。微信、飞书等是示例，不是仅支持这些应用的白名单。

使用流程：

1. 打开“管理通知连接”，在系统设置中授权当前安装的 FlowCloud 辅助功能权限。
2. 在系统通知设置中允许来源应用发送通知，并启用横幅。
3. 新横幅到达后，流体云在顶部展示提醒，并把文字记录放入通知列表。
4. 点击消息打开来源应用；确认该应用进入前台后处理点击时已有的消息，新到消息继续保留。

打开失败时保留消息。进入应用表示用户已处理该提醒，不等于收到聊天服务的已读回执；流体云不会删除系统通知。

#### 3.2 队列、分组与历史

- 新消息在顶部展示约 3 秒。当前源码没有逐条消息排队机制，新提醒可能替换正在展示的提醒。
- 面板已经展开时，新消息进入列表，避免反复切换成收起态横幅。
- 按应用来源筛选，可逐项打开、移除或全部清除。记录保留在本次运行中。
- 网页收藏、截图、录屏、专注、任务结果和设备事件也可进入通知列表。审美图片同步不发通知、不抢当前页签。
- 没有新通知时保持默认收起状态；设备动画与消息按当前展示状态轮流呈现。

当前源码不保存通知历史，重启后不会恢复本次运行的提醒。

#### 3.3 接入限制

勿扰模式、来源应用关闭通知、未展示横幅、隐藏预览，或应用在前台不产生通知时，流体云不能补出未被系统提供的消息。它不读取第三方应用数据库，不获取聊天凭据，也不读取系统通知历史。

临时签名构建或安装路径变化可能使辅助功能授权失效，应核对正在运行的应用，而不只看设置中的同名开关。详细接入见[通知与任务接入说明](FlowCloud/通知接入说明.md)。

### 4. 任务进度与多任务

#### 4.1 当前任务读取

当前源码通过客户端公开的停止生成按钮等信号识别有限的运行状态，并支持脚本上报明确步骤和百分比。读取辅助功能控件时，先授权当前安装的 FlowCloud。

当前尚未接入结构化自动任务模块，不提供 Codex 本地会话列表、完整待办读取或自动任务历史。脚本上报的不同任务可以分别显示、查看步骤并打开指定目标，不用运行时间代替进度。

#### 4.2 多任务

多个脚本任务使用不同 ID 分别上报，可在通知页查看对应任务和步骤。当前源码不提供结构化自动任务的历史列表。

#### 4.3 脚本上报

从源码 `FlowCloud/` 目录执行，步骤序号从 1 开始，最多 12 步：

```bash
bash task --client trae --id 00000000-0000-0000-0000-000000000001 "页面调整" 1 "实现" "验证"
bash task --client trae --id 00000000-0000-0000-0000-000000000001 "页面调整" 2 "实现" "验证"
bash task --client trae --id 00000000-0000-0000-0000-000000000001 done
```

`--client` 支持 `trae`、`codex`、`chatgpt`。实际使用时，每个任务使用自己的 UUID，同一任务后续更新使用同一 ID。可使用 `clear` 移除本地上报。

原单任务及百分比通道仍可用：

```bash
bash task --open "$HOME/Movies" "视频制作" 1 "剪辑" "导出"
bash task --open "$HOME/Movies" "视频制作" 2 "剪辑" "导出"
bash task done
bash progress --open "$HOME/Documents" 40 "文档整理"
bash progress clear
```

`--open` 支持绝对文件路径、HTTPS 链接及 `codex://threads/<会话 UUID>`。这是上报协议，不会自动接入所有智能体或任意云端任务。

### 5. 文件暂存与下载收集

#### 5.1 手动暂存

从 Finder 把文件、图片或文件夹拖到顶部或暂存页，松手加入。最多保留 **8 个入口**，可滚动查看；拖出给其他应用、点击用默认应用打开，右键可在 Finder 定位或移除。

手动暂存在本次运行中保留文件引用，不复制实体文件。移除或清空仅移除入口，不删除原文件；移动或删除原文件后，入口可能失效。

拖入转换页会加入已选择工具的转换队列；拖入审美页的图片走图片收集。加入文件或网页收藏后，对应页面会短时保持，移出收起后恢复通知页。

#### 5.2 自动下载暂存

当前仓库尚未接入自动下载暂存模块，使用手动拖入。当前没有内置 AirDrop / 隔空投送入口。

### 6. 网页收藏

#### 6.1 手动保存与浏览

在收藏页粘贴网址、小红书分享文案或纯文本，按一次回车或点击添加保存；输入在成功后清空。剪贴板按钮只在点击时读取内容。链接和文本也可拖入。

最多 **200 项**，重启保留。网页后台抓取公开可访问的标题、摘要、作者及封面；失败或需要登录时保留原链接和分享文案，可重试。单次抓取上限约 2 MiB、20 秒。

点击网页条目直接打开原链接并收起面板；纯文本查看内容。右键可查看详情、复制、打开原内容、重新抓取或移除。“全部清除”只删除流体云本地收藏记录。

#### 6.2 浏览器扩展

Chrome / Edge 扩展提供：

- 点击扩展图标收集当前普通网页。
- 新增浏览器书签同步进“收藏”。只同步新操作，不读取既有书签或浏览历史。
- 小红书笔记收藏动作在页面确认成功后同步；取消收藏不会删除流体云已有留存。
- Pinterest / 花瓣图片详情页、可识别的单图保存操作及右键图片收集走“审美”。浏览器地址栏星标始终走“收藏”。

扩展通过本机通道写入，成功回执必须来自实际保存。图片已进入队列不等于图片原件已下载完成，应在审美页查看抓取状态。

Safari 当前通过手动粘贴或拖入使用。网站按钮适配受页面版本、登录状态和权限影响，不能承诺任意网站自有收藏按钮自动同步。

### 7. 审美图片与分组

#### 7.1 收集图片

审美独立保存图片、标题、作者和来源网址，与网页收藏分开管理。可上传或拖入本地图片，粘贴 / 输入图片直链、Pinterest / 花瓣详情链接，或使用浏览器右键图片收集。

- 最多 **120 张 / 项**，单张原文件不超过 **16 MiB**；尺寸需通过解码检查，最多约 1 亿像素，单边不超过 32768 像素。
- 本地导入验证后保留原始字节、尺寸及透明度，列表生成缩略图。
- 抓取失败保留来源，提供重试，不以占位图片当成成功。
- 点击图片查看更大预览，右键可打开来源。
- 自动同步不弹通知、不抢页签，抓取进度和失败信息在审美页查看。

#### 7.2 图片分组

当前源码尚未接入图片分组，图片在审美页统一管理。

#### 7.3 导出与删除

图片可拖出到支持文件或图片拖放的应用，提供文件 URL 和图片数据。独立拖出副本在原收藏删除后仍可被接收，过期副本七天后清理。

网页收藏与审美图片分别管理。

删除审美项会删除审美专属目录中的副本及其记录，不删除外部原始图片。清空审美会取消抓取并删除所有审美图片记录与副本；**顶部清空按整个审美库执行**。

### 8. 文件转换

#### 8.1 操作流程

1. 进入转换页。
2. 选择或拖入文件，每个文件单独选择支持的输出格式。
3. 必要时选择输出目录，默认是 `~/Downloads/FlowCloud转换`。
4. 点击开始，任务逐个排队执行，显示排队、处理中和校验状态。
5. 完成后打开输出；失败查看原因；运行中可取消。

最多保留 **20 个任务**，单个文件上限 **2,000,000,000 字节**。
#### 8.2 当前支持的转换方向

| 输入扩展名 | 可选输出 |
| --- | --- |
| PNG、JPG、JPEG、TIF、TIFF、BMP、GIF、HEIC、HEIF、WEBP | PNG、JPG、TIFF、BMP、PDF |
| PDF | DOCX、XLSX、PNG、JPG |
| MOV、MP4、M4V | MOV、MP4 |
| WAV、CAF、AIF、AIFF、MP3、M4A | WAV、CAF、M4A |
| TXT | RTF、HTML、DOCX |
| HTML、HTM | TXT |
| DOCX | PDF、XLSX、TXT |
| DOC、ODT、RTF | PDF、DOCX、XLSX、TXT |
| XLSX、XLS、ODS | PDF、DOCX |

图片以系统能完整解码为前提，输出使用 8 位 sRGB；音频 M4A 为 AAC 有损编码，视频只换封装。Office 输出的内容与排版限制见下节。

这不是所有文件格式两两互转。同格式、特定编码或复杂输入能否执行，以工具中实际可选项和校验结果为准。

#### 8.3 校验与内容边界

- 转换在本机完成。输出先写入临时目录，校验通过后发布到用户目录；失败或取消清理本次临时及部分输出，保留原件。
- PDF → Word 尽量重建可编辑文字、表格和图片，复杂排版、阅读顺序和分页需要复核。
- PDF → Excel 只提取真实表格，保留来源页码并核对可识别单元格；正文不进入工作表，PDF 中公式仅保留可见文字。
- Excel → Word 使用可见工作表的计算值，不保留图表、条件格式及隐藏工作表。
- Excel → PDF 沿用打印区域与打印设置，不强行加入打印区域之外的内容。
- PDF 和静态图片最多 100 页 / 帧；转换单页图片最多 4000 万像素。PDF 转图片约 144 dpi。
- JPEG / AAC 有损；JPEG / BMP 透明区域填白。
- 扫描或纯图片 PDF、不可提取字体、部分批注 / 表单、未接受修订、外部链接、公式错误、动画 GIF、高位深或不兼容媒体可被拒绝。当前没有通用 OCR 或自动修复这些内容的能力。

严格校验是减少不完整交付，不等于保证所有复杂文件都能转换成功或完全保留格式。Office 排版、规范化和导出需要 LibreOffice，见安装指南。

#### 8.4 清除任务

清除转换列表会取消运行任务并移除记录，保留原文件和已经发布的输出。当前尚未接入图片 / 文件压缩模块。

### 9. 蓝牙、电源与本机活动

#### 9.1 蓝牙设备

- 后台约每两秒读取系统公开的已配对蓝牙设备连接状态。启动时已连接设备作为基线，不重复提醒。
- 后续连接或断开展示独立的约 3 秒动画，并留下状态记录。
- 电量约每 30 秒独立读取，按设备地址匹配。系统公开时可显示设备、左右耳和盒电量；未公开则显示“电量未提供”。
- 通知页可查看设备状态，点击设备入口打开蓝牙设置。
- 菜单栏“预览蓝牙连接 / 断开动效”是明确标记的模拟预览，不证明设备真实连接。

不主动扫描、配对或连接设备。纯 BLE 或连续互通设备只有被当前系统接口提供为已连接设备时才会展示。

#### 9.2 音乐、会议与专注

- Apple Music / Spotify：读取运行中的播放器真实曲名、作者、播放 / 暂停、位置与时长，约每两秒更新。用户点击连接后请求自动化权限，不自动启动播放器；当前主要是状态展示。
- 飞书 / Lark、Zoom、Teams、腾讯会议、FaceTime：从辅助功能控件识别明确的离开 / 挂断入口后才展示会议状态，麦克风和摄像头仅显示能确认的状态。应用运行不等于正在会议。
- 专注：在工具与设置中启动 25 分钟专注，可暂停、继续或结束，展示剩余时间。退出应用不保证计时恢复。

#### 9.3 截图、录屏与电脑参数

| 功能 | 入口及结果 |
| --- | --- |
| 选区截图 | ⌥⌘S，或面板 / 菜单栏；复制到剪贴板，通知可预览或再次复制 |
| 选区录屏 | ⌥⌘R，或面板 / 菜单栏；交由系统界面操作，输出到 `~/Movies` |

捕获时隐藏浮窗，首次使用可能需要屏幕录制权限。快捷键占用时使用面板或菜单栏。截图临时 PNG 会清理，较早预览可能因内存限制移除；清空通知不会清空系统剪贴板。

### 10. 数据保存与删除影响

| 数据 | 位置 / 保存方式 | 删除或清除影响 |
| --- | --- | --- |
| 网页收藏 | `~/Library/Application Support/FlowCloud/favorites.json` | 删除本地记录，不删除浏览器书签或网站收藏 |
| 审美图片与来源 | `~/Library/Application Support/FlowCloud/Aesthetics/` | 删除该目录内对应图片副本和记录，外部原件保留 |
| 转换结果 | `~/Downloads/FlowCloud转换` 或用户选择的目录 | 清除任务记录保留已发布文件 |
| 录屏 | `~/Movies/FlowCloud-<时间戳>.mov` | 清除提醒保留视频 |
| 主题及连接选择 | macOS 用户偏好 | 更新同标识应用时通常保留 |

文件转换、通知与任务读取在本机执行，不依赖项目自建服务。网页元信息和图片抓取需要访问来源网站；安装依赖需要联网。没有内置跨设备账号同步或云端通知补发。

### 11. 验证范围与维护

本文完成的是当前源码与文档核对，不把既有隔离测试记录视为本轮完整验证。真实通知、网站按钮、跨应用拖放、音乐、会议、硬件电量、Mission Control 和跨重启行为仍须在目标电脑、当前安装版本及对应权限下验证。

以后修改功能、入口、默认值、支持格式、权限或存储规则时，更新 `docs/templates/功能说明.md.in` 及必要的解析规则，再运行 `/usr/bin/python3 scripts/sync_docs.py`。生成的本说明和首页由脚本维护，直接修改会在下一次同步时被覆盖。文档维护对应关系见[AGENTS.md](AGENTS.md)；安装验收与可选测试见[安装指南](docs/安装指南.md)。

<details>
<summary>完整安装、更新与卸载指南（点击展开）</summary>

流程说明最后人工核对：2026-12-15。系统要求、固定依赖和可用测试入口根据当前源码自动生成。命令依据 `FlowCloud/build.command`、依赖准备脚本及安装脚本。功能说明见[功能说明](docs/功能说明.md)。

### 1. 能否只发仓库链接安装

**可以让具备本机操作能力的智能体按仓库文档完成安装。** 智能体需要能访问仓库、操作你的 Mac 终端、安装依赖并启动应用。只有聊天能力或运行在无法访问本机的云端环境中的智能体，无法直接把应用安装到你的电脑。

建议发送：

```text
请按照这个仓库的 README.md、AGENTS.md 和 docs/安装指南.md，
把流体云安装到我的 Mac，并验证实际运行的是此次安装的版本：
https://github.com/zhechuan358-hash/jsidsianfsaifjsa-jfaos-

已有应用和用户数据请保留；需要系统授权或手动启用扩展时带我完成。
最后报告实际安装提交、应用路径、验证结果和未完成项。
```

仓库为私有时，接收方还需有仓库读取权限。链接安装只获取远端已推送代码；你在本地新增但尚未推送的源码和说明不包含在内。功能文档由 GitHub Actions 自动同步，见[自动更新说明](docs/自动更新说明.md)。应用更新仍按第 8 节执行。

### 2. 系统与依赖要求

| 项目 | 要求 | 用途 |
| --- | --- | --- |
| macOS | 26.0 或以上 | 原生 UI 与应用最低系统版本 |
| Xcode Command Line Tools | 包含支持 macOS 26.0 的 SDK、Swift 编译器和系统 Python | 源码构建及转换运行 |
| `/usr/bin/python3` | 当前依赖脚本使用此路径 | 安装解析库、运行文档引擎 |
| Git | 可读取目标仓库 | 获取和更新源码 |
| 网络 | 可访问 GitHub、Python 包镜像，图片功能可访问来源网站 | 下载源码 / 依赖和网页内容 |
| LibreOffice | `/Applications/LibreOffice.app` 或 `~/Applications/LibreOffice.app` | Office 文档排版、规范化、公式计算和 PDF 导出 |
| Chrome / Edge | 选装 | 浏览器扩展与本机收藏通道 |

不需要 npm、Node 或项目服务端。源码在目标机器上编译，产生当前架构的应用；当前核对环境是 Apple Silicon，不把它描述成已经验证的通用二进制安装包。

**基础安装与完整 Office 能力分开验收。** 没装 LibreOffice 时应用仍可构建，但相关文档转换不能全部可用。当前安装脚本不会自动安装 LibreOffice。

### 3. 安装前检查

在终端执行：

```bash
sw_vers -productVersion
uname -m
xcode-select -p
xcrun --sdk macosx --show-sdk-version
xcrun swiftc --version
/usr/bin/python3 --version
/usr/bin/python3 -m pip --version
git --version
```

系统版本与 SDK 应符合要求。如果没有 Command Line Tools：

```bash
xcode-select --install
```

完成系统安装窗口后重新检查。完整 Xcode 同样可用，但必须选择正确的开发工具目录。需要系统管理员密码或交互安装时由用户完成。

Python 依赖会安装到用户目录，不需要修改系统 Python。当前脚本写死 `/usr/bin/python3`，不要用另一套 Python 安装依赖后就认定运行环境已满足。

### 4. 从 GitHub 源码安装

#### 4.1 获取源码

首次安装、`~/Developer/FlowCloud` 尚不存在时：

```bash
mkdir -p "$HOME/Developer"
git clone https://github.com/zhechuan358-hash/jsidsianfsaifjsa-jfaos-.git "$HOME/Developer/FlowCloud"
cd "$HOME/Developer/FlowCloud"
git branch --show-current
git rev-parse HEAD
git status --short
```

当前仓库默认分支为 `main`，安装记录以实际拉取结果为准。已有目录时先确认它是什么项目、远端是否正确及是否有本地改动，按更新步骤处理，不重复克隆覆盖。

#### 4.2 安装转换组件

```bash
cd "$HOME/Developer/FlowCloud/FlowCloud"
bash OfficeConversion/prepare.command
```

脚本使用清华 PyPI 镜像，固定依赖为：

```text
pdf2docx==0.5.8
openpyxl==3.1.5
PyMuPDF==1.24.14
```

相关传递依赖由 pip 解析。安装目录是 `~/Library/Application Support/FlowCloud/ConversionPython`，脚本在临时目录准备并导入检查，通过后才替换该依赖目录。

若镜像网络失败或当前系统 Python 不兼容，保留完整错误，先确认原因。未经核对不要把版本改成最新或混用另一套 Python。

#### 4.3 配置 LibreOffice

需要 Office 互转时，从[LibreOffice 官方下载页](https://www.libreoffice.org/download/download-libreoffice/)获取匹配本机架构的 macOS 安装包，把应用放到下面任一目录：

```text
/Applications/LibreOffice.app
~/Applications/LibreOffice.app
```

如本机已使用 Homebrew，可选择：

```bash
brew install --cask libreoffice
```

检查实际引擎：

```bash
if [ -x "$HOME/Applications/LibreOffice.app/Contents/MacOS/soffice" ]; then
  "$HOME/Applications/LibreOffice.app/Contents/MacOS/soffice" --version
elif [ -x "/Applications/LibreOffice.app/Contents/MacOS/soffice" ]; then
  /Applications/LibreOffice.app/Contents/MacOS/soffice --version
else
  echo "LibreOffice 尚未安装到标准目录"
fi
```

应用名称和路径必须匹配实际引擎检查；仅把下载的 DMG 放在电脑里不等于安装完成。系统要求首次打开确认时，按系统流程完成。

#### 4.4 构建应用

```bash
cd "$HOME/Developer/FlowCloud/FlowCloud"
BUILD_ONLY=1 bash build.command
```

构建会编译主程序和浏览器本机程序，打包 Python 组件，使用本地临时签名并验证签名，输出：

```text
FlowCloud/Release/FlowCloud.app
```

`BUILD_ONLY=1` 仅构建。直接 `bash build.command` 会在成功后尝试启动构建产物。`Release/` 被 Git 忽略，因此克隆源码后通常需要自行构建，不能把旧截图或 ZIP 名称当成可用安装包。

#### 4.5 安装到固定用户目录

先从菜单栏退出正在运行的 FlowCloud。安装脚本检测到旧进程会停止，避免混用版本。已有安装需先按第 8 节备份和完整替换。

```bash
cd "$HOME/Developer/FlowCloud/FlowCloud"
bash "安装网页收藏.command"
```

此脚本同时负责主应用安装：

1. 检查包含浏览器本机程序的完整应用包。
2. 安装到 `~/Applications/FlowCloud.app`。
3. 复制扩展到 `~/Library/Application Support/FlowCloud/BrowserExtension`。
4. 注册 Chrome / Edge 本机通道。
5. 打开扩展目录并启动应用。

应用标识为 `local.flowcloud`。以后固定使用同一安装路径，减少版本及授权混淆。

### 5. 首次启动与权限

本地源码构建使用临时签名，没有在此流程中完成 Apple 公证。如果系统阻止首次打开，在 Finder 和“系统设置 → 隐私与安全性”中按 macOS 提供的打开确认流程处理。不要关闭 Gatekeeper 或批量移除安全属性。

| 权限 / 设置 | 需要的功能 | 用户操作 |
| --- | --- | --- |
| 辅助功能 | 第三方系统横幅、TRAE 控件和会议状态等 | 在“隐私与安全性 → 辅助功能”启用当前安装的 FlowCloud |
| 蓝牙 | 已配对设备连接状态 | 按系统提示允许，在隐私设置中核对 |
| 自动化 | Apple Music / Spotify 状态 | 点击音乐连接入口后按提示允许 |
| 屏幕与系统音频录制 / 屏幕录制 | 截图和录屏 | 按当前系统提示授权对应应用并在需要时重启 |
| 桌面、下载等目录访问 | 自动下载暂存与文件读写 | 系统请求时允许需要的目录 |
| 来源应用通知横幅 | 微信、飞书等通知 | 允许通知、启用横幅，并检查勿扰及预览设置 |

普通文件操作、手动收藏或本地 Codex 索引读取不以辅助功能授权为统一前提。只按实际使用功能配置权限，不要求全部权限都开启才能运行。

系统 Touch ID、密码及授权确认由用户完成。智能体可定位设置页和检查状态，不能代替这些确认。

### 6. 启用 Chrome / Edge 扩展

本机通道注册完成不等于扩展已经启用。用户需要：

1. Chrome 打开 `chrome://extensions`；Edge 打开 `edge://extensions`。
2. 开启开发者模式。
3. 点击“加载已解压的扩展程序”。
4. 选择 `~/Library/Application Support/FlowCloud/BrowserExtension`。
5. 刷新之前已经打开的网页，必要时固定扩展图标。

当前扩展固定标识为 `pieioakfdegcfjchliobnckgjbemahji`，本机通道名是 `local.flowcloud.favorites`。注册文件：

```text
~/Library/Application Support/Google/Chrome/NativeMessagingHosts/local.flowcloud.favorites.json
~/Library/Application Support/Microsoft Edge/NativeMessagingHosts/local.flowcloud.favorites.json
```

通道文件中的 `path` 应指向：

```text
~/Applications/FlowCloud.app/Contents/Resources/FlowCloudBrowserHost
```

在普通网页点击扩展图标，确认内容实际出现在流体云“收藏”。右键网页图片收集后到“审美”确认图片下载结果。小红书、Pinterest、花瓣的站内按钮需用已登录的当前页面分别验证，不把普通网页保存成功当成所有站点均已连通。

扩展更新后在扩展管理页重新加载，并刷新相关网页。Safari 暂无这套扩展安装流程，使用手动粘贴和拖入。

### 7. 安装验收

#### 7.1 应用与版本

```bash
cd "$HOME/Developer/FlowCloud"
git branch --show-current
git rev-parse HEAD
codesign --verify --deep --strict "$HOME/Applications/FlowCloud.app"
/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$HOME/Applications/FlowCloud.app/Contents/Info.plist"
pgrep -x FlowCloud
ps -ax -o pid=,command= | grep '[F]lowCloud.app/Contents/MacOS/FlowCloud'
```

签名检查成功通常不输出内容；应用标识应为 `local.flowcloud`。核对进程命令是否来自用户应用目录。程序是顶部浮窗及菜单栏应用，不一定出现在 Dock。

#### 7.2 基础功能清单

- 顶部浮窗可展开，五个分类可切换；主题和尺寸操作正常。
- 拖入测试文件可暂存，移除入口后原文件仍在。
- 粘贴普通网页，一次回车保存，点击能打开原网址。
- 上传本地图片可预览。
- 用一份副本做 PNG / 文本转换，确认输出实际生成，原件保留。
- 需要 Office 时单独验证 DOCX → PDF，确认 LibreOffice 链路可用。

第三方通知、真实任务步骤、蓝牙电量、音乐、会议、截图 / 录屏、网站按钮和跨应用拖放按功能逐项验收。没有授权或没有真实输入时标为未验证。

#### 7.3 可选开发检查

以下命令从 `FlowCloud/` 执行，按涉及功能选择，不是要求普通用户每次安装全部运行：

```bash
bash Tests/check-conversion.command
bash Tests/check-office-engine.command
bash Tests/check-notifications.command
bash Tests/check-favorites.command
```

这些检查主要使用隔离样例；部分需已构建应用、Python 库或 LibreOffice。浏览器脚本检查另需 Node，但 **Node 不是主应用安装依赖**：

```bash
node Tests/check-browser-extension.js
```

测试通过不代替目标电脑上的系统授权、真实通知、硬件和网站端到端验证。

### 8. 更新与回退

#### 8.1 获取更新

先确认工作区干净、远端正确及当前分支符合预期：

```bash
cd "$HOME/Developer/FlowCloud"
git status --short
git remote -v
git branch --show-current
```

有本地修改时先保留并处理，不执行覆盖性操作。工作区干净、当前分支就是需要更新的分支时：

```bash
git pull --ff-only
cd FlowCloud
bash OfficeConversion/prepare.command
BUILD_ONLY=1 bash build.command
```

`--ff-only` 失败时说明存在分叉等情况，应先明确原因，不使用强制重置。

#### 8.2 完整替换安装

构建成功后，从菜单栏退出旧版。应用更新会停止当前专注计时和本次运行的预览，运行中的转换应先完成或取消。

确认没有旧进程：

```bash
pgrep -x FlowCloud
```

无进程时该命令返回非零，不是安装错误。再备份旧应用：

```bash
mkdir -p "$HOME/Applications/FlowCloud-backups"
if [ -d "$HOME/Applications/FlowCloud.app" ]; then
  mv "$HOME/Applications/FlowCloud.app" \
    "$HOME/Applications/FlowCloud-backups/FlowCloud-$(date +%Y%m%d-%H%M%S).app"
fi
```

然后从源码 `FlowCloud/` 目录运行：

```bash
bash "安装网页收藏.command"
```

先移动旧应用可确保新包完整替换，避免把新文件合并进旧应用后遗留资源。安装脚本自身不负责删除旧包。用户数据目录、下载暂存实体目录和转换输出保持保留。

更新后重新加载扩展、刷新网页，并核对当前应用的辅助功能授权和实际运行路径。

#### 8.3 回退

退出新版，把新版应用移到另一个备份位置，再把选定旧版复制回 `~/Applications/FlowCloud.app`，验证签名后启动。运行旧版本机程序的 `--register` 可恢复该安装路径的 Chrome / Edge 通道。

应用包回退不等于数据格式回退。先备份 `~/Library/Application Support/FlowCloud`，不要让不兼容旧版直接覆盖新格式数据；不能确认兼容时停在保留备份的状态。

### 9. 常见问题

| 现象 | 检查与处理 |
| --- | --- |
| `请先运行：bash OfficeConversion/prepare.command` | 先用脚本准备依赖，确认用户目录中有 `pdf2docx`，再构建 |
| 找不到 SDK / Swift 或 macOS API 编译失败 | 检查系统、SDK 和实际选中的 Command Line Tools 是否支持 macOS 26.0 |
| Python 模块或二进制导入失败 | 检查 `/usr/bin/python3` 版本和架构，保留首次完整错误；依赖必须与运行解释器一致 |
| 安装提示退出流体云 | 从菜单栏退出旧进程，再重试；不要同时运行源码产物和用户应用目录版本 |
| 未找到新版应用 | 先成功构建完整 `Release/FlowCloud.app`，或完整解压已提供的安装包 |
| 已授权仍显示待授权 | 核对进程路径、当前构建签名以及辅助功能中登记的应用，必要时移除旧条目重新添加当前安装 |
| 没有微信 / 飞书提醒 | 确认当前应用授权有效、来源应用开启系统横幅；勿扰、隐藏预览和前台不发横幅都可能影响 |
| 任务没有步骤或百分比 | 客户端可能未公开明确计划；检查控件或结构化记录，不能用耗时代替进度 |
| Office 转换提示缺少引擎 | 检查 LibreOffice 是否位于标准目录，及其 `soffice` 是否能运行 |
| 扩展图标显示 `!` 或本机通道不可用 | 检查扩展启用与标识、通道 JSON 的真实路径、主应用状态；重新注册后重载扩展 |
| 扩展更新后网站按钮没反应 | 重载扩展并刷新网页，确认登录及网站当前结构；可先用右键图片收集验证 |
| 截图 / 录屏失败或快捷键无效 | 检查系统权限、是否取消选区及快捷键占用，改用面板或菜单栏验证 |

若确认只有 FlowCloud 的辅助功能记录过期，接入说明提供了针对 `local.flowcloud` 的权限记录重置方法。它会撤销该应用已有授权，必须先告知用户并在需要时由用户重新授权，不作为默认安装步骤，更不批量重置其他应用。

### 10. 卸载与数据保留

1. 从菜单栏退出 FlowCloud。
2. 在 Chrome / Edge 中移除“流体云收藏”扩展。
3. 在 Finder 中将 `~/Applications/FlowCloud.app` 移到废纸篓。
4. 如需清理本机通道，只移除第 6 节列出的两份 `local.flowcloud.favorites.json`，不删除整个浏览器目录。

默认保留用户数据和输出。用户明确要求彻底清理时，再检查并处理：

```text
~/Library/Application Support/FlowCloud/
~/Library/Preferences/local.flowcloud.plist
~/Downloads/FlowCloud转换/
~/Applications/FlowCloud-backups/
```

这些位置可能包含收藏、原始图片副本、已复制下载和转换成果，清理前应由用户确认或备份。录屏及用户另选目录的输出不随应用卸载自动删除。

### 11. 文档随改动维护

构建脚本、依赖版本、最低系统、应用路径、权限、本机通道或存储方式有变化时，智能体应在同一次源码改动中更新 `docs/templates/安装指南.md.in`，并核对首页模板 `docs/templates/README.md.in` 的快速安装。固定依赖、系统要求和可用测试入口会从源码自动读取。

功能增删与交互变化同步维护[功能说明](docs/功能说明.md)，具体职责见[AGENTS.md](AGENTS.md)。本指南、功能说明和 GitHub 首页由 `/usr/bin/python3 scripts/sync_docs.py` 生成；`main` 上的 GitHub Actions 会自动提交有变化的生成结果。具体触发条件、边界和故障处理见[自动更新说明](docs/自动更新说明.md)。

</details>
