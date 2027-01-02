# CI 在 `flutter create` 之后运行：把 android_src 里的原生代码接进生成的安卓工程
#  1. 所有 .kt（MainActivity、后台下载服务、登录信息加密、解码能力检测、系统语音朗读、本地歌）
#  2. Manifest：FileProvider、前台服务、通知 / 唤醒锁 / 电池优化权限、接收分享（SEND text/plain）、画中画、多播
#  3. FileProvider 能访问的目录 xml
#  4. androidx.core 依赖（FileProvider、NotificationCompat、ServiceCompat 在这里面）
import pathlib
import re
import shutil

here = pathlib.Path(__file__).resolve().parent
app = pathlib.Path('android/app')

# 1. Kotlin 源码
kt_dir = app / 'src/main/kotlin/com/xiuzhu/bili_helper'
kt_dir.mkdir(parents=True, exist_ok=True)
for old in kt_dir.glob('MainActivity.*'):
    old.unlink()
for kt in sorted(here.glob('*.kt')):
    shutil.copy(kt, kt_dir / kt.name)
    print(kt.name, 'copied ->', kt_dir)

# 2. Manifest
mf = app / 'src/main/AndroidManifest.xml'
s = mf.read_text(encoding='utf-8')


def add_perm(s, name, extra=''):
    if f'"android.permission.{name}"' in s:
        return s
    line = f'\n    <uses-permission android:name="android.permission.{name}"{extra}/>'
    return re.sub(r'(<manifest[^>]*>)', lambda m: m.group(1) + line, s, count=1)


for p in [
    'ACCESS_NETWORK_STATE',
    'FOREGROUND_SERVICE',
    'FOREGROUND_SERVICE_DATA_SYNC',  # 安卓 14+ 前台服务要声明类型
    'FOREGROUND_SERVICE_MEDIA_PLAYBACK',  # v1.2.0：App 内听音频，后台继续放
    'POST_NOTIFICATIONS',  # 安卓 13+ 发通知要动态申请
    'WAKE_LOCK',
    'REQUEST_IGNORE_BATTERY_OPTIMIZATIONS',
    'ACCESS_WIFI_STATE',  # v1.3.0：投屏找设备
    'CHANGE_WIFI_MULTICAST_STATE',  # v1.3.0：投屏找设备（SSDP 多播）
    'SYSTEM_ALERT_WINDOW',  # 陪刷悬浮窗：要用户自己去系统设置里打开
    'RECORD_AUDIO',  # 陪刷说话：第一次点麦克风才问
    'FOREGROUND_SERVICE_SPECIAL_USE',  # 安卓 14+：悬浮窗开着时的前台服务
    'FOREGROUND_SERVICE_MICROPHONE',
    'FOREGROUND_SERVICE_MEDIA_PROJECTION',
    'REQUEST_INSTALL_PACKAGES',  # v1.5：检查更新后打开系统安装界面（还是要用户自己点安装）
    'CAMERA',  # 隔空手势：默认关，拨开关时才向用户要
    'READ_MEDIA_AUDIO',  # 安卓 13+：扫手机里的歌，点了「扫描」才问。12 及以下用下面的 READ_EXTERNAL_STORAGE
]:
    s = add_perm(s, p)

# 自动看屏陪聊（开发者选项里，默认关）：知道现在是不是在 B站，切走了就一张都不截。
# 这个权限要用户自己去系统设置里打开，写在这里只是让喵载出现在那张单子上
if 'PACKAGE_USAGE_STATS' not in s:
    s = add_perm(s, 'PACKAGE_USAGE_STATS', ' tools:ignore="ProtectedPermissions"')

# 安卓 11、12 读别的 App 存的歌也要这个权限，工作流里只写到 29（安卓 10），改到 32。
# 选文件之类的插件也可能写它、上限不一样，和下面的「写存储」一样说清楚听喵载的
s = re.sub(r'(android\.permission\.READ_EXTERNAL_STORAGE"\s+android:maxSdkVersion=")29(")', r'\g<1>32\2', s)
s = re.sub(
    r'(<uses-permission android:name="android\.permission\.READ_EXTERNAL_STORAGE"[^>]*maxSdkVersion[^>]*?)\s*/>',
    lambda m: m.group(0)
    if 'tools:replace' in m.group(0)
    else m.group(1) + ' tools:replace="android:maxSdkVersion"/>',
    s,
)

