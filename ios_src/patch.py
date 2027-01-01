# CI 在 `flutter create --platforms=ios` 之后运行：把 iPhone 版自己的东西接进生成的 iOS 工程
#  1. 所有 .swift 放进 ios/Runner，写进 project.pbxproj
#  2. Info.plist：名字、中文、权限说明、后台放歌、miaozai:// 链接、「文件」App 里看得到下载
#  3. 图标（去掉透明）和打开时那一屏的底色
#  4. 最低系统版本、包名
#  5. 有 Podfile 的话（平时没有，插件都走 Swift Package Manager）把权限开关写进去
# 重复跑也没事。只用 Python 自带的库，Linux 上也能跑（test_patch.py）。
#
# 为什么 Swift 分成几个文件、而不是全塞进 AppDelegate.swift：工程文件反正要改（语言、系统版本），
# 多登记几个文件就是多插几行，改完下面会数一遍，少一行就停下来报错。
import hashlib
import json
import pathlib
import plistlib
import re
import struct
import sys
import zlib

BUNDLE_ID = 'com.xiuzhu.biliHelper'
# 插件里要求最高的是 15.0（ffmpeg_kit、flutter_litert、video_player），Flutter 3.50.2 自己也是 15.0
MIN_IOS = '15.0'
# 打开时那一屏的底色：和默认主题「橘猫」的页面底色一样（lib/theme.dart 的 _miao），进来时不会闪一下
LAUNCH_LIGHT, LAUNCH_DARK = 'F1F2F8', '101120'

if hasattr(sys.stdout, 'reconfigure'):
    sys.stdout.reconfigure(encoding='utf-8', errors='replace')

here = pathlib.Path(__file__).resolve().parent
ios = pathlib.Path('ios')
runner = ios / 'Runner'


def once(s, old, new, what):
    """替换一处；已经改过就跳过；两样都找不到说明 Flutter 的模板变了，停下来"""
    if new in s:
        return s
    if s.count(old) != 1:
        raise SystemExit(f'{what}：找到 {s.count(old)} 处「{old.strip()}」，应该正好 1 处')
    return s.replace(old, new, 1)


def write(p, s):
    p.write_text(s, encoding='utf-8', newline='\n')


# ---------------- 1. Swift 源码 ----------------

swifts = sorted(p.name for p in here.glob('*.swift'))
for name in swifts:
    (runner / name).write_bytes((here / name).read_bytes())
print('放进去：', '、'.join(swifts))

pbx = ios / 'Runner.xcodeproj/project.pbxproj'
s = pbx.read_text(encoding='utf-8')


def uid(text):
    """工程文件里每样东西要一个 24 位的编号。按名字算出来，每次都一样"""
    return hashlib.md5(f'miaozai {text}'.encode()).hexdigest()[:24].upper()


mine = [n for n in swifts if n not in ('AppDelegate.swift', 'SceneDelegate.swift')]
for name in mine:
    ref, build = uid(f'ref {name}'), uid(f'build {name}')
    for before, line in [
        (
            '/* End PBXBuildFile section */',
            f'\t\t{build} /* {name} in Sources */ = {{isa = PBXBuildFile; '
            f'fileRef = {ref} /* {name} */; }};\n',
        ),
        (
            '/* End PBXFileReference section */',
            f'\t\t{ref} /* {name} */ = {{isa = PBXFileReference; fileEncoding = 4; '
            f'lastKnownFileType = sourcecode.swift; path = {name}; sourceTree = "<group>"; }};\n',
        ),
        (
            '\t\t\t\t74858FAE1ED2DC5600515810 /* AppDelegate.swift */,\n',
            f'\t\t\t\t{ref} /* {name} */,\n',
        ),
        (
            '\t\t\t\t74858FAF1ED2DC5600515810 /* AppDelegate.swift in Sources */,\n',
            f'\t\t\t\t{build} /* {name} in Sources */,\n',
        ),
    ]:
        if line not in s:
            s = once(s, before, line + before, f'登记 {name}')

# ---------------- 4. 语言、系统版本、包名 ----------------

s = once(s, 'developmentRegion = en;', 'developmentRegion = "zh-Hans";', '开发语言')
s = once(
    s,
    '\t\t\tknownRegions = (\n\t\t\t\ten,\n',
    '\t\t\tknownRegions = (\n\t\t\t\t"zh-Hans",\n\t\t\t\ten,\n',
    '语言列表',
)


def version(v):
    return tuple(int(x) for x in v.split('.'))


s, n = re.subn(
    r'IPHONEOS_DEPLOYMENT_TARGET = ([\d.]+);',
    lambda m: f'IPHONEOS_DEPLOYMENT_TARGET = {max(m.group(1), MIN_IOS, key=version)};',
    s,
)
if n < 3:
    raise SystemExit(f'最低系统版本只找到 {n} 处')
s, n = re.subn(
    r'PRODUCT_BUNDLE_IDENTIFIER = "?[\w.-]+?(\.RunnerTests)?"?;',
    lambda m: f'PRODUCT_BUNDLE_IDENTIFIER = {BUNDLE_ID}{m.group(1) or ""};',
    s,
)
if n < 3:
    raise SystemExit(f'包名只找到 {n} 处')
