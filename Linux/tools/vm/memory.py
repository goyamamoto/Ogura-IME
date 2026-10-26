#!/usr/bin/env python3
"""How much memory the server takes: right after its start, after some typing, and after a rest. Runs it in a folder of its
own (which stays), and ends it.

    memory.py <ogura-server>      (OGURA_RESOURCES and OGURA_BACKENDS for a build that is not installed)
"""
import json
import os
import socket
import struct
import subprocess
import sys
import tempfile
import time

place = tempfile.mkdtemp(prefix="ogura-memory.")
environment = dict(os.environ, XDG_RUNTIME_DIR=place, XDG_CONFIG_HOME=place + "/config", XDG_DATA_HOME=place + "/data")
server = subprocess.Popen([sys.argv[1]], env=environment, stderr=subprocess.DEVNULL)
connection = socket.socket(socket.AF_UNIX)
for _ in range(100):
    try:
        connection.connect(place + "/ogura/engine.sock")
        break
    except OSError:
        time.sleep(0.1)
count, pending = 0, b""


def ask(**request):
    global count, pending
    count += 1
    message = json.dumps(dict(request, id=count)).encode()
    connection.sendall(struct.pack("<I", len(message)) + message)
    while True:
        while len(pending) < 4 or len(pending) < 4 + struct.unpack("<I", pending[:4])[0]:
            pending += connection.recv(65536)
        length = struct.unpack("<I", pending[:4])[0]
        reply, pending = json.loads(pending[4:4 + length]), pending[4 + length:]
        if reply.get("id") == count:
            return reply


def say(when):
    fields = dict(line.split(":", 1) for line in open(f"/proc/{server.pid}/smaps_rollup").read().splitlines()[1:])
    anonymous, total = (int(fields[name].split()[0]) / 1024 for name in ("Anonymous", "Rss"))
    processor = sum(map(int, open(f"/proc/{server.pid}/stat").read().rsplit(")", 1)[1].split()[11:13])) / os.sysconf("SC_CLK_TCK")
    print(f"{when}: {total:.0f} MB, {anonymous:.0f} MB of them its own (the rest are files it reads); {processor:.1f} s of processor time so far")


ask(kind="hello", version=1)
say("started")
for sentence in ("kyouhagithubnipushsita", "gakushagashinriwotsuikyuusuru", "kaisatsudeunnchinnwoseisannsuru"):
    for key in sentence:
        ask(kind="key", context="x", key={"symbol": ord(key), "modifiers": 0, "isRepeat": False})
        time.sleep(0.1)
    time.sleep(2)
    print(" ", ask(kind="key", context="x", key={"symbol": 0xFF0D, "modifiers": 0, "isRepeat": False}).get("commits"))
say("after three sentences")
time.sleep(20)
say("20 seconds later")
server.terminate()
server.wait()
