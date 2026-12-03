#!/usr/bin/env python3
"""Loopback-only CONNECT proxy so Bionic tools can use the runner's DNS."""

import argparse
import base64
import os
import socket
import socketserver
import threading
from urllib.parse import unquote, urlsplit


def authority_host_port(authority, default_port):
    if authority.startswith("["):
        end = authority.find("]")
        if end < 0:
            raise ValueError("invalid IPv6 authority")
        host = authority[1:end]
        suffix = authority[end + 1 :]
        port = int(suffix[1:]) if suffix.startswith(":") else default_port
        return host, port
    host, separator, port = authority.rpartition(":")
    return (host, int(port)) if separator else (authority, default_port)


def relay(left, right):
    left.settimeout(120)
    right.settimeout(120)

    def pump(source, destination):
        try:
            while True:
                payload = source.recv(65536)
                if not payload:
                    break
                destination.sendall(payload)
        except OSError:
            pass
        finally:
            try:
                destination.shutdown(socket.SHUT_WR)
            except OSError:
                pass

    forward = threading.Thread(target=pump, args=(left, right), daemon=True)
    forward.start()
    pump(right, left)
    forward.join(timeout=2)


class ProxyHandler(socketserver.StreamRequestHandler):
    def open_tunnel(self, host, port):
        upstream_proxy = (
            os.environ.get("HTTPS_PROXY")
            or os.environ.get("https_proxy")
            or os.environ.get("ALL_PROXY")
            or os.environ.get("all_proxy")
        )
        if not upstream_proxy:
            return socket.create_connection((host, port), timeout=30), None

        proxy = urlsplit(upstream_proxy)
        if proxy.scheme != "http" or not proxy.hostname:
            raise OSError("only HTTP upstream proxies are supported")
        upstream = socket.create_connection((proxy.hostname, proxy.port or 80), timeout=30)
        authority = f"{host}:{port}"
        request = [f"CONNECT {authority} HTTP/1.1\r\n", f"Host: {authority}\r\n"]
        if proxy.username is not None:
            userpass = f"{unquote(proxy.username)}:{unquote(proxy.password or '')}".encode()
            token = base64.b64encode(userpass).decode("ascii")
            request.append(f"Proxy-Authorization: Basic {token}\r\n")
        request.append("Proxy-Connection: Keep-Alive\r\n\r\n")
        upstream.sendall("".join(request).encode("latin-1"))
        response = bytearray()
        with upstream.makefile("rb") as stream:
            while True:
                line = stream.readline(65536)
                if not line:
                    upstream.close()
                    raise OSError("upstream proxy closed the CONNECT request")
                response.extend(line)
                if line in (b"\r\n", b"\n"):
                    break
        status = bytes(response).split(b"\r\n", 1)[0]
        if b" 200 " not in status:
            upstream.close()
            raise OSError(status.decode("latin-1", "replace"))
        return upstream, bytes(response)

    def handle(self):
        request = self.rfile.readline(65536).decode("latin-1").strip()
        fields = request.split(" ", 2)
        if len(fields) != 3:
            return
        method, target, version = fields
        headers = []
        while True:
            line = self.rfile.readline(65536)
            if not line or line in (b"\r\n", b"\n"):
                break
            headers.append(line)

        if method.upper() == "CONNECT":
            try:
                host, port = authority_host_port(target, 443)
                upstream, response = self.open_tunnel(host, port)
            except (OSError, ValueError):
                self.wfile.write(b"HTTP/1.1 502 Bad Gateway\r\nConnection: close\r\n\r\n")
                self.wfile.flush()
                return
            with upstream:
                self.wfile.write(response or b"HTTP/1.1 200 Connection Established\r\n\r\n")
                self.wfile.flush()
                relay(self.connection, upstream)
            return

        # Also support plain HTTP requests for tools that use http_proxy.
        url = urlsplit(target)
        if method.upper() not in {"GET", "HEAD"} or url.scheme != "http" or not url.hostname:
            self.wfile.write(b"HTTP/1.1 501 Not Implemented\r\nConnection: close\r\n\r\n")
            self.wfile.flush()
            return
        try:
            upstream = socket.create_connection((url.hostname, url.port or 80), timeout=30)
        except OSError:
            self.wfile.write(b"HTTP/1.1 502 Bad Gateway\r\nConnection: close\r\n\r\n")
            self.wfile.flush()
            return
        path = url.path or "/"
        if url.query:
            path += "?" + url.query
        with upstream:
            upstream.sendall(f"{method} {path} {version}\r\n".encode("latin-1"))
            for header in headers:
                if not header.lower().startswith(b"proxy-connection:"):
                    upstream.sendall(header)
            upstream.sendall(b"Connection: close\r\n\r\n")
            relay(self.connection, upstream)


class ThreadingProxy(socketserver.ThreadingTCPServer):
    allow_reuse_address = True
    daemon_threads = True


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--port", type=int, required=True)
    args = parser.parse_args()
    with ThreadingProxy(("127.0.0.1", args.port), ProxyHandler) as server:
        server.serve_forever(poll_interval=0.5)


if __name__ == "__main__":
    main()
