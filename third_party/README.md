# third_party

- `audio_service/`：[audio_service](https://pub.dev/packages/audio_service) 0.18.19（MIT，Copyright (c) 2018-2021 Ryan Heise and the project contributors，见 `audio_service/LICENSE`）。
  喵载改了安卓部分：`AudioService.java` 的 `buildNotification`，新加 `MiaoNotification.java` 和 `res/layout/miao_notif_*.xml`：
  安卓 9 及以下（或设置里选了）用自己画的带进度条的播放通知，播放时每秒刷新进度。
  `AudioServicePlugin.java` 加了 `holdEngine`：陪刷悬浮窗开着时，主界面划掉了也留着主引擎，关了再收尾。
  思路参考 [StarrySky](https://github.com/EspoirX/StarrySky)（MIT）的 CustomNotification，代码是自己写的。
  去掉了原包的 example 和 test；插件的 minSdk 从 19 提到 24（和 App 一致）。
