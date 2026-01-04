#!/usr/bin/env python3
import json
import socket
import struct
import sys


def send_json(sock_path: str, payload: dict) -> str:
    body = json.dumps(payload, ensure_ascii=False).encode("utf-8")
    msg = struct.pack("<I", len(body)) + body

    sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    sock.connect(sock_path)
    sock.sendall(msg)

    length_data = sock.recv(4)
    length = struct.unpack("<I", length_data)[0]
    resp = b""
    while len(resp) < length:
        chunk = sock.recv(length - len(resp))
        if not chunk:
            break
        resp += chunk
    sock.close()
    return resp.decode("utf-8")


def main() -> int:
    sock_path = (sys.argv[1] if len(sys.argv) > 1 else None) or "/tmp/azookeyd.sock"

    cases = [
        # {
        #     "input": "わたしのなまえはあそうたろうです",
        #     "context": "あなたが好きなアニメはなんですか？",
        #     "zenzai": {"weight": "/path/to/model.gguf", "version": 3},
        # },
        {"input": "わたしのなまえはあそうたろうです"},
    ]

    for payload in cases:
        raw = send_json(sock_path, payload)
        parsed = json.loads(raw)
        print(json.dumps(parsed, ensure_ascii=False, indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
