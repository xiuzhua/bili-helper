# 在 Mac 上开几台 iPhone 模拟器，装上编好的喵载，让 app_tour.dart 走一圈，把截图、日志、闪退记录收回来。
#   python3 integration_test_ios/sim_run.py --app build/ios/iphonesimulator/Runner.app --out tour
# 只用 Python 自带的库和 Xcode 的 simctl。有一台没走完、有一样没过，最后就报错（图和日志照样都在）。
import argparse
import http.server
import json
import pathlib
import re
import shutil
import subprocess
import sys
import threading
import time
import urllib.parse

BUNDLE = 'com.xiuzhu.biliHelper'
PORT = 8793
here = pathlib.Path(__file__).resolve().parent

# 每种屏幕按顺序挑第一个这台 Mac 上有的
KINDS = {
    'island': ['iPhone 18 Pro', 'iPhone 17 Pro', 'iPhone 17', 'iPhone 16 Pro', 'iPhone 16'],
    'small': ['iPhone SE (3rd generation)', 'iPhone 17e', 'iPhone 16e', 'iPhone 13 mini'],
    'ipad': ['iPad mini (A17 Pro)', 'iPad mini (A20 Pro)', 'iPad (A16)', 'iPad (10th generation)'],
}


def simctl(*a, timeout=120, check=True):
    r = subprocess.run(
        ['xcrun', 'simctl', *a], capture_output=True, text=True, timeout=timeout
    )
    if check and r.returncode:
        raise RuntimeError(f'simctl {" ".join(a)}：{r.stderr.strip() or r.stdout.strip()}')
    return r.stdout


def create(kind):
    """新建一台模拟器，返回（编号, 名字）"""
    d = json.loads(simctl('list', '-j', 'runtimes', 'devicetypes'))
    ios = [r for r in d['runtimes'] if r.get('isAvailable') and r.get('platform') == 'iOS']
    ios.sort(key=lambda r: [int(x) for x in re.findall(r'\d+', r['version'])], reverse=True)
    types = {t['name']: t['identifier'] for t in d['devicetypes']}
    for name in KINDS[kind]:
        if name not in types:
            continue
        for r in ios:
            can = {t['identifier'] for t in r.get('supportedDeviceTypes', [])}
            if can and types[name] not in can:
                continue
            try:
                got = simctl('create', f'miao-{kind}', types[name], r['identifier']).strip()
                return got, f'{name}，iOS {r["version"]}'
            except RuntimeError as e:
                print(e, flush=True)
    raise RuntimeError(f'这台 Mac 上没有合适的模拟器：{KINDS[kind]}')


class Tour:
    def __init__(self, udid, out):
        self.udid, self.out = udid, out
        self.mode = 'tour'
        self.result = None
        self.done = threading.Event()
        self.log = (out / 'tour.log').open('a', encoding='utf-8')
        self.lock = threading.Lock()

    def say(self, s):
        with self.lock:
            line = f'{time.strftime("%H:%M:%S")} {s}'
            print(line, flush=True)
            self.log.write(line + '\n')
            self.log.flush()

    def shot(self, name):
        p = self.out / (re.sub(r'[/\\:\s]+', ' ', name) + '.png')
        simctl('io', self.udid, 'screenshot', '--type=png', str(p), timeout=40)

    def handle(self, path, q, body):
        """返回要回给喵载的内容；None = 没有这个地址"""
        if path == '/mode':
            return self.mode.encode()
        if path == '/log':
            self.say(body.decode('utf-8', 'replace'))
        elif path == '/shot':
            self.shot(q['name'])
        elif path == '/ui':
            for k, v in q.items():
                simctl('ui', self.udid, k, v)
        elif path == '/paste':
            subprocess.run(
                ['xcrun', 'simctl', 'pbcopy', self.udid],
                input=q['s'].encode(),
                timeout=30,
                check=True,
            )
        elif path == '/openurl':
            simctl('openurl', self.udid, q['u'])
        elif path == '/away':
            # 立刻回话：喵载到了后台就没法等了
            threading.Thread(target=self.away, daemon=True).start()
        elif path == '/done':
            self.result = json.loads(body)
            self.done.set()
        elif path == '/f/icon.png':
            return (here.parent / 'branding/icon_1024.png').read_bytes()
        elif path.startswith('/f/'):
            p = here / 'media' / pathlib.PurePosixPath(path).name
            return p.read_bytes() if p.is_file() else None
        else:
            return None
        return b'ok'

    def away(self):
        try:
            simctl('launch', self.udid, 'com.apple.Preferences')
            time.sleep(6)
            simctl('launch', self.udid, BUNDLE)
        except Exception as e:
            self.say(f'切出去没成：{e}')


current = None


