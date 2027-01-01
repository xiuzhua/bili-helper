# 在 Mac 上把编好的 Runner.app 检查一遍，包成 ipa：
#   python3 ios_src/pack.py build/ios/iphoneos/Runner.app miaozai-ios-12.ipa
# 出来的 ipa 没有签名，装之前要用 Sideloadly 之类的拿自己的 Apple ID 签。
# 少一个库、夹了模拟器的库、权限说明没写，装上去都是一点开就闪退，所以在这里先拦下来
import os
import pathlib
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile

app, out = pathlib.Path(sys.argv[1]).resolve(), pathlib.Path(sys.argv[2]).resolve()
bad = []


def sh(*a, check=True):
    r = subprocess.run(a, capture_output=True, text=True, errors='replace')
    if check and r.returncode:
        raise SystemExit(f'{" ".join(a)}\n{r.stderr}')
    return r.stdout


def need(ok, what):
    print('✓' if ok else '✗', what)
    if not ok:
        bad.append(what)


# ---------------- 里面所有能跑的文件 ----------------

MAGIC = {b'\xcf\xfa\xed\xfe', b'\xca\xfe\xba\xbe', b'\xca\xfe\xba\xbf'}


def is_macho(p):
    if p.is_symlink() or not p.is_file():
        return False
    with p.open('rb') as f:
        return f.read(4) in MAGIC


bins = [p for p in sorted(app.rglob('*')) if is_macho(p)]
frames = app / 'Frameworks'
print('能跑的文件：', *(str(p.relative_to(app)) for p in bins), sep='\n  ')
need(app / 'Runner' in bins, '主程序在')

for p in bins:
    name = str(p.relative_to(app))
    archs = sh('lipo', '-archs', str(p)).split()
    need(archs == ['arm64'], f'{name} 只有 arm64（{" ".join(archs)}）')
    plat = set(re.findall(r'platform (\w+)', sh('vtool', '-show-build', str(p))))
    need(plat <= {'IOS'}, f'{name} 是真机用的（{" ".join(plat) or "没写"}）')
    # 它要用到的库，包里都得有
    for dep in re.findall(r'^\s+@rpath/(\S+)', sh('otool', '-L', str(p)), re.M):
        if p.name == pathlib.PurePath(dep).name:
            continue  # 它自己的名字
        system = dep.startswith('libswift') and not (frames / dep).exists()
        if system:
            # Swift 运行库系统里自带，iOS 15 起都有
            print('  系统自带', dep)
            continue
        if not (frames / dep).exists():
            need(False, f'{name} 要用的 {dep} 不在包里')
for p in frames.glob('*.framework'):
    need((p / 'Info.plist').is_file(), f'{p.name} 有 Info.plist')

have = {p.stem for p in frames.glob('*.framework')}
for n in ['Flutter', 'App', 'ffmpegkit', 'libavcodec', 'libavfilter', 'libavformat', 'libavutil']:
    need(n in have, f'有 {n}')
need(
    any('_TfLiteInterpreterCreate\n' in sh('nm', '-gUj', str(p), check=False) for p in bins),
    '认手要用的函数找得到（没被编译器当成没用的删掉）',
)

# ---------------- 信息 ----------------

d = plistlib.loads((app / 'Info.plist').read_bytes())
print({k: d.get(k) for k in ('CFBundleShortVersionString', 'CFBundleVersion', 'DTXcode', 'DTSDKName')})
need(d.get('CFBundleIdentifier') == 'com.xiuzhu.biliHelper', f'包名 {d.get("CFBundleIdentifier")}')
need(d.get('CFBundleDisplayName') == '喵载', '名字是喵载')
need(d.get('MinimumOSVersion') == '15.0', f'最低 iOS {d.get("MinimumOSVersion")}')
need(d.get('UIDeviceFamily') == [1, 2], 'iPhone 和 iPad 都能装')
for k in [
    'NSCameraUsageDescription',
    'NSPhotoLibraryAddUsageDescription',
    'NSLocalNetworkUsageDescription',
    'CFBundleURLTypes',
    'UIBackgroundModes',
    'UIFileSharingEnabled',
    'NSAppTransportSecurity',
    'CFBundleIcons',
]:
    need(bool(d.get(k)), k)
need((app / 'Assets.car').is_file(), '图标打进去了')
need(any(app.glob('AppIcon*.png')), '桌面图标在')
need((frames / 'App.framework/flutter_assets/assets/hand/palm.tflite').is_file(), 'Flutter 的素材在')

# ---------------- 去掉半截的签名，打包 ----------------

for p in bins:
    sh('codesign', '--remove-signature', str(p), check=False)
for p in list(app.rglob('_CodeSignature')):
    shutil.rmtree(p)
for p in app.rglob('embedded.mobileprovision'):
    p.unlink()
need(os.access(app / 'Runner', os.X_OK), '主程序能执行')
if bad:
    raise SystemExit('没通过，不打包：\n  ' + '\n  '.join(bad))

out.parent.mkdir(parents=True, exist_ok=True)
out.unlink(missing_ok=True)
with tempfile.TemporaryDirectory() as t:
    pay = pathlib.Path(t) / 'Payload'
    pay.mkdir()
    sh('ditto', str(app), str(pay / 'Runner.app'))
    for p in pay.rglob('.DS_Store'):
        p.unlink()
    # -y：快捷方式原样留着；-X：不带 Mac 自己的那些附加信息
    subprocess.run(['zip', '-qryX', str(out), 'Payload'], cwd=t, check=True)
names = sh('unzip', '-Z1', str(out)).splitlines()
if 'Payload/Runner.app/Info.plist' not in names or any('__MACOSX' in n for n in names):
    raise SystemExit('ipa 里面摆得不对')
mb = out.stat().st_size / 1048576
size = sum(p.stat().st_size for p in app.rglob('*') if p.is_file()) / 1048576
print(f'打好了：{out.name}，{mb:.1f} MB，装上约 {size:.0f} MB')
if mb < 20 or mb > 400:
    raise SystemExit('大小不对劲')
