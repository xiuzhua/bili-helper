"""把本地 APK 发到 GitHub Release（令牌从 ~/.git-credentials 读，不打印）。
用法：
  python release.py <tag> <commit> <apk路径> <标题> <说明文件.md>
已存在的 Release / 同名附件会跳过，可以重复执行。
"""
import json, re, sys, pathlib, urllib.request, urllib.error, urllib.parse

sys.stdout.reconfigure(encoding='utf-8')
cred = pathlib.Path.home().joinpath('.git-credentials').read_text().strip().splitlines()
tok = next(m.group(2) for l in cred
           if (m := re.match(r'https://([^:]+):([^@]+)@github\.com', l)) and m.group(1) == 'xiuzhua')
API = 'https://api.github.com/repos/xiuzhua/bili-helper'
UP = 'https://uploads.github.com/repos/xiuzhua/bili-helper'
op = urllib.request.build_opener(urllib.request.ProxyHandler({'https': 'http://127.0.0.1:65532'}))
H = {'Authorization': 'Bearer ' + tok, 'Accept': 'application/vnd.github+json',
     'X-GitHub-Api-Version': '2022-11-28'}


def req(method, url, body=None, data=None, ctype=None, timeout=60):
    h = dict(H)
    if body is not None:
        data = json.dumps(body).encode()
        h['Content-Type'] = 'application/json'
    if ctype:
        h['Content-Type'] = ctype
    r = urllib.request.Request(url, method=method, headers=h, data=data)
    try:
        with op.open(r, timeout=timeout) as resp:
            return resp.status, json.loads(resp.read() or b'null')
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode(errors='replace')[:300]


tag, commit, apk, title, notes = sys.argv[1:6]
apk = pathlib.Path(apk)
st, rel = req('GET', f'{API}/releases/tags/{tag}')
if st == 404:
    st, rel = req('POST', f'{API}/releases', {
        'tag_name': tag, 'target_commitish': commit, 'name': title,
        'body': pathlib.Path(notes).read_text(encoding='utf-8'),
        'draft': False, 'prerelease': False, 'make_latest': 'true'})
    print('创建 Release', tag, st)
    if st >= 300:
        print(rel); sys.exit(1)
else:
    print('Release 已存在', tag, st)

name = f'bili-helper-{tag}.apk'
if any(a['name'] == name for a in rel.get('assets', [])):
    print('附件已存在，跳过', name)
else:
    st, a = req('POST', f'{UP}/releases/{rel["id"]}/assets?name={urllib.parse.quote(name)}',
                data=apk.read_bytes(), ctype='application/vnd.android.package-archive', timeout=900)
    print('上传', name, st, a.get('size') if isinstance(a, dict) else a)
print(rel['html_url'])