for name in mine:
    if s.count(f'/* {name} in Sources */') != 2 or s.count(f'/* {name} */') != 3:
        raise SystemExit(f'{name} 没登记全')
write(pbx, s)
print('改好 project.pbxproj：', len(mine), '个新文件，最低 iOS', MIN_IOS)

# ---------------- 2. Info.plist ----------------

info = runner / 'Info.plist'
with info.open('rb') as f:
    d = plistlib.load(f)
sides = ['UIInterfaceOrientation' + x for x in ('Portrait', 'LandscapeLeft', 'LandscapeRight')]
d.update(
    {
        'CFBundleDisplayName': '喵载',
        # 系统自己的按钮（拷贝、分享面板、预览的「完成」）跟着显示中文
        'CFBundleDevelopmentRegion': 'zh-Hans',
        'CFBundleLocalizations': ['zh-Hans'],
        'NSCameraUsageDescription': '隔空手势要用摄像头看你的手。画面只在手机里算，不保存，也不上传',
        'NSPhotoLibraryAddUsageDescription': '把下好的视频和图片存进相册。喵载看不到你原来的照片',
        'NSLocalNetworkUsageDescription': '和同一个 Wi-Fi 下的另一台喵载同步、连家里电脑上的 AI、找电视投屏',
        'UIBackgroundModes': ['audio'],
        'LSApplicationQueriesSchemes': ['bilibili'],
        'CFBundleURLTypes': [
            {
                'CFBundleTypeRole': 'Editor',
                'CFBundleURLName': BUNDLE_ID,
                'CFBundleURLSchemes': ['miaozai'],
            }
        ],
        # miaozai:// 由 SceneDelegate 自己接，不让 Flutter 当成页面地址去跳
        'FlutterDeepLinkingEnabled': False,
        'UIFileSharingEnabled': True,
        'LSSupportsOpeningDocumentsInPlace': True,
        # B站 的下载线路、自己填的 AI 地址有的是 http。
        # 只能写这一条：再加 NSAllowsLocalNetworking 的话，iOS 10 起会把这条当没写（苹果文档里说的）
        'NSAppTransportSecurity': {'NSAllowsArbitraryLoads': True},
        'ITSAppUsesNonExemptEncryption': False,
        'CADisableMinimumFrameDurationOnPhone': True,
        'UISupportedInterfaceOrientations': sides,
        'UISupportedInterfaceOrientations~ipad': sides
        + ['UIInterfaceOrientationPortraitUpsideDown'],
        # 看视频时要锁成横屏，iPad 上不写这条就锁不住
        'UIRequiresFullScreen': True,
    }
)
with info.open('wb') as f:
    plistlib.dump(d, f, sort_keys=False)
print('改好 Info.plist')

# ---------------- 3. 图标、打开时那一屏 ----------------


