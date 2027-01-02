# 喵载（MiaoLoad，仓库名 bili-helper）

B站 视频下载、听歌和学习工具，有安卓版和 Windows 测试版。能批量下视频、音频、封面、字幕和弹幕，不登录也能用；还有歌单、专注模式、网课笔记和 AI 助手。

支持安卓 7.0+；华为 / 鸿蒙 4 及以下可直接安装，鸿蒙 5+ 需通过「卓易通」。

## 下载安装

到 [Releases](../../releases) 下载最新的 `bili-helper-vX.Y.Z.apk`。各版本签名相同，可以直接覆盖安装。

**电脑版（测试，v1.2.0 起）**：Windows 10 / 11（64 位）。有安装包和压缩包两种，存档通用。安装包：Releases 里的 `miaozai-vX.Y.Z-setup.exe`，或 Actions 里的 `miaozai-setup-…`，只装给自己用，不要管理员权限；没买签名证书，Windows 第一次会拦一下，点「更多信息」→「仍要运行」。压缩包：Releases 里的 `bili-helper-vX.Y.Z-windows-x64.zip`，或 Actions 里的 `bili-helper-windows-…`，解压后双击 `bili_helper.exe`。不登录也能用；不支持 Windows 7 / 8（Flutter 3.20 起不再支持）。

**iPhone / iPad 版（测试）**：iOS 15 以上。没有苹果的付费开发者账号，所以给的是没签名的 ipa，要在电脑上用自己的 Apple ID 签了才能装。还没在真机上试过。

