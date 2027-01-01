import asyncio
import base64
import ctypes
import ctypes.wintypes as wintypes
import ipaddress
import json
import os
import re
import socket
import struct
import time
import urllib.parse
import urllib.request
from datetime import datetime
from mitmproxy import http, tcp, tls, udp
from mitmproxy.proxy import layer as mitm_layer
from mitmproxy.proxy import layers as mitm_layers
try:
    from mitmproxy.proxy.layers.tls import parse_client_hello as _parse_client_hello
except Exception:
    _parse_client_hello = None
import websockets

WS_HOST = "127.0.0.1"  # Security: loopback only, never 0.0.0.0
WS_PORT = 8765
MAX_BODY_CHARS = 2500
LOG_RETENTION_SECS = 24 * 60 * 60  # Keep rolling 24 hours on disk
RAW_THROTTLE_SECS = 0.35  # Aggregate high-rate raw TCP/UDP bursts cleanly

BASE_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LOG_DIR = os.path.join(BASE_DIR, "logs")
LOG_FILE = os.path.join(LOG_DIR, "events_24h.jsonl")

TEXT_MIME_HINTS = (
    "text/",
    "json",
    "xml",
    "javascript",
    "x-www-form-urlencoded",
    "graphql",
    "event-stream",
)

SENSITIVE_KEYS = {
    "authorization",
    "x-api-key",
    "api_key",
    "apikey",
    "cookie",
    "password",
    "passwd",
    "secret",
    "token",
    "access_token",
    "refresh_token",
    "at",
    "sid",
    "session",
}

TELEMETRY_HINTS = (
    "events.data.",
    "play.google.com",
    "client_streamz",
    "telemetry",
    "analytics",
    "metrics",
    "beacon",
    "sentry",
    "doubleclick",
    "googlesyndication",
    "adservice",
    "log_event",
    "/log",
    "/collect",
    "/g/collect",
    "vortex.data.microsoft",
    "browser.events",
)

AI_HINTS = (
    "api.anthropic.com",
    "claude.ai",
    "api.openai.com",
    "chatgpt.com",
    "gemini.google.com",
    "geminiweb-pa.clients6.google.com",
    "generativelanguage.googleapis.com",
    "copilot.microsoft.com",
)

CHAT_HINTS = (
    "whatsapp",
    "signal.org",
    "telegram",
    "discord",
    "slack.com",
    "teams.microsoft.com",
    "messenger.com",
)

SYNC_HINTS = (
    "signaler",
    "push.",
    "realtime",
    "heartbeat",
    "sync",
    "edge.microsoft.com",
)

MEDIA_HOST_HINTS = (
    "th.bing.com",
    "akamaized.net",
    "ytimg.com",
    "ggpht.com",
    "googleusercontent.com",
    "cloudfront.net",
    "gstatic.com",
)

# Desktop apps known to use strict TLS certificate pinning; passthrough TLS while logging metadata
KNOWN_PINNED_APPS = {
    "whatsapp.exe",
    "whatsapp.root.exe",
    "signal.exe",
    "telegram.exe",
}

PROCESS_LABELS = {
    "msedge.exe": "Edge",
    "msedgewebview2.exe": "Edge WebView",
    "chrome.exe": "Chrome",
    "firefox.exe": "Firefox",
    "brave.exe": "Brave",
    "opera.exe": "Opera",
    "claude.exe": "Claude",
    "python.exe": "Python",
    "python3.exe": "Python",
    "node.exe": "Node.js",
    "curl.exe": "curl",
    "code.exe": "VS Code",
    "discord.exe": "Discord",
    "whatsapp.exe": "WhatsApp",
    "whatsapp.root.exe": "WhatsApp",
    "telegram.exe": "Telegram",
    "signal.exe": "Signal",
    "slack.exe": "Slack",
    "teams.exe": "Teams",
    "ms-teams.exe": "Teams",
    "zoom.exe": "Zoom",
    "spotify.exe": "Spotify",
    "postman.exe": "Postman",
    "git.exe": "Git",
    "powershell.exe": "PowerShell",
    "pwsh.exe": "PowerShell",
    "onedrive.exe": "OneDrive",
    "svchost.exe": "Windows Service",
    "searchhost.exe": "Windows Search",
    "steam.exe": "Steam",
    "steamwebhelper.exe": "Steam",
}

SERVICE_RULES = (
    ("gemini", "Gemini"),
    ("generativelanguage.googleapis.com", "Gemini"),
    ("claude.ai", "Claude"),
    ("anthropic.com", "Claude"),
    ("chatgpt.com", "ChatGPT"),
    ("openai.com", "ChatGPT"),
    ("copilot.microsoft.com", "Copilot"),
    ("github.com", "GitHub"),
    ("githubusercontent.com", "GitHub"),
    ("youtube.com", "YouTube"),
    ("googlevideo.com", "YouTube"),
    ("ytimg.com", "YouTube"),
    ("whatsapp", "WhatsApp"),
    ("wa.me", "WhatsApp"),
    ("signal.org", "Signal"),
    ("instagram", "Instagram"),
    ("fbcdn.net", "Meta"),
    ("facebook.com", "Meta"),
    ("meta.com", "Meta"),
    ("discord", "Discord"),
    ("telegram", "Telegram"),
    ("slack.com", "Slack"),
    ("teams.microsoft.com", "Teams"),
    ("zoom.us", "Zoom"),
    ("spotify", "Spotify"),
    ("reddit.com", "Reddit"),
    ("stackoverflow.com", "StackOverflow"),
    ("bing.com", "Bing"),
    ("msn.com", "MSN"),
    ("cloud.microsoft", "Microsoft"),
    ("office.com", "Microsoft"),
    ("microsoft.com", "Microsoft"),
    ("accounts.google.com", "Google Auth"),
    ("play.google.com", "Google Play"),
    ("google.com", "Google"),
    ("google.co.", "Google"),
    ("googleapis.com", "Google"),
    ("gstatic.com", "Google"),
    ("cloudflare.com", "Cloudflare"),
    ("amazonaws.com", "AWS"),
    ("pypi.org", "PyPI"),
    ("npmjs.org", "npm"),
    ("steampowered.com", "Steam"),
    ("steamstatic.com", "Steam"),
)

MESSAGE_KEYS = ("content", "prompt", "message", "text", "query", "input", "output", "answer", "title")
B64_RE = re.compile(r"^[A-Za-z0-9+/=_-]{16,}$")


