#!/usr/bin/env python3
"""Маленький WebDAV-сервер для проверок: раздаёт папку, как это делают Apache и Nextcloud.

Важны две его повадки из RFC 4918: DELETE для папки сносит всё дерево, а MOVE с
«Overwrite: T» сначала стирает то, что лежит под новым именем.

Запуск: webdav_test_server.py ПАПКА — порт печатается первой строкой.
"""
import os
import shutil
import sys
import urllib.parse
from email.utils import formatdate
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from xml.sax.saxutils import escape

ROOT = os.path.realpath(sys.argv[1])


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *args):
        pass

    def local(self, url):
        path = urllib.parse.unquote(urllib.parse.urlsplit(url).path).strip("/")
        full = os.path.normpath(os.path.join(ROOT, path))
        assert full == ROOT or full.startswith(ROOT + os.sep)
        return full

    def reply(self, status, body=b"", kind="application/xml"):
        self.send_response(status)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def body(self):
        return self.rfile.read(int(self.headers.get("Content-Length") or 0))

    def entry(self, full):
        is_dir = os.path.isdir(full)
        href = "/" + urllib.parse.quote(os.path.relpath(full, ROOT)) + ("/" if is_dir else "")
        size = "" if is_dir else f"<d:getcontentlength>{os.path.getsize(full)}</d:getcontentlength>"
        return (f"<d:response><d:href>{href}</d:href><d:propstat><d:prop>"
                f"<d:displayname>{escape(os.path.basename(full))}</d:displayname>"
                f"<d:resourcetype>{'<d:collection/>' if is_dir else ''}</d:resourcetype>{size}"
                f"<d:getlastmodified>{formatdate(os.path.getmtime(full), usegmt=True)}</d:getlastmodified>"
                "</d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>")

    def do_PROPFIND(self):
        self.body()
        full = self.local(self.path)
        if not os.path.exists(full):
            return self.reply(404)
        items = [full]
        if self.headers.get("Depth") == "1" and os.path.isdir(full):
            items += [os.path.join(full, name) for name in sorted(os.listdir(full))]
        xml = ('<?xml version="1.0" encoding="utf-8"?><d:multistatus xmlns:d="DAV:">'
               + "".join(map(self.entry, items)) + "</d:multistatus>")
        self.reply(207, xml.encode())

    def do_DELETE(self):
        full = self.local(self.path)
        if not os.path.exists(full):
            return self.reply(404)
        shutil.rmtree(full) if os.path.isdir(full) else os.remove(full)
        self.reply(204)

    def do_MOVE(self):
        source, target = self.local(self.path), self.local(self.headers["Destination"])
        if not os.path.exists(source):
            return self.reply(404)
        occupied = os.path.exists(target)
        if occupied:
            if self.headers.get("Overwrite", "T") == "F":
                return self.reply(412)
            shutil.rmtree(target) if os.path.isdir(target) else os.remove(target)
        os.rename(source, target)
        self.reply(204 if occupied else 201)


server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
print(server.server_address[1], flush=True)
server.serve_forever()
