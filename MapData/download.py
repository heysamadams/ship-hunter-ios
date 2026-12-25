"""Big files in parallel pieces, with retries. python3 -I download.py <address> <file, or - for the standard output>"""
import sys, subprocess, time, concurrent.futures as cf
from collections import deque
url, out = sys.argv[1:3]
size = int([l for l in subprocess.run(['curl', '-sSIL', url], capture_output=True, text=True, check=True).stdout.lower().splitlines() if l.startswith('content-length')][-1].split(':')[1])
STEP = 48 << 20
def get(a):
    b = min(size, a + STEP) - 1
    for t in range(10):
        r = subprocess.run(['curl', '-sSLf', '-m', '300', '-r', f'{a}-{b}', url], capture_output=True)
        if r.returncode == 0 and len(r.stdout) == b - a + 1: return r.stdout
        time.sleep(2 * t)
    raise SystemExit(f'piece at {a} failed')
f = sys.stdout.buffer if out == '-' else open(out, 'wb')
with cf.ThreadPoolExecutor(8) as ex:
    q = deque()
    for a in range(0, size, STEP):
        q.append(ex.submit(get, a))
        if len(q) >= 12: f.write(q.popleft().result())
    while q: f.write(q.popleft().result())
f.close()