class WinProcessResolver:
    """Maps a local Windows TCP or UDP port -> real OS executable name (zero external deps)."""

    AF_INET = 2
    AF_INET6 = 23
    TCP_TABLE_OWNER_PID_ALL = 5
    UDP_TABLE_OWNER_PID = 1
    PROCESS_QUERY_LIMITED_INFORMATION = 0x1000

    def __init__(self):
        self.tcp_port_cache = {}
        self.udp_port_cache = {}
        self.pid_cache = {}
        self._ready = False
        if os.name == "nt":
            try:
                self._iphlpapi = ctypes.WinDLL("iphlpapi.dll")
                self._kernel32 = ctypes.WinDLL("kernel32.dll")
                self._ready = True
            except Exception:
                self._ready = False

    def _pid_to_exe(self, pid: int) -> str:
        if pid <= 4:
            return "system" if pid == 4 else ""
        now = time.monotonic()
        cached = self.pid_cache.get(pid)
        if cached and cached[1] > now:
            return cached[0]

        hproc = self._kernel32.OpenProcess(
            self.PROCESS_QUERY_LIMITED_INFORMATION, False, pid
        )
        if not hproc:
            return ""
        try:
            buf = ctypes.create_unicode_buffer(512)
            size = wintypes.DWORD(512)
            ok = self._kernel32.QueryFullProcessImageNameW(
                hproc, 0, buf, ctypes.byref(size)
            )
            exe = os.path.basename(buf.value).lower() if ok else ""
            self.pid_cache[pid] = (exe, now + 30.0)
            return exe
        finally:
            self._kernel32.CloseHandle(hproc)

    def _scan_table(self, is_udp: bool, family: int, row_size: int, port_offset: int, pid_offset: int, target_port: int) -> int:
        size = wintypes.DWORD(0)
        fn = self._iphlpapi.GetExtendedUdpTable if is_udp else self._iphlpapi.GetExtendedTcpTable
        table_cls = self.UDP_TABLE_OWNER_PID if is_udp else self.TCP_TABLE_OWNER_PID_ALL
        fn(None, ctypes.byref(size), False, family, table_cls, 0)
        if size.value < 4:
            return 0
        buf = (ctypes.c_ubyte * size.value)()
        ret = fn(buf, ctypes.byref(size), False, family, table_cls, 0)
        if ret != 0:
            return 0
        raw = bytes(buf)
        count = struct.unpack_from("<I", raw, 0)[0]
        offset = 4
        for _ in range(count):
            if offset + row_size > len(raw):
                break
            raw_port = struct.unpack_from("<I", raw, offset + port_offset)[0]
            local_port = socket.ntohs(raw_port & 0xFFFF)
            if local_port == target_port:
                return struct.unpack_from("<I", raw, offset + pid_offset)[0]
            offset += row_size
        return 0

    def resolve_port(self, port: int) -> str:
        if not self._ready or not port:
            return ""
        now = time.monotonic()
        cached = self.tcp_port_cache.get(port)
        if cached and cached[1] > now:
            return cached[0]

        pid = self._scan_table(False, self.AF_INET, 24, 8, 20, port)
        if not pid:
            pid = self._scan_table(False, self.AF_INET6, 56, 20, 52, port)
        exe = self._pid_to_exe(pid) if pid else ""
        if exe:
            self.tcp_port_cache[port] = (exe, now + 10.0)
        return exe

    def resolve_udp_port(self, port: int) -> str:
        if not self._ready or not port:
            return ""
        now = time.monotonic()
        cached = self.udp_port_cache.get(port)
        if cached and cached[1] > now:
            return cached[0]

        pid = self._scan_table(True, self.AF_INET, 12, 4, 8, port)
        if not pid:
            pid = self._scan_table(True, self.AF_INET6, 28, 20, 24, port)
        exe = self._pid_to_exe(pid) if pid else ""
        if exe:
            self.udp_port_cache[port] = (exe, now + 10.0)
        return exe


def _read_varint(buf: bytes, pos: int):
    result = 0
    shift = 0
    n = len(buf)
    while pos < n:
        b = buf[pos]
        pos += 1
        result |= (b & 0x7F) << shift
        if not (b & 0x80):
            return result, pos
        shift += 7
        if shift > 64:
            return None, n
    return None, n


def _extract_protobuf_strings(buf: bytes, out: list, depth: int = 0) -> bool:
    """Recursively extracts UTF-8 strings from raw Protobuf wire bytes (no .proto schema needed)."""
    if depth > 12 or len(out) > 80 or len(buf) < 2:
        return False
    pos = 0
    n = len(buf)
    valid_fields = 0
    local_out = []

    while pos < n:
        tag, next_pos = _read_varint(buf, pos)
        if tag is None or tag == 0:
            return False
        field_num = tag >> 3
        wire_type = tag & 0x07
        if field_num == 0 or field_num > 50000:
            return False
        pos = next_pos

        if wire_type == 0:
            val, pos = _read_varint(buf, pos)
            if val is None:
                return False
            valid_fields += 1
        elif wire_type == 1:
            if pos + 8 > n:
                return False
            pos += 8
            valid_fields += 1
        elif wire_type == 2:
            length, pos = _read_varint(buf, pos)
            if length is None or length < 0 or pos + length > n:
                return False
            chunk = buf[pos : pos + length]
            pos += length
            valid_fields += 1

            sub = []
            if length >= 2 and _extract_protobuf_strings(chunk, sub, depth + 1):
                local_out.extend(sub)
            else:
                try:
                    s = chunk.decode("utf-8")
                    printable = sum(1 for c in s if c.isprintable() or c in "\r\n\t")
                    if len(s) >= 3 and printable == len(s):
                        local_out.append(s)
                except UnicodeDecodeError:
                    pass
        elif wire_type == 5:
            if pos + 4 > n:
                return False
            pos += 4
            valid_fields += 1
        else:
            return False

    if pos == n and valid_fields > 0:
        out.extend(local_out)
        return True
    return False


