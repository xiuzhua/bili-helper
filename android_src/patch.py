# CI 在 `flutter create` 之后运行：把 android_src 里的原生代码接进生成的安卓工程
#  1. MainActivity.kt（打开 / 分享 / 删除文件、读系统信息）
#  2. Manifest 里注册 FileProvider（安卓 7+ 把文件交给别的 App 必须走它）
#  3. FileProvider 能访问的目录 xml
#  4. androidx.core 依赖（FileProvider 在这里面）
import pathlib
import re
import shutil

here = pathlib.Path(__file__).resolve().parent
app = pathlib.Path('android/app')

# 1. MainActivity
kt_dir = app / 'src/main/kotlin/com/xiuzhu/bili_helper'
kt_dir.mkdir(parents=True, exist_ok=True)
for old in kt_dir.glob('MainActivity.*'):
    old.unlink()
shutil.copy(here / 'MainActivity.kt', kt_dir / 'MainActivity.kt')
print('MainActivity.kt copied ->', kt_dir)

# 2. Manifest
mf = app / 'src/main/AndroidManifest.xml'
s = mf.read_text(encoding='utf-8')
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
# 安卓 10 及以下读写公共目录（安卓 11+ 写 Movies / Music / Pictures 不需要权限）
s = re.sub(r'(android\.permission\.READ_EXTERNAL_STORAGE"\s+android:maxSdkVersion=")29(")', r'\g<1>32\2', s)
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

# 4. androidx.core
g = app / 'build.gradle.kts'
t = g.read_text(encoding='utf-8')
if 'androidx.core:core' not in t:
    t += '\ndependencies {\n    implementation("androidx.core:core:1.13.1")\n}\n'
    g.write_text(t, encoding='utf-8')
print('--- build.gradle.kts tail ---')
print('\n'.join(t.splitlines()[-12:]))