# camera 插件自己也写了「写存储」权限，上限是 28，和喵载的 29 对不上，不说清楚听谁的就编不过
s = re.sub(
    r'(<uses-permission android:name="android\.permission\.WRITE_EXTERNAL_STORAGE"[^>]*?)\s*/>',
    lambda m: m.group(0)
    if 'tools:replace' in m.group(0)
    else m.group(1) + ' tools:replace="android:maxSdkVersion"/>',
    s,
)
if 'xmlns:tools' not in s:
    s = s.replace('<manifest ', '<manifest xmlns:tools="http://schemas.android.com/tools" ', 1)

if 'BiliFileProvider' not in s:
    provider = (
        '\n        <provider\n'
        '            android:name=".BiliFileProvider"\n'
        '            android:authorities="${applicationId}.files"\n'
        '            android:exported="false"\n'
        '            android:grantUriPermissions="true">\n'
        '            <meta-data\n'
        '                android:name="android.support.FILE_PROVIDER_PATHS"\n'
        '                android:resource="@xml/bili_file_paths"/>\n'
        '        </provider>\n    '
    )
    i = s.rindex('</application>')
    s = s[:i] + provider + s[i:]

if '.DownloadService' not in s:
    service = (
        '\n        <service\n'
        '            android:name=".DownloadService"\n'
        '            android:exported="false"\n'
        '            android:foregroundServiceType="dataSync"/>\n    '
    )
    i = s.rindex('</application>')
    s = s[:i] + service + s[i:]

# 陪刷：悬浮窗的前台服务、问权限用的透明界面、下拉通知栏的开关
if '.FloatService' not in s:
    talk = (
        '\n        <service\n'
        '            android:name=".FloatService"\n'
        '            android:exported="false"\n'
        '            android:stopWithTask="false"\n'
        '            android:foregroundServiceType="specialUse|microphone|mediaProjection">\n'
        '            <property\n'
        '                android:name="android.app.PROPERTY_SPECIAL_USE_FGS_SUBTYPE"\n'
        '                android:value="floating chat window opened by the user"/>\n'
        '        </service>\n'
        '        <activity\n'
        '            android:name=".FloatAskActivity"\n'
        '            android:exported="false"\n'
        '            android:excludeFromRecents="true"\n'
        '            android:launchMode="singleTask"\n'
        '            android:taskAffinity="com.xiuzhu.bili_helper.ask"\n'
        '            android:configChanges="orientation|screenSize|smallestScreenSize|screenLayout|keyboardHidden|uiMode|density|fontScale"\n'
        '            android:theme="@android:style/Theme.Translucent.NoTitleBar"/>\n'
        '        <service\n'
        '            android:name=".FloatTile"\n'
        '            android:exported="true"\n'
        '            android:icon="@android:drawable/ic_menu_view"\n'
        '            android:label="喵载陪刷"\n'
        '            android:permission="android.permission.BIND_QUICK_SETTINGS_TILE">\n'
        '            <intent-filter>\n'
        '                <action android:name="android.service.quicksettings.action.QS_TILE"/>\n'
        '            </intent-filter>\n'
        '        </service>\n    '
    )
    i = s.rindex('</application>')
    s = s[:i] + talk + s[i:]

# 没有麦克风的平板也要装得上
if 'android.hardware.microphone' not in s:
    s = re.sub(
        r'(<manifest[^>]*>)',
        lambda m: m.group(1)
        + '\n    <uses-feature android:name="android.hardware.microphone" android:required="false"/>',
        s,
        count=1,
    )

# v1.2.0：后台听音频（audio_service / just_audio_background）
if 'com.ryanheise.audioservice.AudioService' not in s:
    audio = (
        '\n        <service\n'
        '            android:name="com.ryanheise.audioservice.AudioService"\n'
        '            android:foregroundServiceType="mediaPlayback"\n'
        '            android:exported="true">\n'
        '            <intent-filter>\n'
        '                <action android:name="android.media.browse.MediaBrowserService"/>\n'
        '            </intent-filter>\n'
        '        </service>\n'
        '        <receiver\n'
        '            android:name="com.ryanheise.audioservice.MediaButtonReceiver"\n'
        '            android:exported="true">\n'
        '            <intent-filter>\n'
        '                <action android:name="android.intent.action.MEDIA_BUTTON"/>\n'
        '            </intent-filter>\n'
        '        </receiver>\n    '
    )
    i = s.rindex('</application>')
    s = s[:i] + audio + s[i:]

