# B站小助手（bili-helper）

安卓小工具：小号扫码登录 → 选关注的 UP → 自动点赞 / 投币最新视频；支持高清视频、MP3、封面、头像多选批量下载，发现页推荐、@ 名单批量评论，下载好的文件可在 App 内打开 / 分享。

支持安卓 7.0+；华为 / 鸿蒙 4 及以下可直接安装，鸿蒙 5+ 需通过「卓易通」。

## 下载安装

到 [Releases](../../releases) 下载最新的 `bili-helper-vX.Y.Z.apk`。各版本签名相同，可以直接覆盖安装。

| 版本 | 主要内容 |
|:--|:--|
| v0.4.0 | 下载文件点开 / 分享 / 删除、「已下载」页、@ 名单（人数不限、三种发法）、界面放宽、华为与低版本兼容 |
| v0.3.0 | DASH 高清（1080P60/4K/杜比）、MP3/封面/头像、自定义目录与并发、发现页、@ 关注的人、定时巡检 |
| v0.2.0 | 底部三栏 UI、一键全部点赞/投币、视频多选下载、任务队列 |
| v0.1.2 | 投币上限自定义、每日任务、等级统计 |
| v0.1.1 | 修复多 UP 只处理 1 个 |
| v0.1.0 | 初版 |

每版详细说明见 `docs/releases/`。

## 编译

仓库只放 Dart 源码（`lib/`、`pubspec.yaml`）。`android/` 目录由 GitHub Actions 里的 `flutter create` 生成，再由 workflow 内嵌脚本补权限、minSdk 24、compileSdk 37，并去掉 x86 原生库；`android_src/patch.py` 负责接入 `MainActivity.kt`（文件打开 / 分享 / 删除）和 FileProvider。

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
