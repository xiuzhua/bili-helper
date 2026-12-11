import base64, json, re, sys, urllib.request, urllib.error, pathlib
from nacl import encoding, public

# keystore 目录不在仓库里：从脚本位置往上找（工作区/keystore/bili.jks）
ROOT = next(p for p in pathlib.Path(__file__).resolve().parents if (p / 'keystore' / 'bili.jks').exists())
cred = pathlib.Path(r'C:\Users\Administrator\.git-credentials').read_text().strip().splitlines()
tok = None
for l in cred:
    m = re.match(r'https://([^:]+):([^@]+)@github\.com', l)
    if m and m.group(1) == 'xiuzhua':
        tok = m.group(2)
assert tok, 'no token'
pw = None
for l in (ROOT / 'keystore' / '密码-勿外传.txt').read_text(encoding='utf-8').splitlines():
    if l.startswith('密码'):
        pw = re.split(r'[:：]', l, maxsplit=1)[1].strip()
assert pw, 'no pw'
ks = base64.b64encode((ROOT / 'keystore' / 'bili.jks').read_bytes()).decode()

op = urllib.request.build_opener(urllib.request.ProxyHandler({'https': 'http://127.0.0.1:65532'}))
H = {'Authorization': 'Bearer ' + tok, 'Accept': 'application/vnd.github+json',
     'X-GitHub-Api-Version': '2022-11-28'}


def req(method, url, body=None):
    r = urllib.request.Request(url, method=method, headers=H,
                               data=None if body is None else json.dumps(body).encode())
    try:
        with op.open(r, timeout=30) as resp:
            return resp.status, resp.read().decode()
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode()


base = 'https://api.github.com/repos/xiuzhua/bili-helper/actions/secrets'
st, b = req('GET', base + '/public-key')
print('public-key', st)
if st != 200:
    print(b[:300])
    sys.exit(1)
k = json.loads(b)
box = public.SealedBox(public.PublicKey(k['key'].encode(), encoding.Base64Encoder()))
for name, val in [('KEYSTORE_BASE64', ks), ('KEYSTORE_PASSWORD', pw)]:
    enc = base64.b64encode(box.encrypt(val.encode())).decode()
    st, b = req('PUT', f'{base}/{name}', {'encrypted_value': enc, 'key_id': k['key_id']})
    print(name, st, b[:200] if st >= 300 else 'ok')
