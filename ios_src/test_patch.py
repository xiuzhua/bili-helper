# 在电脑上检查 patch.py（不用 Mac）：python3 ios_src/test_patch.py <flutter_tools/templates 的路径>
# 拿 Flutter 仓库里的模板拼一个和 flutter create 一样的 ios 文件夹，跑两遍，看改得对不对、两遍是不是一样
import json
import pathlib
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
import xml.dom.minidom

here = pathlib.Path(__file__).resolve().parent
tmpl = pathlib.Path(sys.argv[1]).resolve()


def render(s, spm):
    """模板里的 {{#开关}}…{{/开关}} 和 {{名字}}"""
    on = {'withSwiftPackageManager': spm}
    while True:
        m = re.search(r'[ \t]*\{\{([#^])(\w+)\}\}\n(.*?)[ \t]*\{\{/\2\}\}\n', s, re.S)
        if not m:
            break
        keep = on.get(m[2], False) == (m[1] == '#')
        s = s[: m.start()] + (m[3] if keep else '') + s[m.end() :]
    for k, v in {
        'titleCaseProjectName': 'Bili Helper',
        'projectName': 'bili_helper',
        'iosIdentifier': 'com.xiuzhu.biliHelper',
    }.items():
        s = s.replace('{{' + k + '}}', v)
    if '{{' in s:
        raise SystemExit('模板里还有没填的：' + s[s.index('{{') :][:60])
    return s


def make(root, spm):
    src = tmpl / 'app/ios.tmpl'
    for p in src.rglob('*'):
        if p.is_dir():
            continue
        q = root / 'ios' / p.relative_to(src)
        q.parent.mkdir(parents=True, exist_ok=True)
        if p.name.endswith('.img.tmpl'):  # 真的图片在另一个包里，这里放个空的占位
            q.with_name(p.name[: -len('.img.tmpl')]).write_bytes(b'')
        elif p.suffix == '.tmpl':
            q.with_suffix('').write_text(render(p.read_text('utf-8'), spm), encoding='utf-8')
        else:
            shutil.copy(p, q)
    if not spm:
        shutil.copy(tmpl / 'cocoapods/Podfile-ios', root / 'ios/Podfile')


# ---------------- 一个小小的工程文件解析器：能整个读下来，才说明括号、分号没写坏 ----------------

TOKEN = re.compile(r'\s+|/\*.*?\*/|//[^\n]*|("(?:[^"\\]|\\.)*"|[\w./$:@-]+|[{}()=;,])', re.S)


def parse(s):
    toks, i = [], 0
    while i < len(s):
        m = TOKEN.match(s, i)
        assert m, '看不懂：' + s[i : i + 40]
        if m[1]:
            toks.append(m[1])
        i = m.end()
    pos = 0

    def eat(t=None):
        nonlocal pos
        v = toks[pos]
        assert t is None or v == t, f'应该是 {t}，实际 {v}：{toks[pos - 8 : pos + 4]}'
        pos += 1
        return v

    def value():
        t = toks[pos]
        if t == '{':
            eat()
            d = {}
            while toks[pos] != '}':
                k = eat()
                assert k not in d, f'重复的 {k}'
                eat('=')
                d[k] = value()
                eat(';')
            eat()
            return d
        if t == '(':
            eat()
            a = []
            while toks[pos] != ')':
                a.append(value())
                if toks[pos] != ')':
                    eat(',')
            eat()
            return a
        return eat().strip('"')

    out = value()
    assert pos == len(toks), '后面还有多的'
    return out


def snapshot(root):
    return {str(p.relative_to(root)): p.read_bytes() for p in root.rglob('*') if p.is_file()}


