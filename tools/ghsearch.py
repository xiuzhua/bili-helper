"""GitHub 代码搜索 / 读文件（令牌不打印）
  python ghsearch.py search "<q>"
  python ghsearch.py raw owner/repo path [ref]
"""
import base64, json, re, sys, urllib.parse, urllib.request, pathlib

sys.stdout.reconfigure(encoding='utf-8')
cred = pathlib.Path(r'C:\Users\Administrator\.git-credentials').read_text().strip().splitlines()
tok = next(m.group(2) for l in cred
           if (m := re.match(r'https://([^:]+):([^@]+)@github\.com', l)) and m.group(1) == 'xiuzhua')
op = urllib.request.build_opener(urllib.request.ProxyHandler({'https': 'http://127.0.0.1:65532'}))
H = {'Authorization': 'Bearer ' + tok, 'Accept': 'application/vnd.github+json'}


def get(url):
    with op.open(urllib.request.Request(url, headers=H), timeout=60) as r:
        return json.loads(r.read())


if sys.argv[1] == 'search':
    d = get('https://api.github.com/search/code?per_page=20&q=' + urllib.parse.quote(sys.argv[2]))
    for it in d.get('items', []):
        print(it['repository']['full_name'], it['path'])
elif sys.argv[1] == 'raw':
    ref = sys.argv[4] if len(sys.argv) > 4 else ''
    d = get(f'https://api.github.com/repos/{sys.argv[2]}/contents/{sys.argv[3]}' + (f'?ref={ref}' if ref else ''))
    if isinstance(d, list):
        for x in d: print(x['type'], x['path'])
    else:
        print(base64.b64decode(d['content']).decode('utf-8', 'replace'))