# MainActivity：单实例（从别的 App 分享进来时复用已经打开的界面，走 onNewIntent）+ 分享入口
m = re.search(r'<activity\b[^>]*android:name="\.MainActivity"[^>]*>', s, re.S)
if not m:
    raise SystemExit('Manifest 里找不到 .MainActivity')
act = m.group(0)
act2 = re.sub(r'android:launchMode="[^"]*"', 'android:launchMode="singleTask"', act)
if 'launchMode' not in act2:
    act2 = act2.replace('<activity', '<activity\n            android:launchMode="singleTask"', 1)
# v1.3.0：画中画（在线预览缩成小窗）
if 'supportsPictureInPicture' not in act2:
    act2 = act2.replace('<activity', '<activity\n            android:supportsPictureInPicture="true"', 1)
s = s.replace(act, act2, 1)
if 'android.intent.action.SEND' not in s:
    share = (
        '\n            <!-- 在 B站 App 里点「分享」可以直接选本应用 -->\n'
        '            <intent-filter android:label="喵载下载 / @">\n'
        '                <action android:name="android.intent.action.SEND"/>\n'
        '                <category android:name="android.intent.category.DEFAULT"/>\n'
        '                <data android:mimeType="text/plain"/>\n'
        '            </intent-filter>'
    )
    start = s.index(act2)
    end = s.index('</activity>', start)
    s = s[:end] + share + '\n        ' + s[end:]

# v1.7：安卓 11+ 要声明才能找到手机里的语音朗读引擎（复习音频用系统 TTS）
if 'android.intent.action.TTS_SERVICE' not in s:
    q = (
        '\n    <queries>\n'
        '        <intent>\n'
        '            <action android:name="android.intent.action.TTS_SERVICE"/>\n'
        '        </intent>\n'
        # 陪刷：找手机自带的听写；开好以后跳去 B站。登录也要跳去 B站 点确认
        '        <intent>\n'
        '            <action android:name="android.speech.RecognitionService"/>\n'
        '        </intent>\n'
        '        <package android:name="tv.danmaku.bili"/>\n'
        '        <package android:name="com.bilibili.app.in"/>\n'
        '        <package android:name="tv.danmaku.bilibilihd"/>\n'
        '        <package android:name="com.bilibili.app.blue"/>\n'
        '    </queries>\n'
    )
    i = s.rindex('</manifest>')
    s = s[:i] + q + s[i:]

# 画面一律用老牌的 Skia 画。新的 Impeller 在一部分华为 / 鸿蒙和老显卡上会花屏、闪退，
# 引擎自己那份避开名单要靠谷歌服务的标记认华为，国行机器上没有这个标记。PiliPlus、Namida 也都关了
if 'EnableImpeller' not in s:
    flag = (
        '\n        <meta-data\n'
        '            android:name="io.flutter.embedding.android.EnableImpeller"\n'
        '            android:value="false"/>\n    '
    )
    i = s.rindex('</application>')
    s = s[:i] + flag + s[i:]

mf.write_text(s, encoding='utf-8')
print(s)

# 3. 路径 xml
xml_dir = app / 'src/main/res/xml'
xml_dir.mkdir(parents=True, exist_ok=True)
(xml_dir / 'bili_file_paths.xml').write_text(
    '<?xml version="1.0" encoding="utf-8"?>\n'
    '<paths>\n'
    '    <external-path name="ext" path="."/>\n'
    '    <cache-path name="cache" path="."/>\n'
    '    <files-path name="files" path="."/>\n'
    '    <root-path name="root" path="."/>\n'
    '</paths>\n',
    encoding='utf-8',
)
print('bili_file_paths.xml written')

# 隔空手势：认手只用处理器算，显卡那块用不上，不打进包里（省 3 MB 多）
gp = pathlib.Path('android/gradle.properties')
t = gp.read_text(encoding='utf-8')
if 'flutterLitert.bundleGpuAccelerator' not in t:
    gp.write_text(t.rstrip() + '\nflutterLitert.bundleGpuAccelerator=false\n', encoding='utf-8')

# 4. androidx.core
g = app / 'build.gradle.kts'
t = g.read_text(encoding='utf-8')
if 'androidx.core:core' not in t:
    t += '\ndependencies {\n    implementation("androidx.core:core:1.13.1")\n}\n'
    g.write_text(t, encoding='utf-8')
print('--- build.gradle.kts tail ---')
print('\n'.join(t.splitlines()[-12:]))
