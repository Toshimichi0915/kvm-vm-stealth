#!/usr/bin/env python3
import socket, json, sys, time, base64, os, re, subprocess
DOM=os.environ.get("DOM","win11-stealth"); URI=os.environ.get("LIBVIRT_URI","qemu:///system")
def socket_path():
    p=os.environ.get("GA_SOCKET")
    if p: return p
    xml=subprocess.run(["virsh","-c",URI,"dumpxml",DOM],capture_output=True,text=True,check=True).stdout
    m=re.search(r"<serial[^>]*type='unix'>\s*<source[^>]*path='([^']+)'",xml)
    if not m: sys.exit(f"ga.py: no unix serial socket in domain {DOM}")
    return m.group(1)
P=socket_path()
class GA:
    def __init__(self):
        self.s=socket.socket(socket.AF_UNIX); self.s.settimeout(300); self.s.connect(P); self.buf=b""
        # drain stale replies from abandoned connections
        self.s.settimeout(0.35)
        try:
            while True:
                d = self.s.recv(65536)
                if not d:
                    break
        except Exception:
            pass
        self.s.settimeout(300)
    def cmd(self, d):
        self.s.sendall((json.dumps(d)+"\n").encode())
        while True:
            while b"\n" not in self.buf:
                self.buf += self.s.recv(65536)
            line, self.buf = self.buf.split(b"\n",1)
            try:
                return json.loads(line)
            except Exception:
                continue

def upload(g, local, remote):
    import os
    for attempt in range(20):
        r = g.cmd({"execute":"guest-file-open","arguments":{"path":remote,"mode":"w"}})
        if "return" in r: break
        time.sleep(1)
    h = r["return"]
    with open(local,"rb") as f:
        while True:
            chunk = f.read(4096)
            if not chunk: break
            g.cmd({"execute":"guest-file-write","arguments":{"handle":h,"buf-b64":base64.b64encode(chunk).decode(),"count":len(chunk)}})
    g.cmd({"execute":"guest-file-close","arguments":{"handle":h}})
    time.sleep(1)
    return "uploaded"

def main():
    mode=sys.argv[1]
    if mode=="put":
        g=GA(); print(upload(g, sys.argv[2], sys.argv[3])); return
    g=GA()
    if mode=="exec":
        payload=json.dumps({"execute":"guest-exec","arguments":{"path":sys.argv[2],"arg":sys.argv[3:],"capture-output":True}})
        r=g.cmd(json.loads(payload)); pid=r["return"]["pid"]
        for _ in range(300):
            time.sleep(0.5)
            st=g.cmd({"execute":"guest-exec-status","arguments":{"pid":pid}})["return"]
            if st.get("exited") or "error" in st:
                sys.stdout.write(base64.b64decode(st.get("out-data","")).decode("utf-8","replace"))
                sys.stderr.write(base64.b64decode(st.get("err-data","")).decode("utf-8","replace"))
                sys.exit(st.get("exitcode",0))
        print("TIMEOUT"); sys.exit(1)
    elif mode=="read":
        g.cmd({"execute":"guest-exec","arguments":{"path":"cmd.exe","arg":["/c","icacls",sys.argv[2],"/grant","Everyone:F"],"capture-output":True}})
        import time as _t; _t.sleep(2)
        h=g.cmd({"execute":"guest-file-open","arguments":{"path":sys.argv[2],"mode":"r"}})["return"]
        out=b""
        while True:
            r=g.cmd({"execute":"guest-file-read","arguments":{"handle":h,"count":1048576}})["return"]
            out+=base64.b64decode(r.get("buf-b64",""))
            if r.get("eof") or "count" not in r: break
        g.cmd({"execute":"guest-file-close","arguments":{"handle":h}})
        sys.stdout.buffer.write(out)
    elif mode=="ping":
        print(g.cmd({"execute":"guest-ping"}))
main()