1. 在 Actions 的「编译 iPhone 版」里下载 `miaozai-ios-….ipa`
2. 电脑上装 [Sideloadly](https://sideloadly.io)。Windows 还要装苹果官网下载的 iTunes 和 iCloud（微软商店里的那种不行，装过的先卸掉）
3. 数据线连上手机，点「信任」，把 ipa 拖进 Sideloadly，填 Apple ID，点 Start
4. 手机上：设置 → 通用 → VPN 与设备管理，信任自己的 Apple ID；iOS 16 以上还要到 设置 → 隐私与安全性 → 开发者模式 打开，手机会重启一次

免费的 Apple ID 签一次管 7 天，到期点不开了就用同一个 Apple ID 再签一次，装在原来的上面，东西都还在；别先删掉喵载，一删下载和设置就都没了。同时最多装 3 个这样签的 App。

和安卓版不一样的地方：没有悬浮窗和画中画，没有自动点赞投币、批量 @，切到后台大约半分钟后下载会停（回来接着下）。别的 App 可以用 `miaozai://open?url=链接` 把链接交给喵载，「快捷指令」里能用。

## 使用说明

App 里也有：设置 → 帮助，能看新手教程、使用说明和更新内容。

### 第一次用

1. 打开喵载，点「登录 B站」，手机上点「去 B站 App 确认」，跳过去点一下确认就好，建议用小号。也能用短信验证码、密码或扫码登录
2. 不想登录就点「先不登录，随便看看」，搜索和下载都能用
3. 在主页输入框里打关键词，或者粘贴 B站 链接、BV 号
4. 点一下视频就能在线看；想留着，在播放页点「下载」，挑好要什么、什么清晰度，点「开始下载」。一次要好几个，就勾封面右上角的小框，再点「下载」
5. 下好的在侧栏「已下载」里

在 B站 App 里点分享，选「喵载下载 / @」，可以直接带着视频过来（手机版）。

### 想做什么，去哪里

| 想做的事 | 在哪里 |
|:--|:--|
| 一次下好几种清晰度 | 下载面板里长按清晰度 |
| 只下视频里的一段 | 长按视频 →「只下载其中一段」 |
| 只下合集里的几集 | 长按视频 →「选集」 |
| 只听声音 | 播放页点「只听声音」，或者长按视频 →「只听声音」 |
| 建歌单、睡前定时停 | 侧栏 →「听歌区」 |
| 听手机 / 电脑里本来就有的歌 | 听歌区 →「扫描本地歌」，能按文件夹一键建歌单，也能导入 m3u / m3u8 / pls。只读，不动你的文件 |
| 专注、打卡、背单词、网课笔记 | 侧栏 →「学习」 |
| 用 AI 助手 | 设置 → AI 助手 → AI 模型，填自己的服务地址和 Key |
| 让 AI 把回答念出来 | 设置 → AI 助手 → 语音朗读，填一个文字转语音的模型（不用实时语音模型），再点回答下面的小喇叭。手机上不填就用自带的朗读，电脑要先填 |
| 自动点赞、投币（手机版，默认关） | 侧栏「UP 主」选人，再到 设置 → 自动化 打开 |
| 换下载位置 | 设置 → 下载 → 下载目录 |
| 换设备 | 设置 → 订阅与工具 → 备份与恢复（不含登录信息、AI 和语音朗读的 Key、歌单） |

### 文件存在哪

| 类型 | 手机 | 电脑（系统「下载」文件夹里） |
|:--|:--|:--|
| 视频 | `Movies/B站小助手` | `B站小助手/视频` |
| 音频 | `Music/B站小助手` | `B站小助手/音乐` |
| 封面 | `Pictures/B站小助手/封面` | `B站小助手/封面` |
| 头像 | `Pictures/B站小助手/头像` | `B站小助手/头像` |
| 字幕 | `Documents/B站小助手/字幕` | `B站小助手/字幕` |
| 弹幕 | `Documents/B站小助手/弹幕` | `B站小助手/弹幕` |

### 常见问题

- **下不了 4K、1080P60**：这些一般要大会员，拿不到时会自动换成能拿到的最高清晰度
- **锁屏以后变慢或停了**：设置 → 后台与通知，关掉电池优化；小米、华为还要在系统里允许喵载自启动
- **下载中断了**：到任务页点「继续」，会接着下
- **重装以后「已下载」是空的**：文件还在的话，进「已下载」点「从下载目录找回记录」

## 版本

| 版本 | 主要内容 |
|:--|:--|
| v1.7.2 | 新手教程、App 里的使用说明、更新后的公告（设置 → 帮助） |
| v1.7.1 | 安卓 9 及以下（比如小米 6）的通知栏播放卡片有进度条和按钮；侧栏加「听歌」；播放卡片样式能选 |
| v1.7.0 | 学习搭子：看网课边看边测、错题第二天推给你复习；复习音频能用手机自带朗读、能穿插进歌单；按月考分数和弱项排每周网课，首页看进度（同时带上没单独发版的 v1.5：专注模式、网课笔记、单词卡、高考打卡、AI 帮你学；v1.6：锁屏播放修好、清晰度标大小、AI 管歌单） |
| v1.3.0 | 新图标；AI 全局记忆、发图片、抽帧「看」视频、读整个评论区、多模型和思考强度切换、流式输出、后台继续跑；首页灵感用你的真实推荐；评论区页；互动视频记分支、局域网同步和接着看、每天用量统计；关键词订阅、按 UP 设规则、切换账号、批量改名和转 MP3、明天预告、按 UP 分组；只读模式、不感兴趣、稍后再看、下载统计和导出表格；电脑版托盘图标（关窗口缩到托盘）、窗口随意缩放；安装包补上 v1 签名（QQ 闪传能装了） |
| 原 v1.4（已并入 v1.2.0） | Windows 电脑版测试（10 / 11）：Claude 电脑端那样的常驻侧栏；不登录也能逛、搜、下载；自带 ffmpeg 合并 / 转 MP3；小窗置顶播放；登录信息用 Windows 数据保护加密。电脑版不带自动 / 批量点赞投币、私信、批量 @ |
| 原 v1.3（已并入 v1.2.0） | 番剧 / 影视下载（只下账号能看的集）；DLNA 投屏；小窗播放；听音频时滚动歌词、可导入 LRC；双语字幕（可 AI 翻译）；AI 视频总结；定时关闭；设置备份与恢复（可 WebDAV） |
| v1.2.0 | 转 MP3 有进度条、预计剩余时间，长音频分段并行转、可选直接存 M4A；下载前在线预览、App 内看视频听音频（后台继续放）；分享卡片；发现页筛选；已购课程下载；插件权限（每次问 / 只读 / 禁用）；开发者选项；自定义字体 |
| v1.1.0 | 合集（原 v1.1.0 – v1.6.0）：Dsh 插件库、弹幕下载 + MKV 封装 + 自动重试、主题风格、订阅 UP 自动下、Toy 广场、设置中心 |
| v1.0.0 | AI 助手正式版：对话操控 App（私信、@、读改全部设置、我的数据、队列等 24 个工具）、自动压缩上下文、MCP 插件 + 国内插件市场；AI 模式保留概览入口；字体换成开源 Noto Serif + 思源宋体 |
| v0.9.0 | AI 对话模式（OpenAI 兼容 / Azure / Anthropic 手机直连，14 个工具 + 确认卡）、动态原图一键下载 |
| v0.8.0 | Claude 手机端排布（顶栏 + 左侧抽屉 + 底部输入框）、暖色配色 |
| v0.7.1 | 修复"投币 / 点赞"列表为空；转场减负 + 等动画走完再加载（老机器不卡）；按钮 / 底栏改透明水感，点击荡开水波纹、按下果冻回弹；去掉实时模糊省 GPU |
| v0.7.0 | 动画（展开式翻页转场、可拖动扇形票卡、头部随卡变色、数字滚动）、我的主页（历史 / 投币 / 点赞 / 收藏夹 / 合集 / 投稿，多选一键下载）、字幕下载（TXT / MD / SRT）、Hi-Res 附带 AAC 兼容音轨 |
| v0.6.0 | 换皮：赭石票根风格（扇形票卡 / 经验刻度尺 / 磨砂胶囊底栏），发现页和 UP 投稿改成双列大封面卡片（排版参考 PiliPlus） |
| v0.5.1 | 选集：合集里单挑几个视频、多 P 视频单挑几个分P 下载 / 点赞 / 投币 / @（长按视频，或分享页点「选集」） |
| v0.5.0 | 从 B站 App 分享直达、后台下载（前台服务 + 通知）、多连接分段下载 + 测速选线路、断点续传 / 暂停、按手机解码能力自动换编码、登录信息 Keystore 加密、日志打码、离线测试 |
| v0.4.0 | 下载文件点开 / 分享 / 删除、「已下载」页、@ 名单（人数不限、三种发法）、界面放宽、华为与低版本兼容 |
| v0.3.0 | DASH 高清（1080P60/4K/杜比）、MP3/封面/头像、自定义目录与并发、发现页、@ 关注的人、定时巡检 |
| v0.2.0 | 底部三栏 UI、一键全部点赞/投币、视频多选下载、任务队列 |
| v0.1.2 | 投币上限自定义、每日任务、等级统计 |
| v0.1.1 | 修复多 UP 只处理 1 个 |
| v0.1.0 | 初版 |

每版详细说明见 `docs/releases/`。

## 编译

仓库只放 Dart 源码（`lib/`、`test/`、`pubspec.yaml`）和原生补丁（`android_src/`）。`android/` 目录由 GitHub Actions 里的 `flutter create` 生成，再由 workflow 内嵌脚本补权限、minSdk 24、compileSdk 37，并去掉 x86 原生库；`android_src/patch.py` 负责接入：

| 文件 | 作用 |
|:--|:--|
| `MainActivity.kt` | 文件打开 / 分享 / 删除、接收分享、电池优化、通道方法 |
| `DownloadService.kt` | 下载时的前台服务（常驻通知 + 唤醒锁 + Wi-Fi 锁） |
| `LocalMusic.kt` | 从系统媒体库读手机里的歌（只读） |
| `SecureStore.kt` | Android Keystore AES-256-GCM 加解密（登录 Cookie） |
| `MediaCaps.kt` | 查询本机 AVC / HEVC / AV1 解码能力 |

iPhone 版一样：`ios/` 由 `flutter create` 生成，`ios_src/patch.py` 接入 Swift 代码、权限说明、图标，`ios_src/pack.py` 检查并打包（`.github/workflows/ios.yml`，推送 `pingguo` 分支时跑，不用密钥）。同时会在三台模拟器里把 App 走一遍并截图，见 `integration_test_ios/`。

编译前会先跑 `flutter test test/`（纯离线：wbi 签名向量、日志打码、分享解析、加密 Cookie 迁移、本地假 CDN 上的多连接 / 续传 / 回退），测试不过不出包。

- 推送到 `main`：编译 APK，产物作为 Actions artifact 保留 7 天
- 推送 `v*` 标签：编译后自动创建 Release，并把 APK 作为附件长期保留
- 只改 `docs/`、`tools/`、`README.md` 时不触发编译

发新版本的流程：

```bash
# 1. 改 pubspec.yaml 和 lib/version.dart 的版本号，改 lib/whats_new.dart 的公告，
#    写 docs/releases/vX.Y.Z.md，提交推送 main
# 2. 打标签并推送（main 和标签的编译分属不同并发组，互不取消）
git tag vX.Y.Z && git push origin vX.Y.Z
```

签名使用固定 keystore，通过 Secrets `KEYSTORE_BASE64` 和 `KEYSTORE_PASSWORD` 注入。**keystore 文件不在仓库里，也不能提交。**

## tools/

本地辅助脚本，令牌从 `~/.git-credentials` 读取，不打印；默认走本机代理 `127.0.0.1:65532`。

| 脚本 | 用途 |
|:--|:--|
| `gh.py` | `runs` / `jobs <run>` / `log <job>` / `art <run> <目录>` / `rels`：查编译状态、看日志、下载产物、列出 Release |
| `ghsearch.py` | GitHub 代码搜索、读取其他仓库文件 |
| `release.py` | 手动把本地 APK 发成 Release（可重复执行，已存在的会跳过） |
| `setsec.py` | 把 keystore 和密码写入仓库 Secrets（需要上级目录有 `keystore/`，依赖 PyNaCl） |

## 许可证

本项目以 **GPL-3.0** 发布，全文见 [LICENSE](LICENSE)。

部分代码移植 / 改写自 GPL-3.0 项目 link-downloader，因此整个项目同样使用 GPL-3.0：你可以自由使用、修改、再分发，但分发修改版时需要同样以 GPL-3.0 开源并保留版权与致谢信息。

`assets/bigfish/` 里的图例外：它们按 **CC BY-NC-SA 4.0** 授权（署名、非商业、相同方式共享），不属于 GPL-3.0，见 [assets/bigfish/LICENSE.txt](assets/bigfish/LICENSE.txt)。

## 致谢

字体：`fonts/` 下的 Noto Serif（Noto Project Authors）和思源宋体子集（Adobe），以及标题和数字用的[得意黑](https://github.com/atelier-anchor/smiley-sans)（atelierAnchor），均为 SIL OFL 1.1，原样收录，见 `fonts/OFL.txt`。

| 项目 | 用到的地方 |
|:--|:--|
| [MoyerZhang-Claude/link-downloader](https://github.com/MoyerZhang-Claude/link-downloader)（GPL-3.0） | 多连接分段下载 / 测速选 CDN / 续传（`lib/fastdl.dart`）、日志打码（`lib/logsafe.dart`）、前台下载服务（`DownloadService.kt`）、Keystore 加密（`SecureStore.kt`）、解码能力检测（`MediaCaps.kt`）、分享入口和电池优化引导的做法 |
| [bggRGjQaUbCoE/PiliPlus](https://github.com/bggRGjQaUbCoE/PiliPlus) | B站 接口写法参考：DASH 取流、wbi 签名、推荐 / 搜索、@ 评论；电脑版只开一个、关 Impeller 的思路 |
| [namidaco/namida](https://github.com/namidaco/namida) | 电脑版播放键和播放卡片、任务栏进度、拖文件进窗口、安装包的思路（代码是自己写的，在 `windows_src/`） |
| [SocialSisterYi/bilibili-API-collect](https://github.com/SocialSisterYi/bilibili-API-collect) | 接口文档、wbi 签名测试向量 |
| [nilaoda/BBDown](https://github.com/nilaoda/BBDown)、[yt-dlp](https://github.com/yt-dlp/yt-dlp) | 下载选项设计参考 |
| [FFmpegKit](https://github.com/arthenica/ffmpeg-kit)（`ffmpeg_kit_flutter_new_audio`） | 音视频合并、转 MP3 |
| [dart-fsrs](https://github.com/open-spaced-repetition/dart-fsrs)（MIT） | 错题和单词的复习间隔（`lib/spaced.dart`） |
| [osu!](https://github.com/ppy/osu)（MIT） | 「虎斑」界面：全 App 只用一个倾斜角度、斜的按钮和标题板（只借思路，形状和代码是自己画的，在 `lib/tabby.dart`） |
| [Seal](https://github.com/JunkFood02/Seal)、[YTDLnis](https://github.com/deniscerri/ytdlnis)、[PixelPlayer](https://github.com/theovilardo/PixelPlayer)、[Metrolist](https://github.com/MetrolistGroup/Metrolist)、[Read You](https://github.com/Ashinch/ReadYou)（GPL-3.0）、[Breezy Weather](https://github.com/breezy-weather/breezy-weather)（LGPL-3.0） | 任务页进度贴着封面、播放键做大、一页一个大数字、列表不套卡片（只借思路，没有拿代码和图） |
| [EverTranslator](https://github.com/firemaples/EverTranslator)（GPL-3.0）、[flutter_overlay_window](https://github.com/X-SLAYER/flutter_overlay_window)（MIT） | 陪刷悬浮窗：小球吸边、截屏许可反复用、另开一个引擎画悬浮窗的思路（代码是自己写的，在 `FloatWindow.kt`、`ScreenEye.kt`、`FloatService.kt`） |
| [RokidAIAssistant](https://github.com/zero2005x/RokidAIAssistant)、[opendroid](https://github.com/yashab-cyber/opendroid)、[xiaozhi-android-client](https://github.com/TOM88812/xiaozhi-android-client)（都是 Apache-2.0），[RikkaHub](https://github.com/rikkahub/rikkahub)（AGPL-3.0，只看思路） | 陪刷的录音、听写和语音模型怎么开、怎么停（代码是自己写的，在 `FloatEar.kt`、`lib/talk_voice.dart`） |
| [N.E.K.O](https://github.com/Project-N-E-K-O/N.E.K.O)（Apache-2.0）、framewatch（MIT / Apache-2.0）、[Open WebUI](https://docs.openwebui.com/) 的文档 | 自动看屏陪聊：没话说就不吭声、不重复自己、画面稳下来再拍；答完给几句能点的话（都只看思路，代码是自己写的，在 `lib/talk_watch.dart`、`lib/ai_next.dart`） |
| [LLM-chan-stickers](https://github.com/ChengAoShen/LLM-chan-stickers)（CC BY-NC-SA 4.0，CatVinci Studio；角色原型 上善无形「溟月」，女仆鲸鱼娘造型 ZipZipPipe） | 大肥鱼模式的 Q 版图（`assets/bigfish/`，加了圆底和小图标）。同人形象，与 DeepSeek 官方无关 |
| [flutter_math_fork](https://pub.dev/packages/flutter_math_fork)（Apache 2.0） | 显示数学公式（`lib/tex_view.dart`） |
| [Google MediaPipe](https://github.com/google-ai-edge/mediapipe)（Apache 2.0） | 隔空手势：四个认手模型（`assets/hand/`），怎么接模型是照它的源码写的（`lib/gesture/hand_net.dart`） |
| [flutter_litert](https://github.com/google-ai-edge/flutter_litert)（Apache 2.0） | 在本机跑上面的模型 |
| [camera](https://pub.dev/packages/camera)（BSD）、[camera_desktop](https://github.com/hugocornellier/camera_desktop)（MIT） | 隔空手势：开手机 / 电脑的摄像头 |

本工具仅调用 B站 网页公开接口，仅供个人学习使用；请遵守 B站 用户协议，不要用于刷量、骚扰他人或传播他人作品。
