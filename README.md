<p align="center">
  <img src="assets/NetWatch.png" alt="NetWatch Logo" width="128" />
</p>
<h1 align="center">NetWatch</h1>

<p align="center">
  <strong>Real-time All-App Network I/O Monitor for Windows</strong><br />
  Built by <strong>JStudios</strong> with Flutter Desktop, Python <code>mitmdump</code>, and native Win32 process resolution.
</p>

<p align="center">
  <img src="https://img.shields.io/badge/Platform-Windows%2010%2F11%20x64-0078D6?style=flat-square" alt="Windows x64" />
  <img src="https://img.shields.io/badge/Release-v1.0.0-2EA44F?style=flat-square" alt="Release" />
  <img src="https://img.shields.io/badge/UI-Flutter%20Desktop-02569B?style=flat-square" alt="Flutter" />
  <img src="https://img.shields.io/badge/Capture-mitmproxy%20%2B%20WinDivert-3776AB?style=flat-square" alt="Capture" />
</p>

---

NetWatch shows which Windows applications are communicating over the internet in real time -- including destination geo-location (City, Country, Organization, IP), live `OUT` and `IN` byte volume, and decoded human-readable payloads -- while redacting auth credentials and keeping capture strictly on loopback (`127.0.0.1`).

---

## Download (Windows 10/11 x64)

Download the standalone Windows installer from **[GitHub Releases](../../releases/latest)**:

- **`NetWatch_Setup_v1.0.0_x64.exe`** - Published by **JStudios**. Installs NetWatch with Desktop and Start Menu shortcuts, auto-elevates for local capture, launches the background capture engine silently, and stops it automatically when you close the app.

---

## Screenshots

### Apps View

![Apps View](docs/images/01_Apps_View.png)

### Live Traffic Inspector

![Live Traffic Inspector](docs/images/02_Live_Traffic_Inspector.png)

---

## Key Features

- **All-App System Capture (`--mode local`):** Intercepts HTTP/HTTPS, WebSockets (`ws`/`wss`), Raw TCP/TLS (SNI), and UDP/QUIC/DNS across every running Windows process.
- **Native Win32 Process Attribution (`WinProcessResolver`):** Maps live sockets to real executables via `GetExtendedTcpTable`, `GetExtendedUdpTable`, and `QueryFullProcessImageNameW` (`ctypes`, zero extra dependencies).
- **Readable Traffic Decoding:**
  - Rule-based classifier (`AI / Chat`, `Chat`, `Search`, `Web Page`, `API`, `Media`, `Asset`, `Sync`, `Telemetry`).
  - Zero-dependency recursive Base64 + Protobuf wire-format decoder, JSON/SSE/form extractor, and streaming snapshot deduplication.
- **Cert-Pinned & E2EE App Protection:** Automatically passthrough-routes certificate-pinned messengers (WhatsApp, Signal, Telegram) via `next_layer()` + `TCPLayer(ignore=False)` so apps stay online while NetWatch meters live `OUT`/`IN` bytes and server geo-location.
- **DevTools-Style Flutter UI:**
  - Dark charcoal UI with 250ms batching, live `ws://127.0.0.1:8765` status badge, and 2-second auto-reconnect.
  - **Apps** (grouped OUT/IN per service) and **Live Feed** tabs, inline `Clean` / `Raw` payload inspector, and include/`-exclude` filters (e.g., `-msn -bing`).
  - **24-Hour Rolling Log & Export:** Auto-pruned 24h local log (`logs/events_24h.jsonl`) with 1-click **Copy 24h** and **Export 24h** (`JSON`, `CSV`, `TXT`).

---

## Architecture

```text
[Windows Apps / Browsers / CLIs]
        |  (WinDivert --mode local)
        v
[mitmdump + capture/netwatch_addon.py]
   |-- WinProcessResolver (TCP/UDP Port -> PID -> .exe)
   |-- Async Cached GeoIP Resolver
   |-- Traffic Classifier & Base64+Protobuf Wire Decoder
   |-- 24h Rolling Disk Logger (logs/events_24h.jsonl)
   +-- Loopback WebSocket Server (ws://127.0.0.1:8765)
        |
        v
[Flutter Windows Desktop App (lib/main.dart + Native C++ Job-Object Runner)]
```

---

## Security & Privacy

- **Loopback Only:** Capture proxy and WebSocket server bind exclusively to `127.0.0.1`.
- **Credential Redaction:** Strips sensitive headers/fields (`Authorization`, `x-api-key`, `Cookie`, `token`, `password`, `api_key`, `session`) and query tokens before logging.
- **Encryption Transparency:** HTTPS inspection requires trusting your local `mitmproxy` Root CA. End-to-End Encrypted (E2EE) apps remain encrypted on the wire -- NetWatch records connection metadata, geo-location, and live byte counts only.

---

## Building From Source

### Prerequisites
- Windows 10/11 (x64)
- Flutter SDK with Visual Studio Desktop C++ workload
- Python + `mitmproxy` + `websockets`
- Inno Setup 6 (for `installer/NetWatch_Setup.iss`)

### Development Mode
```powershell
# Terminal 1 (Administrator PowerShell)
mitmdump -q -s C:\dev\net_watch\capture\netwatch_addon.py --mode local

# Terminal 2 (Normal PowerShell)
cd C:\dev\net_watch
flutter run -d windows
```

### Release Build
```powershell
cd C:\dev\net_watch
flutter build windows --release
```

---

## Roadmap

- [x] **v1.0.0** - Windows Desktop App & Inno Setup x64 Installer (JStudios)
- [ ] **v1.1.0** - Zero-dependency bundled `mitmdump` runtime & large-upload leak alerts
- [ ] **v1.2.0** - Android Companion (`VpnService`) & Browser Extension