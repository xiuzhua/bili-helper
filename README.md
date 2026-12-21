# 喵载（MiaoLoad，仓库名 bili-helper）

安卓小工具：小号扫码登录 → 选关注的 UP → 自动点赞 / 投币最新视频；支持高清视频、MP3、封面、头像多选批量下载，发现页推荐、@ 名单批量评论，下载好的文件可在 App 内打开 / 分享。

支持安卓 7.0+；华为 / 鸿蒙 4 及以下可直接安装，鸿蒙 5+ 需通过「卓易通」。

## 下载安装

到 [Releases](../../releases) 下载最新的 `bili-helper-vX.Y.Z.apk`。各版本签名相同，可以直接覆盖安装。

**电脑版（测试，v1.2.0 起）**：Windows 10 / 11（64 位）。打了版本标签的在 Releases 里下 `bili-helper-vX.Y.Z-windows-x64.zip`；测试包在 Actions 最新一次运行的 `bili-helper-windows-…` 里，解压后双击 `bili_helper.exe`。不登录也能用；不支持 Windows 7 / 8（Flutter 3.20 起不再支持）。

| 版本 | 主要内容 |
|:--|:--|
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
| `SecureStore.kt` | Android Keystore AES-256-GCM 加解密（登录 Cookie） |
| `MediaCaps.kt` | 查询本机 AVC / HEVC / AV1 解码能力 |

编译前会先跑 `flutter test test/`（纯离线：wbi 签名向量、日志打码、分享解析、加密 Cookie 迁移、本地假 CDN 上的多连接 / 续传 / 回退），测试不过不出包。

- 推送到 `main`：编译 APK，产物作为 Actions artifact 保留 7 天
- 推送 `v*` 标签：编译后自动创建 Release，并把 APK 作为附件长期保留
- 只改 `docs/`、`tools/`、`README.md` 时不触发编译

发新版本的流程：

```bash
# 1. 改 pubspec.yaml 版本号，写 docs/releases/vX.Y.Z.md，提交推送 main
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

## 致谢

字体：`fonts/` 下的 Noto Serif（Noto Project Authors）和思源宋体子集（Adobe）均为 SIL OFL 1.1，见 `fonts/OFL.txt`。

| 项目 | 用到的地方 |
|:--|:--|
| [MoyerZhang-Claude/link-downloader](https://github.com/MoyerZhang-Claude/link-downloader)（GPL-3.0） | 多连接分段下载 / 测速选 CDN / 续传（`lib/fastdl.dart`）、日志打码（`lib/logsafe.dart`）、前台下载服务（`DownloadService.kt`）、Keystore 加密（`SecureStore.kt`）、解码能力检测（`MediaCaps.kt`）、分享入口和电池优化引导的做法 |
| [bggRGjQaUbCoE/PiliPlus](https://github.com/bggRGjQaUbCoE/PiliPlus) | B站 接口写法参考：DASH 取流、wbi 签名、推荐 / 搜索、@ 评论 |
| [SocialSisterYi/bilibili-API-collect](https://github.com/SocialSisterYi/bilibili-API-collect) | 接口文档、wbi 签名测试向量 |
| [nilaoda/BBDown](https://github.com/nilaoda/BBDown)、[yt-dlp](https://github.com/yt-dlp/yt-dlp) | 下载选项设计参考 |
| [FFmpegKit](https://github.com/arthenica/ffmpeg-kit)（`ffmpeg_kit_flutter_new_audio`） | 音视频合并、转 MP3 |

本工具仅调用 B站 网页公开接口，仅供个人学习使用；请遵守 B站 用户协议，不要用于刷量、骚扰他人或传播他人作品。
