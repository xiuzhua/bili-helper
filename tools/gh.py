"""小工具：查 xiuzhua/bili-helper 的 Actions 状态 / 日志 / 下载产物。令牌不打印。
用法：
  python gh.py runs              最近几次运行
  python gh.py jobs <run_id>     某次运行的步骤状态
  python gh.py log <job_id> [n]  某个 job 日志最后 n 行（默认 80）
  python gh.py art <run_id> <输出目录>  下载产物 zip 并解压
  python gh.py rels              列出 Release 和附件
"""
import io, json, re, sys, zipfile, urllib.request, urllib.error, pathlib

cred = pathlib.Path(r'C:\Users\Administrator\.git-credentials').read_text().strip().splitlines()
tok = next(m.group(2) for l in cred
           if (m := re.match(r'https://([^:]+):([^@]+)@github\.com', l)) and m.group(1) == 'xiuzhua')
REPO = 'https://api.github.com/repos/xiuzhua/bili-helper'
op = urllib.request.build_opener(urllib.request.ProxyHandler({'https': 'http://127.0.0.1:65532'}))
H = {'Authorization': 'Bearer ' + tok, 'Accept': 'application/vnd.github+json',
     'X-GitHub-Api-Version': '2022-11-28'}


class _NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *a, **k):
        return None


op_nr = urllib.request.build_opener(
    urllib.request.ProxyHandler({'https': 'http://127.0.0.1:65532'}), _NoRedirect)


def get(url, raw=False):
    r = urllib.request.Request(url if url.startswith('http') else REPO + url, headers=H)
    try:
        with op_nr.open(r, timeout=120) as resp:
            data = resp.read()
    except urllib.error.HTTPError as e:
        if e.code not in (301, 302, 303, 307, 308):
            raise
        # 跳到存储服务器的签名链接，不能再带令牌
        with op.open(e.headers['Location'], timeout=300) as resp:
            data = resp.read()
    return data if raw else json.loads(data)


cmd = sys.argv[1]
if cmd == 'runs':
    for r in get('/actions/runs?per_page=5')['workflow_runs']:
        print(r['id'], r['run_number'], r['status'], r['conclusion'], r['created_at'], r['head_commit']['message'][:40])
elif cmd == 'jobs':
    for j in get(f'/actions/runs/{sys.argv[2]}/jobs')['jobs']:
        print('JOB', j['id'], j['status'], j['conclusion'])
        for s in j['steps']:
            print('  ', s['number'], s['status'], s['conclusion'], s['name'])
elif cmd == 'log':
    n = int(sys.argv[3]) if len(sys.argv) > 3 else 80
    txt = get(f'/actions/jobs/{sys.argv[2]}/logs', raw=True).decode('utf-8', 'replace')
    lines = txt.splitlines()
    sys.stdout.reconfigure(encoding='utf-8')
    print('\n'.join(lines[-n:]))
elif cmd == 'rels':
    sys.stdout.reconfigure(encoding='utf-8')
    for r in get('/releases'):
        print(r['tag_name'], r['name'], [(a['name'], a['size']) for a in r['assets']])
    print('最新版 =', get('/releases/latest')['tag_name'])
elif cmd == 'art':
    arts = get(f'/actions/runs/{sys.argv[2]}/artifacts')['artifacts']
    out = pathlib.Path(sys.argv[3]); out.mkdir(parents=True, exist_ok=True)
    for a in arts:
        z = zipfile.ZipFile(io.BytesIO(get(a['archive_download_url'], raw=True)))
        z.extractall(out)
        print('解压', a['name'], z.namelist())