def read_png(b):
    """读 8 位彩色 PNG，返回 (宽, 高, 每个点几个字节, 一行一行的数据)"""
    w, h, bits, kind, _, _, lace = struct.unpack('>IIBBBBB', b[16:29])
    if bits != 8 or kind not in (2, 6) or lace:
        raise SystemExit('图标要用 8 位、不隔行的 RGB 或 RGBA PNG')
    i, data = 8, b''
    while i < len(b):
        size = struct.unpack('>I', b[i : i + 4])[0]
        if b[i + 4 : i + 8] == b'IDAT':
            data += b[i + 8 : i + 8 + size]
        i += size + 12
    raw = zlib.decompress(data)
    bpp = 4 if kind == 6 else 3
    step = w * bpp
    rows, up = [], bytearray(step)
    for y in range(h):
        at = y * (step + 1)
        mode, r = raw[at], bytearray(raw[at + 1 : at + 1 + step])
        if mode == 1:
            for x in range(bpp, step):
                r[x] = (r[x] + r[x - bpp]) & 255
        elif mode == 2:
            for x in range(step):
                r[x] = (r[x] + up[x]) & 255
        elif mode == 3:
            for x in range(step):
                r[x] = (r[x] + ((r[x - bpp] if x >= bpp else 0) + up[x]) // 2) & 255
        elif mode == 4:
            for x in range(step):
                a, c = (r[x - bpp], up[x - bpp]) if x >= bpp else (0, 0)
                v = up[x]
                pa, pb, pc = abs(v - c), abs(a - c), abs(a + v - 2 * c)
                r[x] = (r[x] + (a if pa <= pb and pa <= pc else v if pb <= pc else c)) & 255
        rows.append(r)
        up = r
    return w, h, bpp, rows


def flat_png(b, back=(0xFE, 0xE8, 0xD3)):
    """苹果不收带透明的图标：垫一层底色，写成没有透明的 PNG"""
    w, h, bpp, rows = read_png(b)
    out = bytearray()
    for r in rows:
        rgb = bytearray(w * 3)
        for k in range(3):
            rgb[k::3] = r[k::bpp]
        if bpp == 4:
            for x, a in enumerate(r[3::4]):
                if a != 255:
                    for k in range(3):
                        rgb[x * 3 + k] = (r[x * 4 + k] * a + back[k] * (255 - a) + 127) // 255
        out += b'\0' + rgb

    def chunk(t, c):
        return struct.pack('>I', len(c)) + t + c + struct.pack('>I', zlib.crc32(t + c))

    return (
        b'\x89PNG\r\n\x1a\n'
        + chunk(b'IHDR', struct.pack('>IIBBBBB', w, h, 8, 2, 0, 0, 0))
        + chunk(b'IDAT', zlib.compress(bytes(out), 9))
        + chunk(b'IEND', b'')
    )


assets = runner / 'Assets.xcassets'
icons = assets / 'AppIcon.appiconset'
for old in icons.glob('*.png'):
    old.unlink()
# 只放一张 1024 的，各种尺寸由 Xcode 14 起自己缩出来（现在 Xcode 新建的工程就是这样）
(icons / 'icon.png').write_bytes(flat_png((here.parent / 'branding/icon_1024.png').read_bytes()))
info_tail = {'author': 'xcode', 'version': 1}
write(
    icons / 'Contents.json',
    json.dumps(
        {
            'images': [
                {
                    'filename': 'icon.png',
                    'idiom': 'universal',
                    'platform': 'ios',
                    'size': '1024x1024',
                }
            ],
            'info': info_tail,
        },
        indent=2,
    )
    + '\n',
)


def colour(h):
    return {
        'color-space': 'srgb',
        'components': {
            'alpha': '1.000',
            'red': '0x' + h[0:2],
            'green': '0x' + h[2:4],
            'blue': '0x' + h[4:6],
        },
    }


(assets / 'LaunchBg.colorset').mkdir(exist_ok=True)
write(
    assets / 'LaunchBg.colorset/Contents.json',
    json.dumps(
        {
            'colors': [
                {'idiom': 'universal', 'color': colour(LAUNCH_LIGHT)},
                {
                    'idiom': 'universal',
                    'appearances': [{'appearance': 'luminosity', 'value': 'dark'}],
                    'color': colour(LAUNCH_DARK),
                },
            ],
            'info': info_tail,
        },
        indent=2,
    )
    + '\n',
)

NAMED = '<color key="backgroundColor" name="LaunchBg"/>'
r, g, b = (int(LAUNCH_LIGHT[i : i + 2], 16) / 255 for i in (0, 2, 4))
FALL = (
    f'        <namedColor name="LaunchBg">\n            <color red="{r:.5f}" green="{g:.5f}" '
    f'blue="{b:.5f}" alpha="1" colorSpace="custom" customColorSpace="sRGB"/>\n'
    '        </namedColor>\n'
)
CAP = '        <capability name="Named colors" minToolsVersion="9.0"/>\n'
for name in ('LaunchScreen', 'Main'):
    p = runner / f'Base.lproj/{name}.storyboard'
    x = p.read_text(encoding='utf-8')
    if NAMED not in x:
        x, n = re.subn(r'<color key="backgroundColor" [^>]*/>', NAMED, x)
        if n != 1:
            raise SystemExit(f'{name}.storyboard 的底色找到 {n} 处，应该 1 处')
        x = x.replace('    </dependencies>\n', CAP + '    </dependencies>\n', 1)
        if '    <resources>\n' in x:
            x = x.replace('    <resources>\n', '    <resources>\n' + FALL, 1)
        else:
            x = x.replace('</document>', f'    <resources>\n{FALL}    </resources>\n</document>', 1)
        write(p, x)
print('换好图标和打开时的底色')

# ---------------- 5. Podfile（平时没有） ----------------

pod = ios / 'Podfile'
if pod.exists():
    x = pod.read_text(encoding='utf-8')
    x = re.sub(r"^#? ?platform :ios, '[\d.]+'", f"platform :ios, '{MIN_IOS}'", x, flags=re.M)
    mark = '    flutter_additional_ios_build_settings(target)\n'
    if 'PERMISSION_CAMERA=1' not in x:
        if x.count(mark) != 1:
            raise SystemExit('Podfile 里找不到放权限开关的地方')
        x = x.replace(
            mark,
            mark + '    target.build_configurations.each do |config|\n'
            f"      config.build_settings['IPHONEOS_DEPLOYMENT_TARGET'] = '{MIN_IOS}'\n"
            "      config.build_settings['GCC_PREPROCESSOR_DEFINITIONS'] ||= ['$(inherited)']\n"
            "      config.build_settings['GCC_PREPROCESSOR_DEFINITIONS'] += [\n"
            "        'PERMISSION_CAMERA=1', 'PERMISSION_PHOTOS_ADD_ONLY=1', "
            "'PERMISSION_PHOTOS=1', 'PERMISSION_NOTIFICATIONS=1',\n"
            '      ]\n'
            '    end\n',
            1,
        )
    write(pod, x)
    print('改好 Podfile（有插件还不支持 Swift Package Manager）')