def check(root, spm):
    ios = root / 'ios'
    swifts = sorted(p.name for p in here.glob('*.swift'))
    o = parse((ios / 'Runner.xcodeproj/project.pbxproj').read_text('utf-8'))['objects']
    proj = next(v for v in o.values() if v['isa'] == 'PBXProject')
    assert proj['developmentRegion'] == 'zh-Hans' and 'zh-Hans' in proj['knownRegions']
    app = next(
        v for v in o.values() if v['isa'] == 'PBXNativeTarget' and v['name'] == 'Runner'
    )
    # 每个编号都指得到东西
    for v in o.values():
        if v['isa'] == 'PBXBuildFile':
            assert v.get('fileRef', v.get('productRef')) in o
        for k in ('children', 'files', 'buildPhases', 'targets'):
            assert all(x in o for x in v.get(k, []))
    src = [o[x] for x in app['buildPhases'] if o[x]['isa'] == 'PBXSourcesBuildPhase']
    built = [o[o[f]['fileRef']]['path'] for f in src[0]['files']]
    assert sorted(built) == sorted(swifts + ['GeneratedPluginRegistrant.m']), built
    group = next(v for v in o.values() if v['isa'] == 'PBXGroup' and v.get('path') == 'Runner')
    shown = [o[x].get('path') for x in group['children']]
    for n in swifts:
        assert shown.count(n) == 1 and (ios / 'Runner' / n).is_file(), n
    vers = [
        v['buildSettings'].get('IPHONEOS_DEPLOYMENT_TARGET')
        for v in o.values()
        if v['isa'] == 'XCBuildConfiguration'
    ]
    assert set(vers) - {None} == {'15.0'}, vers
    ids = {
        v['buildSettings'].get('PRODUCT_BUNDLE_IDENTIFIER')
        for v in o.values()
        if v['isa'] == 'XCBuildConfiguration'
    }
    assert ids - {None} == {'com.xiuzhu.biliHelper', 'com.xiuzhu.biliHelper.RunnerTests'}, ids
    assert ('packageProductDependencies' in app) == spm

    d = plistlib.loads((ios / 'Runner/Info.plist').read_bytes())
    assert d['CFBundleDisplayName'] == '喵载' and d['CFBundleDevelopmentRegion'] == 'zh-Hans'
    assert d['CFBundleIdentifier'] == '$(PRODUCT_BUNDLE_IDENTIFIER)'
    assert d['CFBundleURLTypes'][0]['CFBundleURLSchemes'] == ['miaozai']
    assert d['NSAppTransportSecurity'] == {'NSAllowsArbitraryLoads': True}
    assert d['UIBackgroundModes'] == ['audio'] and d['UIFileSharingEnabled'] is True
    assert d['LSSupportsOpeningDocumentsInPlace'] is True
    assert d['ITSAppUsesNonExemptEncryption'] is False
    assert d['LSApplicationQueriesSchemes'] == ['bilibili']
    assert 'NSMicrophoneUsageDescription' not in d
    for k in ('NSCameraUsageDescription', 'NSPhotoLibraryAddUsageDescription'):
        assert d[k]
    scene = d['UIApplicationSceneManifest']['UISceneConfigurations']
    role = scene['UIWindowSceneSessionRoleApplication'][0]
    assert role['UISceneDelegateClassName'] == '$(PRODUCT_MODULE_NAME).SceneDelegate'
    assert len(d['UISupportedInterfaceOrientations']) == 3
    assert len(d['UISupportedInterfaceOrientations~ipad']) == 4

    icons = ios / 'Runner/Assets.xcassets/AppIcon.appiconset'
    c = json.loads((icons / 'Contents.json').read_text('utf-8'))
    assert [p.name for p in icons.glob('*.png')] == [c['images'][0]['filename']]
    png = (icons / 'icon.png').read_bytes()
    assert png[16:26] == bytes([0, 0, 4, 0, 0, 0, 4, 0, 8, 2]), '图标要 1024、没有透明'
    json.loads((ios / 'Runner/Assets.xcassets/LaunchBg.colorset/Contents.json').read_text())
    for n in ('LaunchScreen', 'Main'):
        x = xml.dom.minidom.parse(str(ios / f'Runner/Base.lproj/{n}.storyboard'))
        named = [e.getAttribute('name') for e in x.getElementsByTagName('namedColor')]
        used = [e.getAttribute('name') for e in x.getElementsByTagName('color')]
        assert named == ['LaunchBg'] and used.count('LaunchBg') == 1
        assert len(x.getElementsByTagName('resources')) == 1
    if not spm:
        pod = (ios / 'Podfile').read_text('utf-8')
        assert pod.count('PERMISSION_CAMERA=1') == 1 and "\nplatform :ios, '15.0'" in pod


for spm in (True, False):
    with tempfile.TemporaryDirectory() as t:
        root = pathlib.Path(t)
        make(root, spm)
        run = [sys.executable, str(here / 'patch.py')]
        subprocess.run(run, cwd=root, check=True, stdout=subprocess.DEVNULL)
        check(root, spm)
        one = snapshot(root)
        subprocess.run(run, cwd=root, check=True, stdout=subprocess.DEVNULL)
        assert snapshot(root) == one, '跑两遍和跑一遍不一样'
        check(root, spm)
        print('好了：', 'Swift Package Manager' if spm else 'CocoaPods')
