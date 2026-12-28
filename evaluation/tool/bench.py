"""Two native Flutter processes. Only the invitation travels via the private harness."""
import hashlib
import ipaddress
import json
import os
from pathlib import Path
import queue
import random
import re
import shlex
import subprocess as sp
import sys
import threading
import time
import uuid

ROOT = Path(__file__).resolve().parents[1]
WINDOWS = sys.platform == "win32"
WIN = ROOT / "build/windows/x64/runner/Release/uft_evaluation.exe"
LINUX = "build/linux/x64/release/bundle/uft_evaluation"
FOLDER = ROOT / "run"
FOLDER.mkdir(exist_ok=True)
TAG = sys.argv[1]
assert re.fullmatch(r'[a-z0-9_-]+', TAG)
REMOTE = os.environ.get("UFT_REMOTE", str(ROOT))
if WINDOWS:
    assert re.fullmatch(r'/tmp/uft-rtc-[a-zA-Z0-9]+/evaluation', REMOTE)
    SSH = ["ssh.exe", "-T", "-o", "StrictHostKeyChecking=yes",
           "-o", "ConnectTimeout=10", "-o", "NumberOfPasswordPrompts=1",
           "-o", "PreferredAuthentications=password", "-o", "LogLevel=ERROR",
           "-o", "UserKnownHostsFile="+os.environ["UFT_HOSTFILE"], os.environ["UFT_PEER"]]

def local_fixture(path, size):
    path.mkdir(parents=True,exist_ok=True)
    block = random.Random(2843).randbytes(1_000_000)
    h = hashlib.sha256()
    with (path / "fixture.bin").open("xb") as output:
        for _ in range(size//len(block)):
            output.write(block)
            h.update(block)
    return h.hexdigest()

def remote(command):
    run = sp.run(SSH+["cd "+REMOTE+" && "+command], stdout=sp.PIPE,stderr=sp.DEVNULL,timeout=180)
    if run.returncode: raise RuntimeError("Remote helper failed")
    return run.stdout.decode().strip()

def prepare(leaf,size,second):
    if second and WINDOWS:
        return remote("python3 -I -B tool/bench.py prep "+leaf+" "+str(size))
    return local_fixture(FOLDER/leaf,size)

def cleanup(leaf,second):
    if second and WINDOWS:
        remote("python3 -I -B tool/bench.py clean "+leaf)
        return
    path = FOLDER/leaf
    if not path.exists(): return
    if path.resolve().parent != FOLDER.resolve() or not re.fullmatch('[0-9a-f]{32}',leaf):
        raise ValueError("Unexpected fixture path")
    for child in list(path.iterdir()):
        if child.name.startswith("Transfer-") and child.is_dir() and not child.is_symlink():
            for file in child.iterdir():
                if file.name=="fixture.bin" or file.name.endswith(".part") or file.name==".partial":
                    file.unlink()
            child.rmdir()
        elif child.name=="fixture.bin":
            child.unlink()
    path.rmdir()

if TAG in ("prep","clean"):
    assert re.fullmatch("[0-9a-f]{32}",sys.argv[2])
    if TAG=="prep":
        print(local_fixture(FOLDER/sys.argv[2],int(sys.argv[3])))
    else:
        cleanup(sys.argv[2],False)
    sys.exit(0)

if WINDOWS:
    connection=remote('printf "%s" "$SSH_CONNECTION"').split()
    ADDR=[connection[0],connection[2]]
else:
    ADDR=["192.168.202.4","192.168.202.5"]
assert all(ipaddress.ip_address(addr).is_private for addr in ADDR)

def launch(index):
    if WINDOWS:
        cmd=SSH+["cd "+REMOTE+" && xvfb-run -a "+LINUX] if index else [str(WIN)]
    else:
        cmd=(["nsenter","-t",os.environ["UFT_PEER_NS"],"-n"] if index else []) + [str(ROOT / LINUX)]
    return sp.Popen(cmd,stdin=sp.PIPE,stdout=sp.PIPE,stderr=sp.DEVNULL,bufsize=0,
                    creationflags=sp.CREATE_NO_WINDOW if WINDOWS else 0)

def listen(proc,who,events):
    for line in proc.stdout:
        if line.startswith(b'@uft '):
            _,what,value=line.decode().split(" ",2)
            events.put((who,what,json.loads(value)))
    events.put((who,"exit",proc.wait()))

def record(event):
    print(json.dumps(event,separators=(',',':')),flush=True)

def run(case):
    protocol,direction,mb,mode=case.split(':')
    assert protocol in ('rtc','https','https-auto') and direction in ('f','r') and mode in ('ok','cancel')
    size=int(mb)*1000000
    reverse=direction=='r'
    if not 1_000_000 <= size <= 1_000_000_000:
        raise ValueError('Use fixtures from 1 MB to 1 GB')
    sender,receiver=uuid.uuid4().hex,uuid.uuid4().hex
    processes={}
    events=queue.Queue()
    results={}
    record(['begin',case,int(time.time())])
    try:
        digest=prepare(sender,size,reverse)
        for role,idx,leaf in [('send',int(reverse),sender),('receive',int(not reverse),receiver)]:
            proc=launch(idx)
            processes[role]=proc
            threading.Thread(target=listen,args=(proc,role,events),daemon=True).start()
            folder=REMOTE+"/run/"+leaf if idx and WINDOWS else str(FOLDER/leaf)
            config=dict(local=ADDR[idx],peer=ADDR[1-idx],folder=folder,protocol=protocol,
                        size=size,role=role,cancel=mode=='cancel')
            proc.stdin.write((json.dumps(config)+"\n").encode())
        exits={}
        while len(exits)<2:
            who,what,val=events.get(timeout=200)
            if what=='invite':
                assert who=='send' and len(val)<2048
                processes['receive'].stdin.write((val+'\n').encode())
                record(['ready',case])
            elif what=='result':
                results[who]=val
                record(['metrics',case,who,val])
            elif what=='exit':
                exits[who]=val
                if val!=0 or who not in results:
                    record(['unexpected_exit',case,who,val])
                    raise RuntimeError('No result')
            elif what in ('error','stalled'):
                record([what,case,who,val])
                raise RuntimeError('Peer failed')
            elif what=='tick' and who=='receive':
                record(['tick',case,*val])
        for role in results:
            assert results[role]['digest']==digest
            assert results[role]['outcome']==('completed' if mode=='ok' else 'cancelled')
            if mode=='ok': assert results[role]['bytes']==size
        if protocol != 'rtc' and mode == 'ok':
            expected = 3 if protocol == 'https-auto' and size > 50_000_000 else 1
            assert results['send']['peakDownloads'] == expected
        record(['pass',case,int(time.time())])
    finally:
        for proc in processes.values():
            if proc.poll() is None:
                proc.terminate()
                proc.wait(timeout=10)
        cleanup(sender,reverse)
        cleanup(receiver,not reverse)

for item in sys.argv[2:]:
    try:
        run(item)
    except Exception as e:
        record(['failed',item,type(e).__name__])
        sys.exit(1)
