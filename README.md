# B站小助手（bili-helper）

安卓小工具：小号扫码登录 → 选关注的 UP → 自动点赞 / 投币最新视频；支持高清视频、MP3、封面、头像多选批量下载，发现页推荐、@ 名单批量评论，下载好的文件可在 App 内打开 / 分享。

支持安卓 7.0+；华为 / 鸿蒙 4 及以下可直接安装，鸿蒙 5+ 需通过「卓易通」。

## 下载安装

到 [Releases](../../releases) 下载最新的 `bili-helper-vX.Y.Z.apk`。各版本签名相同，可以直接覆盖安装。

| 版本 | 主要内容 |
|:--|:--|
| v1.6.0 | 设置改成「设置中心」：顶上搜索框 + 外观 / AI 助手 / 下载 / 自动化 / 订阅与工具 / 后台与通知 / 本机与账号 7 个分类页，搜到的开关能直接改；订阅和合并缓存挪进「订阅与工具」；版本号只写一处 |
| v1.5.2 | 合并失败不再反复整个重下：先用下好的文件再合一次，最多重下一次；安卓 11 起弹幕放不进视频文件夹时改存「文档」里的弹幕文件夹并提示，不再悄悄跳过；AI 助手能改分文件夹、加序号、订阅设置，也能增删订阅（会弹确认） |
| v1.5.1 | 全面检查后的小修：充电专属 / 稿件不可见这类错误不再白白自动重试；不知道时长时弹幕会取全（以前只有前 6 分钟）；字幕信息缓存 5 分钟就更新；Toy 广场加载中切标签 / 搜新词不再空白；退出页面时不再因提示条闪退 |
| v1.5.0 | B站 Toy 小游戏：「发现」页进 Toy 广场，看本周必玩、今日推荐、七个分类榜、搜作品，点开在 App 里玩（全屏 / 横屏）；只读公开接口、不冒充 B站 App，「仅 App 内」的作品一键去 B站 App 玩；加了官方 webview_flutter |
| v1.4.0 | 按大家的反馈改下载：登录快过期提前提醒、画质被降说清原因；合并失败自动删掉坏文件重下；收藏夹 / 合集各放一个文件夹、合集按顺序编号；订阅 UP 主自动下新投稿（查得慢，被限制就歇着）；把拷出来的 B站 缓存合成 mp4；封面按文件内容认 jpg / png |
| v1.3.0 | 主题风格：暖纸（默认）/ 壁纸取色 / 自选色（默认B站粉）/ Catppuccin，亮色·暗色·跟随系统，深色可选纯黑背景；设置 →「外观」；安卓 7 起都能用，拿不到壁纸色时退回自选色 |
| v1.2.0 | 下载增强：弹幕下载（XML / ASS 字幕）、稍后再看多选批量下载、UP 章节写进视频、封面内嵌 + MKV 封装（内封字幕 / 弹幕）、失败自动重试（越等越久）、打开 App 识别剪贴板链接、Jellyfin / Emby / Kodi 的 NFO |
| v1.1.0 | 接入 Dsh 插件库：浏览 / 搜索 DeepSeek Harness 社区插件、复制电脑安装命令，经 MCP 桥连电脑上的 DSH 给 AI 用；AI 可搜插件；DSH 来的点赞 / 投币 / 评论 / @ / 私信类工具不接 |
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