class NetWatchAddon:
    def __init__(self):
        self.clients = set()
        self.server = None
        self.geo_cache = {}
        self.geo_pending = set()
        self.pinned_hosts = set()
        self.sni_by_client_port = {}
        self.raw_throttle = {}
        self.proc_resolver = WinProcessResolver()
        self._write_count = 0
        os.makedirs(LOG_DIR, exist_ok=True)
        self._prune_old_logs()

    def running(self):
        asyncio.create_task(self._start_ws_server())

    async def _start_ws_server(self):
        self.server = await websockets.serve(self._ws_handler, WS_HOST, WS_PORT)
        print(f"[NetWatch] WebSocket streaming on ws://{WS_HOST}:{WS_PORT}")
        print("[NetWatch] All-IO Capture: HTTP/HTTPS + WebSocket + Raw TCP/TLS + UDP/QUIC")
        print(f"[NetWatch] 24h rolling log: {LOG_FILE}")

    async def _ws_handler(self, websocket, *args):
        self.clients.add(websocket)
        try:
            async for _ in websocket:
                pass
        except websockets.ConnectionClosed:
            pass
        finally:
            self.clients.discard(websocket)

    def _is_self_traffic(self, host: str, ip: str, port: int) -> bool:
        if port == WS_PORT and (ip in ("127.0.0.1", "::1") or host in ("127.0.0.1", "localhost")):
            return True
        if host and "ip-api.com" in host.lower():
            return True
        return False

    def _pretty_exe(self, exe: str) -> str:
        base = os.path.basename(exe).lower()
        if base in PROCESS_LABELS:
            return PROCESS_LABELS[base]
        return base.replace(".exe", "").capitalize() if base else "App"

    def _resolve_raw_exe(self, peer, is_udp: bool = False, metadata: dict = None) -> str:
        if metadata:
            proc = metadata.get("process_name") or metadata.get("process")
            if proc:
                return os.path.basename(str(proc)).lower()
        if peer and len(peer) >= 2:
            port = int(peer[1])
            return self.proc_resolver.resolve_udp_port(port) if is_udp else self.proc_resolver.resolve_port(port)
        return ""

    def _app_name(self, flow: http.HTTPFlow) -> str:
        exe = self._resolve_raw_exe(flow.client_conn.peername, is_udp=False, metadata=flow.metadata)
        if exe:
            return self._pretty_exe(exe)

        ch_ua = (flow.request.headers.get("sec-ch-ua") or "").lower()
        if "microsoft edge" in ch_ua:
            return "Edge"
        if "brave" in ch_ua:
            return "Brave"
        if "opera" in ch_ua:
            return "Opera"

        ua = (flow.request.headers.get("user-agent") or "").lower()
        if "edg/" in ua or "edge/" in ua or "edga/" in ua:
            return "Edge"
        if "opr/" in ua or "opera" in ua:
            return "Opera"
        if "brave" in ua:
            return "Brave"
        if "firefox/" in ua:
            return "Firefox"
        if "chrome/" in ua:
            return "Chrome"
        if "curl/" in ua:
            return "curl"
        if "python" in ua:
            return "Python"
        if "claude" in ua:
            return "Claude"
        if "node" in ua or "undici" in ua:
            return "Node.js"
        if "git/" in ua:
            return "Git"
        if "powershell" in ua:
            return "PowerShell"
        return "App"

    def _service_from_host(self, host: str, ref: str = "") -> str:
        h = (host or "").lower()
        r = (ref or "").lower()
        if "clients6.google.com" in h or "googleapis.com" in h:
            if "gemini.google.com" in r:
                return "Gemini"
            if "youtube.com" in r:
                return "YouTube"
            if "mail.google.com" in r:
                return "Gmail"
            if "docs.google.com" in r:
                return "Google Docs"

        for needle, label in SERVICE_RULES:
            if needle in h:
                return label

        try:
            ipaddress.ip_address(h)
            return h
        except ValueError:
            pass

        parts = [p for p in h.split(".") if p and p not in ("www", "api", "cdn", "m", "app", "static", "web")]
        if len(parts) >= 2:
            if len(parts) >= 3 and parts[-2] in ("co", "com", "org", "net", "gov"):
                return parts[-3].capitalize()
            return parts[-2].capitalize()
        return h.capitalize() if h else "Remote"

    def _service_name(self, flow: http.HTTPFlow) -> str:
        host = flow.request.pretty_host or ""
        ref = flow.request.headers.get("referer") or flow.request.headers.get("origin") or ""
        return self._service_from_host(host, ref)

    def _channel_label(self, app: str, service: str) -> str:
        if not service or app.lower() == service.lower():
            return app if app else (service or "App")
        return f"{app}/{service}"

    def _server_ip(self, server_conn) -> str:
        if not server_conn:
            return ""
        peer = getattr(server_conn, "peername", None)
        if peer and len(peer) >= 1:
            return str(peer[0])
        addr = getattr(server_conn, "address", None)
        if addr and len(addr) >= 1:
            return str(addr[0])
        return ""

    def _get_location(self, ip: str) -> str:
        if not ip:
            return ""
        if ip in self.geo_cache:
            return self.geo_cache[ip]
        try:
            addr = ipaddress.ip_address(ip)
            if addr.is_private or addr.is_loopback or addr.is_reserved:
                self.geo_cache[ip] = "Local Network"
                return "Local Network"
        except ValueError:
            return ""

        if ip not in self.geo_pending:
            self.geo_pending.add(ip)
            asyncio.create_task(self._fetch_geo(ip))
        return "Resolving..."

    async def _fetch_geo(self, ip: str):
        def _query():
            url = f"http://ip-api.com/json/{ip}?fields=status,country,city,org"
            req = urllib.request.Request(url, headers={"User-Agent": "NetWatch/0.1"})
            with urllib.request.urlopen(req, timeout=2.5) as resp:
                return json.loads(resp.read().decode("utf-8", errors="replace"))

        try:
            data = await asyncio.to_thread(_query)
            if data.get("status") == "success":
                city = data.get("city", "")
                country = data.get("country", "")
                org = data.get("org", "")
                place = ", ".join(x for x in (city, country) if x)
                self.geo_cache[ip] = f"{place} ({org})" if org else place
            else:
                self.geo_cache[ip] = "Unknown"
        except Exception:
            self.geo_cache[ip] = ""
        finally:
            self.geo_pending.discard(ip)

    def _is_human_sentence(self, s: str) -> bool:
        if len(s) < 3:
            return False
        low = s.lower()
        if low in ("generic", "noop", "true", "false", "null", "web", "prod"):
            return False
        if s.startswith(("http://", "https://", "//", "data:", "/", "wrb.fr", "c_", "r_", "rc_", "sig_", "SWML_")):
            return False
        if re.fullmatch(r"[-+]?\d+(\.\d+)?", s):
            return False
        if re.fullmatch(r"[0-9a-fA-F]{8}-[0-9a-fA-F-]{27}", s):
            return False
        if " " not in s:
            if len(s) > 26 or "_" in s or "/" in s or "=" in s:
                return False
            return s.isalpha() and len(s) >= 4
        alpha = sum(1 for ch in s if ch.isalpha())
        return alpha >= 3 and (alpha / max(len(s), 1)) >= 0.35

    def _try_decode_b64_protobuf(self, s: str, priority: list, regular: list, seen: set):
        if len(s) < 16 or not B64_RE.match(s):
            return False
        try:
            padded = s + "=" * (-len(s) % 4)
            if "-" in s or "_" in s:
                raw = base64.urlsafe_b64decode(padded)
            else:
                raw = base64.b64decode(padded)
        except Exception:
            return False

        strings = []
        if not _extract_protobuf_strings(raw, strings):
            return False

        found_any = False
        for item in strings:
            item = item.strip()
            if self._is_human_sentence(item) and item not in seen:
                seen.add(item)
                if " " in item:
                    priority.append(item[:1800])
                else:
                    regular.append(item[:220])
                found_any = True
        return found_any

    def _collect_strings(self, obj, priority: list, regular: list, seen: set, depth: int = 0):
        if depth > 14 or (len(priority) + len(regular)) >= 60:
            return
        if obj is None or isinstance(obj, bool):
            return
        if isinstance(obj, str):
            s = obj.strip()
            if not s:
                return
            if (s.startswith("{") and s.endswith("}")) or (
                s.startswith("[") and s.endswith("]")
            ):
                try:
                    nested = json.loads(s)
                    self._collect_strings(nested, priority, regular, seen, depth + 1)
                    return
                except Exception:
                    pass
            if self._try_decode_b64_protobuf(s, priority, regular, seen):
                return
            if self._is_human_sentence(s) and s not in seen:
                seen.add(s)
                if " " in s:
                    priority.append(s[:1800])
                else:
                    regular.append(s[:220])
            return
        if isinstance(obj, list):
            for item in obj:
                self._collect_strings(item, priority, regular, seen, depth + 1)
                if (len(priority) + len(regular)) >= 60:
                    break
            return
        if isinstance(obj, dict):
            for k, v in obj.items():
                key_l = str(k).lower()
                if key_l in SENSITIVE_KEYS:
                    continue
                if isinstance(v, str):
                    val = v.strip()
                    if not val:
                        continue
                    if (val.startswith("{") and val.endswith("}")) or (
                        val.startswith("[") and val.endswith("]")
                    ):
                        try:
                            nested = json.loads(val)
                            self._collect_strings(nested, priority, regular, seen, depth + 1)
                            continue
                        except Exception:
                            pass
                    if self._try_decode_b64_protobuf(val, priority, regular, seen):
                        continue
                    if key_l in MESSAGE_KEYS and len(val) >= 2:
                        line = f"{k}: {val[:1500]}"
                        if line not in seen:
                            seen.add(line)
                            priority.append(line)
                    elif self._is_human_sentence(val):
                        line = f"{k}: {val[:300]}"
                        if line not in seen:
                            seen.add(line)
                            regular.append(line)
                elif isinstance(v, (dict, list)):
                    self._collect_strings(v, priority, regular, seen, depth + 1)

    def _dedupe_chunks(self, priority: list, regular: list) -> str:
        if priority:
            deduped = []
            for p in sorted(priority, key=len, reverse=True):
                if not any(p in existing for existing in deduped):
                    deduped.append(p)
            return "\n\n".join(deduped[:6])[:MAX_BODY_CHARS]
        if regular:
            return "\n".join(regular[:15])[:MAX_BODY_CHARS]
        return ""

    def _parse_chunked_json_frames(self, text: str) -> str:
        decoder = json.JSONDecoder()
        priority, regular, seen = [], [], set()
        pos = 0
        n = len(text)
        while pos < n:
            idx_a = text.find("[", pos)
            idx_o = text.find("{", pos)
            candidates = [x for x in (idx_a, idx_o) if x != -1]
            if not candidates:
                break
            start = min(candidates)
            try:
                obj, end = decoder.raw_decode(text, start)
                self._collect_strings(obj, priority, regular, seen)
                pos = end
            except Exception:
                pos = start + 1
        return self._dedupe_chunks(priority, regular)

    def _extract_query_hint(self, flow: http.HTTPFlow) -> str:
        if "?" not in flow.request.path:
            return ""
        qs = flow.request.path.split("?", 1)[1]
        parsed = urllib.parse.parse_qs(qs)
        for key in ("q", "query", "search", "p", "text"):
            if key in parsed and parsed[key]:
                val = parsed[key][0].strip()
                if val and len(val) < 200:
                    return f"Search query: {val}"
        return ""

    def _extract_payload(self, message, flow: http.HTTPFlow, is_request: bool) -> tuple[str, str]:
        raw = message.raw_content or b""
        if not raw:
            if is_request:
                q_hint = self._extract_query_hint(flow)
                return (q_hint, q_hint)
            return ("", "")

        ctype = (message.headers.get("content-type") or "").lower()
        is_text = any(h in ctype for h in TEXT_MIME_HINTS) or not ctype
        if not is_text:
            if "protobuf" in ctype or "grpc" in ctype:
                strings = []
                if _extract_protobuf_strings(raw, strings):
                    human = [s.strip() for s in strings if self._is_human_sentence(s.strip())]
                    if human:
                        return ("\n\n".join(human[:8])[:MAX_BODY_CHARS], f"[protobuf, {len(raw)} B]")
            short_type = ctype.split(";")[0].strip() or "binary"
            msg = f"[binary: {short_type}, {len(raw)} B]"
            return (msg, msg)

        try:
            text = (message.get_text(strict=False) or "").strip()
        except Exception:
            msg = f"[unreadable payload, {len(raw)} B]"
            return (msg, msg)

        if not text:
            return ("", "")

        clean_text = text[4:].lstrip() if text.startswith(")]}'") else text
        raw_preview = clean_text[:MAX_BODY_CHARS] + ("\n... (truncated)" if len(clean_text) > MAX_BODY_CHARS else "")

        if "x-www-form-urlencoded" in ctype or clean_text.startswith(("f.req=", "req0_", "count=")):
            parsed = urllib.parse.parse_qs(clean_text, keep_blank_values=False)
            priority, regular, seen = [], [], set()
            for k, vals in parsed.items():
                if k.lower() in SENSITIVE_KEYS:
                    continue
                for v in vals:
                    v = v.strip()
                    if v.startswith("{") or v.startswith("["):
                        try:
                            self._collect_strings(json.loads(v), priority, regular, seen)
                            continue
                        except Exception:
                            pass
                    if self._try_decode_b64_protobuf(v, priority, regular, seen):
                        continue
                    if self._is_human_sentence(v):
                        priority.append(f"{k}: {v[:500]}")
            readable = self._dedupe_chunks(priority, regular)
            return (readable if readable else "[control/session packet - no text]", raw_preview)

        if text.startswith(")]}'") or re.match(r"^\d+\s*[\r\n]+\[", clean_text):
            parsed_frames = self._parse_chunked_json_frames(clean_text)
            if parsed_frames:
                return (parsed_frames, raw_preview)
            return ("[stream heartbeat / control frame]", raw_preview)

        if "event-stream" in ctype or "\ndata: " in clean_text or clean_text.startswith("data: "):
            priority, regular, seen = [], [], set()
            for line in clean_text.splitlines():
                if line.startswith("data:"):
                    chunk = line[5:].strip()
                    if chunk and chunk != "[DONE]" and (chunk.startswith("{") or chunk.startswith("[")):
                        try:
                            self._collect_strings(json.loads(chunk), priority, regular, seen)
                        except Exception:
                            pass
            readable = self._dedupe_chunks(priority, regular)
            if readable:
                return (readable, raw_preview)

        if "json" in ctype or clean_text.startswith("{") or clean_text.startswith("["):
            try:
                obj = json.loads(clean_text)
                priority, regular, seen = [], [], set()
                self._collect_strings(obj, priority, regular, seen)
                readable = self._dedupe_chunks(priority, regular)
                return (readable if readable else "[structured data - no human text]", raw_preview)
            except Exception:
                pass

        if "html" in ctype or clean_text.lower().startswith("<!doctype") or clean_text.lower().startswith("<html"):
            title_m = re.search(r"<title[^>]*>(.*?)</title>", clean_text, re.IGNORECASE | re.DOTALL)
            title = re.sub(r"\s+", " ", title_m.group(1)).strip() if title_m else ""
            readable = f"[Web Page] {title}" if title else f"[Web Page, {len(raw)} B]"
            return (readable, raw_preview)

        return (raw_preview, raw_preview)

    def _detect_fingerprint_traits(self, readable: str) -> str:
        low = readable.lower()
        traits = []
        if any(w in low for w in ("windows", "macos", "linux", "android", "x86", "arm64")):
            traits.append("OS/CPU")
        if any(w in low for w in ("chrome", "chromium", "edge", "firefox", "not/a)brand")):
            traits.append("browser version")
        if any(w in low for w in ("en-in", "en-us", "en-gb", "locale", "timezone")):
            traits.append("language/region")
        if any(w in low for w in ("streamz", "metric", "latency", "client_streamz")):
            traits.append("performance stats")
        return ", ".join(traits)

    def _classify_and_summarize(
        self,
        direction: str,
        channel: str,
        host: str,
        method: str,
        path: str,
        ctype: str,
        bytes_len: int,
        readable: str,
    ) -> tuple[str, str]:
        h = host.lower()
        p = path.lower()
        ct = (ctype or "").lower()
        target = f"{h}{p}"
        size_str = f"{bytes_len} B" if bytes_len < 1024 else f"{bytes_len / 1024:.1f} KB"

        has_real_text = bool(readable and not readable.startswith("["))
        snippet = ""
        if has_real_text:
            first_line = readable.splitlines()[0].strip()
            if len(first_line) > 3:
                snippet = f' -> "{first_line[:80]}"'

        if any(k in target for k in TELEMETRY_HINTS):
            traits = self._detect_fingerprint_traits(readable)
            if direction == "OUT":
                detail = f" (shares {traits})" if traits else ""
                return ("Telemetry", f"User -> {channel}: background analytics ping{detail}")
            return ("Telemetry", f"{channel} -> User: analytics ack ({size_str})")

        if any(k in h for k in AI_HINTS):
            if not has_real_text and (method in ("GET", "OPTIONS") or readable.startswith("[stream heartbeat") or readable.startswith("[control/session")):
                return ("Sync", f"{channel}: stream poll / keep-alive ({size_str})")
            if direction == "OUT":
                return ("AI / Chat", f"User -> {channel}: sent message ({size_str}){snippet}")
            return ("AI / Chat", f"{channel} -> User: reply ({size_str}){snippet}")

        if any(k in h for k in CHAT_HINTS):
            if direction == "OUT":
                return ("Chat", f"User -> {channel}: sent chat data ({size_str}){snippet}")
            return ("Chat", f"{channel} -> User: received chat data ({size_str}){snippet}")

        if "/search" in p or readable.startswith("Search query:"):
            if direction == "OUT":
                return ("Search", f"User -> {channel}: search{snippet}")
            return ("Search", f"{channel} -> User: search results ({size_str})")

        if any(t in ct for t in ("image/", "video/", "audio/", "font/")) or any(
            k in h for k in MEDIA_HOST_HINTS
        ) or p.endswith((".png", ".jpg", ".jpeg", ".webp", ".gif", ".svg", ".ico", ".woff2", ".mp4")):
            if direction == "OUT":
                return ("Media", f"User -> {channel}: requesting media/image")
            return ("Media", f"{channel} -> User: downloaded media ({size_str})")

        if "javascript" in ct or "text/css" in ct or p.endswith((".js", ".css")):
            if direction == "OUT":
                return ("Asset", f"User -> {channel}: requesting script/CSS")
            return ("Asset", f"{channel} -> User: downloaded script/CSS ({size_str})")

        if "text/html" in ct or readable.startswith("[Web Page]"):
            if direction == "OUT":
                return ("Web Page", f"User -> {channel}: opening page {p if p != '/' else ''}")
            return ("Web Page", f"{channel} -> User: loaded page ({size_str})")

        if any(k in target for k in SYNC_HINTS):
            if direction == "OUT":
                return ("Sync", f"User -> {channel}: background sync/keep-alive")
            return ("Sync", f"{channel} -> User: sync update ({size_str})")

        if "json" in ct or "/api/" in p or "/v1/" in p or "/graphql" in p:
            if direction == "OUT":
                return ("API", f"User -> {channel}: {method} API data ({size_str}){snippet}")
            return ("API", f"{channel} -> User: API response ({size_str}){snippet}")

        if direction == "OUT":
            return ("Web", f"User -> {channel}: {method} request ({size_str}){snippet}")
        return ("Web", f"{channel} -> User: HTTP {method} ({size_str})")

    def _clean_path(self, flow: http.HTTPFlow) -> str:
        path = flow.request.path.split("?")[0]
        return path[:120]

    def _append_log(self, event: dict):
        try:
            with open(LOG_FILE, "a", encoding="utf-8") as f:
                f.write(json.dumps(event, ensure_ascii=True) + "\n")
            self._write_count += 1
            if self._write_count % 250 == 0:
                self._prune_old_logs()
        except Exception:
            pass

    def _prune_old_logs(self):
        if not os.path.exists(LOG_FILE):
            return
        cutoff = int(time.time()) - LOG_RETENTION_SECS
        tmp_file = LOG_FILE + ".tmp"
        try:
            with open(LOG_FILE, "r", encoding="utf-8") as src, open(tmp_file, "w", encoding="utf-8") as dst:
                for line in src:
                    line = line.strip()
                    if not line:
                        continue
                    try:
                        item = json.loads(line)
                        if item.get("epoch", 0) >= cutoff:
                            dst.write(line + "\n")
                    except Exception:
                        continue
            os.replace(tmp_file, LOG_FILE)
        except Exception:
            if os.path.exists(tmp_file):
                try:
                    os.remove(tmp_file)
                except Exception:
                    pass

    def _broadcast(self, event: dict):
        self._append_log(event)
        print(
            f"[NetWatch] {event['timestamp']} {event['direction']:3} "
            f"[{event['category']}] {event['flow_label']} ({event['bytes']} B)"
        )
        if not self.clients:
            return
        payload = json.dumps(event)
        for ws in list(self.clients):
            asyncio.create_task(self._safe_send(ws, payload))

    async def _safe_send(self, ws, payload: str):
        try:
            await ws.send(payload)
        except Exception:
            self.clients.discard(ws)

    def _emit_simple_event(
        self,
        direction: str,
        channel: str,
        host_port: str,
        protocol: str,
        bytes_len: int,
        method: str,
        path: str,
        ip: str,
        category: str,
        summary: str,
        readable: str,
        raw_body: str,
    ):
        now = datetime.now()
        event = {
            "epoch": int(now.timestamp()),
            "datetime": now.strftime("%Y-%m-%d %H:%M:%S"),
            "timestamp": now.strftime("%H:%M:%S"),
            "direction": direction,
            "source": "User" if direction == "OUT" else host_port,
            "destination": host_port if direction == "OUT" else "User",
            "channel": channel,
            "flow_label": f"User -> {channel}" if direction == "OUT" else f"{channel} -> User",
            "protocol": protocol,
            "bytes": bytes_len,
            "method": method,
            "path": path,
            "ip": ip,
            "location": self._get_location(ip),
            "category": category,
            "summary": summary,
            "readable": readable,
            "body": raw_body,
        }
        self._broadcast(event)

    # ---------------- HTTP / HTTPS ----------------

    def request(self, flow: http.HTTPFlow):
        ip = self._server_ip(flow.server_conn)
        if self._is_self_traffic(flow.request.pretty_host, ip, flow.request.port):
            return
        now = datetime.now()
        body_len = len(flow.request.raw_content or b"")
        hdr_len = sum(len(k) + len(v) for k, v in flow.request.headers.items())
        total_bytes = body_len + hdr_len
        path = self._clean_path(flow)
        ctype = flow.request.headers.get("content-type", "")
        app = self._app_name(flow)
        service = self._service_name(flow)
        channel = self._channel_label(app, service)
        readable, raw_body = self._extract_payload(flow.request, flow, is_request=True)
        category, summary = self._classify_and_summarize(
            "OUT", channel, flow.request.pretty_host, flow.request.method, path, ctype, total_bytes, readable
        )
        event = {
            "epoch": int(now.timestamp()),
            "datetime": now.strftime("%Y-%m-%d %H:%M:%S"),
            "timestamp": now.strftime("%H:%M:%S"),
            "direction": "OUT",
            "source": "User",
            "destination": f"{flow.request.pretty_host}:{flow.request.port}",
            "channel": channel,
            "flow_label": f"User -> {channel}",
            "protocol": "HTTPS" if flow.request.scheme == "https" else "HTTP",
            "bytes": total_bytes,
            "method": flow.request.method,
            "path": path,
            "ip": ip,
            "location": self._get_location(ip),
            "category": category,
            "summary": summary,
            "readable": readable,
            "body": raw_body,
        }
        self._broadcast(event)

    def response(self, flow: http.HTTPFlow):
        if not flow.response:
            return
        ip = self._server_ip(flow.server_conn)
        if self._is_self_traffic(flow.request.pretty_host, ip, flow.request.port):
            return
        now = datetime.now()
        body_len = len(flow.response.raw_content or b"")
        hdr_len = sum(len(k) + len(v) for k, v in flow.response.headers.items())
        total_bytes = body_len + hdr_len
        path = self._clean_path(flow)
        ctype = flow.response.headers.get("content-type", "")
        app = self._app_name(flow)
        service = self._service_name(flow)
        channel = self._channel_label(app, service)
        readable, raw_body = self._extract_payload(flow.response, flow, is_request=False)
        category, summary = self._classify_and_summarize(
            "IN", channel, flow.request.pretty_host, str(flow.response.status_code), path, ctype, total_bytes, readable
        )
        event = {
            "epoch": int(now.timestamp()),
            "datetime": now.strftime("%Y-%m-%d %H:%M:%S"),
            "timestamp": now.strftime("%H:%M:%S"),
            "direction": "IN",
            "source": f"{flow.request.pretty_host}:{flow.request.port}",
            "destination": "User",
            "channel": channel,
            "flow_label": f"{channel} -> User",
            "protocol": "HTTPS" if flow.request.scheme == "https" else "HTTP",
            "bytes": total_bytes,
            "method": str(flow.response.status_code),
            "path": path,
            "ip": ip,
            "location": self._get_location(ip),
            "category": category,
            "summary": summary,
            "readable": readable,
            "body": raw_body,
        }
        self._broadcast(event)

    # ---------------- WEBSOCKET (WhatsApp Web, Discord, Live Chats) ----------------

    def websocket_message(self, flow: http.HTTPFlow):
        if not flow.websocket or not flow.websocket.messages:
            return
        ip = self._server_ip(flow.server_conn)
        host = flow.request.pretty_host or ip or "unknown"
        if self._is_self_traffic(host, ip, flow.request.port):
            return

        msg = flow.websocket.messages[-1]
        direction = "OUT" if msg.from_client else "IN"
        raw = msg.content or b""
        size = len(raw)
        app = self._app_name(flow)
        service = self._service_name(flow)
        channel = self._channel_label(app, service)
        path = self._clean_path(flow)
        is_chat = any(k in host.lower() for k in CHAT_HINTS) or any(k in channel.lower() for k in CHAT_HINTS)
        category = "Chat" if is_chat else "WebSocket"

        readable = ""
        raw_preview = ""
        if msg.is_text:
            text = raw.decode("utf-8", errors="replace").strip()
            raw_preview = text[:MAX_BODY_CHARS]
            if text.startswith("{") or text.startswith("["):
                try:
                    obj = json.loads(text)
                    priority, regular, seen = [], [], set()
                    self._collect_strings(obj, priority, regular, seen)
                    readable = self._dedupe_chunks(priority, regular) or raw_preview
                except Exception:
                    readable = raw_preview
            else:
                readable = raw_preview
        else:
            strings = []
            if _extract_protobuf_strings(raw, strings):
                human = [s.strip() for s in strings if self._is_human_sentence(s.strip())]
                if human:
                    readable = "\n\n".join(human[:6])[:MAX_BODY_CHARS]
            if not readable:
                label = "E2EE encrypted frame" if is_chat else "binary WebSocket frame"
                readable = f"[{label}, {size} B]"
            raw_preview = readable

        size_str = f"{size} B" if size < 1024 else f"{size / 1024:.1f} KB"
        snippet = ""
        if readable and not readable.startswith("["):
            first_line = readable.splitlines()[0].strip()
            if len(first_line) > 2:
                snippet = f' -> "{first_line[:80]}"'

        verb = "sent live frame" if direction == "OUT" else "received live frame"
        if is_chat:
            verb = "sent encrypted message/frame" if direction == "OUT" else "received encrypted message/frame"
        summary = (
            f"User -> {channel}: {verb} ({size_str}){snippet}"
            if direction == "OUT"
            else f"{channel} -> User: {verb} ({size_str}){snippet}"
        )

        self._emit_simple_event(
            direction=direction,
            channel=channel,
            host_port=f"{host}:{flow.request.port}",
            protocol="WSS" if flow.request.scheme == "https" else "WS",
            bytes_len=size,
            method="WS_SEND" if direction == "OUT" else "WS_RECV",
            path=path or "/ws",
            ip=ip,
            category=category,
            summary=summary,
            readable=readable,
            raw_body=raw_preview,
        )

    # ---------------- NEXT LAYER: COUNT BYTES ON PINNED TLS ----------------

    def next_layer(self, nextlayer: mitm_layer.NextLayer):
        # Only intercept when mitmproxy is about to wrap a connection in TLS MITM
        if not isinstance(nextlayer.layer, mitm_layers.ClientTLSLayer):
            return
        client_peer = getattr(nextlayer.context.client, "peername", None)
        server_addr = getattr(nextlayer.context.server, "address", None)
        ip = self._server_ip(nextlayer.context.server)
        port = int(server_addr[1]) if (server_addr and len(server_addr) >= 2) else 443

        sni = ""
        data_client = nextlayer.data_client()
        if data_client and _parse_client_hello is not None:
            try:
                ch = _parse_client_hello(data_client)
                if ch and ch.sni:
                    sni = ch.sni.strip()
            except Exception:
                pass

        host = sni or (str(server_addr[0]) if server_addr else ip) or "unknown"
        if self._is_self_traffic(host, ip, port):
            return

        if client_peer and len(client_peer) >= 2 and sni:
            self.sni_by_client_port[int(client_peer[1])] = sni

        exe = self._resolve_raw_exe(client_peer, is_udp=False)
        is_pinned = (exe in KNOWN_PINNED_APPS) or (sni.lower() in self.pinned_hosts if sni else False)
        if not is_pinned:
            return

        # Route through TCPLayer with ignore=False so TLS passes through untouched (pinning works)
        # AND tcp_message() fires for every OUT/IN chunk so byte totals climb live.
        nextlayer.layer = mitm_layers.TCPLayer(nextlayer.context, ignore=False)

        app = self._pretty_exe(exe) if exe else "App"
        service = self._service_from_host(host)
        channel = self._channel_label(app, service)
        is_chat = any(k in host.lower() for k in CHAT_HINTS) or any(k in channel.lower() for k in CHAT_HINTS)
        category = "Chat" if is_chat else "TLS (Pinned)"
        note = "[TLS Passthrough + Byte Meter - app uses Certificate Pinning / E2EE; text is encrypted, live OUT/IN bytes counted]"
        self._emit_simple_event(
            direction="OUT",
            channel=channel,
            host_port=f"{host}:{port}",
            protocol="TLS",
            bytes_len=len(data_client) if data_client else 0,
            method="TLS_PIN",
            path="/tls-passthrough",
            ip=ip,
            category=category,
            summary=f"User -> {channel}: pinned TLS tunnel opened ({host}:{port})",
            readable=note,
            raw_body=note,
        )

    # ---------------- TLS SNI + AUTO-PASSTHROUGH FOR CERT-PINNED APPS ----------------

    def tls_clienthello(self, data: tls.ClientHelloData):
        sni = (data.client_hello.sni or "").strip()
        client_peer = getattr(data.context.client, "peername", None)
        server_addr = getattr(data.context.server, "address", None)
        ip = self._server_ip(data.context.server)
        port = int(server_addr[1]) if (server_addr and len(server_addr) >= 2) else 443
        host = sni or (str(server_addr[0]) if server_addr else ip) or "unknown"

        if self._is_self_traffic(host, ip, port):
            return

        if client_peer and len(client_peer) >= 2 and sni:
            self.sni_by_client_port[int(client_peer[1])] = sni

        exe = self._resolve_raw_exe(client_peer, is_udp=False)
        is_pinned = (exe in KNOWN_PINNED_APPS) or (sni.lower() in self.pinned_hosts if sni else False)
        if is_pinned:
            data.ignore_connection = True
            app = self._pretty_exe(exe) if exe else "App"
            service = self._service_from_host(host)
            channel = self._channel_label(app, service)
            is_chat = any(k in host.lower() for k in CHAT_HINTS) or any(k in channel.lower() for k in CHAT_HINTS)
            category = "Chat" if is_chat else "TLS (Pinned)"
            note = "[TLS Passthrough - app uses Certificate Pinning / E2EE; metadata logged, connection preserved]"
            self._emit_simple_event(
                direction="OUT",
                channel=channel,
                host_port=f"{host}:{port}",
                protocol="TLS",
                bytes_len=0,
                method="TLS_PIN",
                path="/tls-passthrough",
                ip=ip,
                category=category,
                summary=f"User -> {channel}: secure pinned connection opened ({host}:{port})",
                readable=note,
                raw_body=note,
            )

    def tls_failed_client(self, data: tls.TlsData):
        sni = (getattr(data.context.client, "sni", None) or "").strip()
        client_peer = getattr(data.context.client, "peername", None)
        server_addr = getattr(data.context.server, "address", None)
        ip = self._server_ip(data.context.server)
        port = int(server_addr[1]) if (server_addr and len(server_addr) >= 2) else 443
        host = sni or (str(server_addr[0]) if server_addr else ip) or "unknown"

        if sni and sni.lower() not in self.pinned_hosts:
            self.pinned_hosts.add(sni.lower())

        exe = self._resolve_raw_exe(client_peer, is_udp=False)
        app = self._pretty_exe(exe) if exe else "App"
        service = self._service_from_host(host)
        channel = self._channel_label(app, service)
        note = f"[Auto-Bypassed] {app} rejected proxy cert for {host} (Certificate Pinning). Added to passthrough list so retries succeed."
        self._emit_simple_event(
            direction="OUT",
            channel=channel,
            host_port=f"{host}:{port}",
            protocol="TLS",
            bytes_len=0,
            method="TLS_BYPASS",
            path="/cert-pinned",
            ip=ip,
            category="TLS (Pinned)",
            summary=f"User -> {channel}: cert-pinned host auto-bypassed ({host})",
            readable=note,
            raw_body=note,
        )

    # ---------------- RAW TCP (Non-HTTP Apps / Daemons) ----------------

    def tcp_message(self, flow: tcp.TCPFlow):
        if not flow.messages:
            return
        client_peer = flow.client_conn.peername
        server_addr = flow.server_conn.address
        ip = self._server_ip(flow.server_conn)
        port = int(server_addr[1]) if (server_addr and len(server_addr) >= 2) else 0
        cport = int(client_peer[1]) if (client_peer and len(client_peer) >= 2) else 0
        host = self.sni_by_client_port.get(cport) or (str(server_addr[0]) if server_addr else ip) or "unknown"

        if self._is_self_traffic(host, ip, port):
            return

        msg = flow.messages[-1]
        direction = "OUT" if msg.from_client else "IN"
        size = len(msg.content or b"")

        key = ("TCP", flow.id, direction)
        now_m = time.monotonic()
        last = self.raw_throttle.get(key)
        if last and (now_m - last[0]) < RAW_THROTTLE_SECS:
            self.raw_throttle[key] = (last[0], last[1] + size)
            return
        total_bytes = size + (last[1] if last else 0)
        self.raw_throttle[key] = (now_m, 0)

        exe = self._resolve_raw_exe(client_peer, is_udp=False, metadata=flow.metadata)
        app = self._pretty_exe(exe) if exe else "App"
        service = self._service_from_host(host)
        channel = self._channel_label(app, service)
        is_chat = any(k in host.lower() for k in CHAT_HINTS) or any(k in channel.lower() for k in CHAT_HINTS)
        category = "Chat" if is_chat else "TCP"
        size_str = f"{total_bytes} B" if total_bytes < 1024 else f"{total_bytes / 1024:.1f} KB"
        note = (
            f"[Encrypted E2EE chat traffic ({direction}), {size_str} - message text cannot be decrypted]"
            if is_chat
            else f"[Raw TCP stream ({direction}), {size_str} - encrypted or custom binary protocol]"
        )

        self._emit_simple_event(
            direction=direction,
            channel=channel,
            host_port=f"{host}:{port}",
            protocol="TCP",
            bytes_len=total_bytes,
            method="TCP_OUT" if direction == "OUT" else "TCP_IN",
            path=f"/tcp:{port}",
            ip=ip,
            category=category,
            summary=(
                f"User -> {channel}: sent encrypted chat data ({size_str})"
                if (is_chat and direction == "OUT")
                else f"{channel} -> User: received encrypted chat data ({size_str})"
                if is_chat
                else f"User -> {channel}: raw TCP data ({size_str})"
                if direction == "OUT"
                else f"{channel} -> User: raw TCP data ({size_str})"
            ),
            readable=note,
            raw_body=note,
        )

    # ---------------- UDP / QUIC / DNS (HTTP/3, VoIP, Games, DNS) ----------------

    def udp_message(self, flow: udp.UDPFlow):
        if not flow.messages:
            return
        client_peer = flow.client_conn.peername
        server_addr = flow.server_conn.address
        ip = self._server_ip(flow.server_conn)
        port = int(server_addr[1]) if (server_addr and len(server_addr) >= 2) else 0
        host = (str(server_addr[0]) if server_addr else ip) or "unknown"

        if self._is_self_traffic(host, ip, port):
            return

        msg = flow.messages[-1]
        direction = "OUT" if msg.from_client else "IN"
        size = len(msg.content or b"")

        key = ("UDP", flow.id, direction)
        now_m = time.monotonic()
        last = self.raw_throttle.get(key)
        if last and (now_m - last[0]) < RAW_THROTTLE_SECS:
            self.raw_throttle[key] = (last[0], last[1] + size)
            return
        total_bytes = size + (last[1] if last else 0)
        self.raw_throttle[key] = (now_m, 0)

        exe = self._resolve_raw_exe(client_peer, is_udp=True, metadata=flow.metadata)
        app = self._pretty_exe(exe) if exe else "App"
        service = self._service_from_host(host)
        channel = self._channel_label(app, service)

        if port == 53:
            proto, category = "DNS", "DNS"
        elif port == 443:
            proto, category = "QUIC", "UDP / QUIC"
        else:
            proto, category = "UDP", "UDP / QUIC"

        size_str = f"{total_bytes} B" if total_bytes < 1024 else f"{total_bytes / 1024:.1f} KB"
        note = f"[{proto} datagram ({direction}), {size_str} to {host}:{port}]"

        self._emit_simple_event(
            direction=direction,
            channel=channel,
            host_port=f"{host}:{port}",
            protocol=proto,
            bytes_len=total_bytes,
            method=f"{proto}_{direction}",
            path=f"/{proto.lower()}:{port}",
            ip=ip,
            category=category,
            summary=(
                f"User -> {channel}: {proto} packet ({size_str})"
                if direction == "OUT"
                else f"{channel} -> User: {proto} packet ({size_str})"
            ),
            readable=note,
            raw_body=note,
        )

    def done(self):
        if self.server:
            self.server.close()


addons = [NetWatchAddon()]