class Handler(http.server.BaseHTTPRequestHandler):
    def serve(self):
        u = urllib.parse.urlsplit(self.path)
        q = dict(urllib.parse.parse_qsl(u.query))
        body = self.rfile.read(int(self.headers.get('Content-Length') or 0))
        try:
            b = current.handle(urllib.parse.unquote(u.path), q, body)
            code = 200 if b is not None else 404
        except Exception as e:
            current.say(f'{u.path} 出错：{e}')
            b, code = str(e).encode(), 500
        try:
            self.send_response(code)
            self.send_header('Content-Length', str(len(b or b'')))
            self.end_headers()
            self.wfile.write(b or b'')
        except OSError:
            pass  # 喵载那边先挂了

    do_GET = do_POST = serve

    def log_message(self, *a):
        pass


def crashes(since, out):
    """这段时间里新出来的闪退记录"""
    n = 0
    d = pathlib.Path.home() / 'Library/Logs/DiagnosticReports'
    for p in d.glob('Runner*'):
        if p.is_file() and p.stat().st_mtime >= since:
            shutil.copy(p, out / p.name)
            n += 1
    return n


def launch(udid, out, name):
    f = (out / name).open('wb')
    return subprocess.Popen(
        ['xcrun', 'simctl', 'launch', '--console', '--terminate-running-process', udid, BUNDLE],
        stdout=f,
        stderr=subprocess.STDOUT,
        stdin=subprocess.DEVNULL,
    )


def run(kind, app, root, limit):
    """走一台。返回没过的清单"""
    global current
    out = root / kind
    out.mkdir(parents=True, exist_ok=True)
    began = time.time()
    udid, what = create(kind)
    t = current = Tour(udid, out)
    bad, app_p, log_p = [], None, None
    try:
        t.say(f'{kind}：{what}')
        simctl('boot', udid)
        subprocess.run(['xcrun', 'simctl', 'bootstatus', udid, '-b'], timeout=600, check=True)
        simctl('status_bar', udid, 'override', '--time', '9:41', check=False)
        simctl('install', udid, str(app), timeout=300)
        simctl('privacy', udid, 'grant', 'photos-add', BUNDLE)
        log_p = subprocess.Popen(
            ['xcrun', 'simctl', 'spawn', udid, 'log', 'stream', '--style', 'compact']
            + ['--predicate', 'process == "Runner"'],
            stdout=(out / 'system.log').open('wb'),
            stderr=subprocess.STDOUT,
        )
        app_p = launch(udid, out, 'app.log')
        end = time.time() + limit
        while not t.done.wait(2):
            if app_p.poll() is not None:
                bad.append('走到一半喵载自己没了（多半是闪退，看 .ips 和 app.log）')
                break
            if time.time() > end:
                bad.append(f'{limit} 秒没走完')
                break
        if t.result:
            bad += t.result['bad']
            for x in t.result['notes']:
                t.say(f'△ {x}')
        try:
            t.shot('99-最后')
        except Exception as e:
            t.say(f'最后一张没截到：{e}')
        # 关掉再打开一次：存下来的东西读得回来，不闪退
        if t.result:
            simctl('terminate', udid, BUNDLE, check=False)
            time.sleep(2)
            t.mode = 'again'
            app_p = launch(udid, out, 'app-第二次.log')
            time.sleep(12)
            if app_p.poll() is not None:
                bad.append('关掉再打开，起不来')
            t.shot('99-第二次打开')
        # 喵载自己记的闪退、日志
        box = simctl('get_app_container', udid, BUNDLE, 'data', check=False).strip()
        if box:
            for p in pathlib.Path(box).rglob('crash.log'):
                shutil.copy(p, out / '喵载记的错误.log')
    except Exception as e:
        bad.append(f'模拟器这边出错：{e}')
    finally:
        for p in (app_p, log_p):
            if p and p.poll() is None:
                p.terminate()
        simctl('shutdown', udid, check=False)
        time.sleep(3)  # 闪退记录写得慢一点
        n = crashes(began, out)
        if n:
            bad.append(f'有 {n} 份闪退记录')
        for x in bad:
            t.say(f'✗ {x}')
        t.say(f'{kind} 走完：{"没问题" if not bad else f"{len(bad)} 处没过"}')
        simctl('delete', udid, check=False)
    return bad


def main():
    a = argparse.ArgumentParser()
    a.add_argument('--app', required=True, type=pathlib.Path)
    a.add_argument('--out', default='tour', type=pathlib.Path)
    a.add_argument('--kinds', default='island,small,ipad')
    a.add_argument('--limit', default=900, type=int, help='每台最多走多少秒')
    o = a.parse_args()
    o.out.mkdir(parents=True, exist_ok=True)
    srv = http.server.ThreadingHTTPServer(('127.0.0.1', PORT), Handler)
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    bad = {k: run(k, o.app.resolve(), o.out, o.limit) for k in o.kinds.split(',')}
    (o.out / 'result.json').write_text(
        json.dumps(bad, ensure_ascii=False, indent=1), encoding='utf-8'
    )
    for k, l in bad.items():
        for x in l:
            # GitHub 的网页上直接看得到
            print('::error title=' + k + '::' + x.replace('\n', ' ')[:300], flush=True)
    sys.exit(1 if any(bad.values()) else 0)


if __name__ == '__main__':
    main()
