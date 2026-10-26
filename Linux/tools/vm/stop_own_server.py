#!/usr/bin/env python3
"""Stops the conversion server of this environment: the one that listens on its socket (OGURA_SOCKET, or
$XDG_RUNTIME_DIR/ogura/engine.sock, where the input methods look), found by the socket's peer credentials. A test stops
its own server so, and no other ogura-server of the user (a desktop session's, another test's). Nothing happens when
no server listens there.

    stop_own_server.py [KILL]      SIGTERM (the server writes its learning data and ends), or SIGKILL
"""
import os
import signal
import socket
import struct
import sys


def own_server():
    """The process id of the server listening on this environment's socket, or None"""
    path = os.environ.get("OGURA_SOCKET") or ""
    if not path and os.environ.get("XDG_RUNTIME_DIR"):
        path = os.path.join(os.environ["XDG_RUNTIME_DIR"], "ogura", "engine.sock")
    if not path:
        return None
    try:
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as connection:
            connection.connect(path)
            credentials = connection.getsockopt(socket.SOL_SOCKET, socket.SO_PEERCRED, struct.calcsize("3i"))
    except OSError:
        return None
    process, _, _ = struct.unpack("3i", credentials)
    return process


if __name__ == "__main__":
    server = own_server()
    if server is not None:
        os.kill(server, signal.SIGKILL if sys.argv[1:] == ["KILL"] else signal.SIGTERM)
