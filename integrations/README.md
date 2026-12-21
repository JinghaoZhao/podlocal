# PodLocal Quick-Capture Integrations (Raycast & Apple Shortcuts)

Capture any podcast episode from anywhere on macOS or iOS — Apple Podcasts, Spotify, Xiaoyuzhou, YouTube, Substack, Overcast, Pocket Casts, or RSS — and query your entire local podcast library in one shortcut.

---

## 1. Raycast Script Commands (macOS — Two Commands Accepted Into `raycast/script-commands`)

Two script commands (`send-podcast-to-podlocal.sh` & `ask-podlocal-library.sh`) are accepted in the [**official `raycast/script-commands` repository (`commands/media/podlocal`)**](https://github.com/raycast/script-commands/tree/master/commands/media/podlocal) (note: these are script commands requiring manual directory setup in Raycast Settings and a running PodLocal server, not a pre-installed default or Raycast Store extension) and are mirrored locally in [`integrations/raycast/`](./raycast/):

| Script | What it does |
| --- | --- |
| [`podlocal-capture.sh`](./raycast/podlocal-capture.sh) | Queues a podcast URL (argument or macOS clipboard) into `POST /api/jobs` for 75× MLX transcription & structured notes. |
| [`podlocal-ask.sh`](./raycast/podlocal-ask.sh) | Runs cross-episode **Ask Your Library** (`POST /api/ask`) directly inside Raycast with `[HH:MM:SS]` citations. |

### 30-Second Setup
1. Open **Raycast Settings → Extensions → Script Commands → Add Directories**.
2. Select `integrations/raycast` inside your `podlocal` checkout.
3. Optional remote server / Bearer auth (note: Raycast runs scripts in a non-login shell, so `~/.zshrc` exports are not loaded — edit the `PODLOCAL_URL` and `PODLOCAL_API_TOKEN` defaults directly at the top of your local script copy when connecting to a remote Mac / NAS / Tailscale server):
   - `PODLOCAL_URL` (defaults to `http://127.0.0.1:8765`)
   - `PODLOCAL_API_TOKEN` (optional Bearer token if you started `podlocal ui --api-token ...`)

---

## 2. Apple Shortcuts (iOS & macOS Share Sheet)

Send any episode directly from the iOS/macOS **Share Sheet** (Apple Podcasts, Xiaoyuzhou, Spotify, YouTube, Safari, Overcast) to your Mac or Docker PodLocal server over LAN or Tailscale:

1. Create a new Shortcut named **`Send to PodLocal`** and enable **Show in Share Sheet** (accept **URLs** and **Text**).
2. Add action **Get URLs from Input** (`Shortcut Input`).
3. Add action **Get Contents of URL**:
   - **URL**: `http://<your-mac-or-tailscale-ip>:8765/api/jobs`
   - **Method**: `POST`
   - **Headers**:
     - `Content-Type`: `application/json`
     - *(Optional)* `Authorization`: `Bearer <your-podlocal-token>`
   - **Request Body** (`JSON`):
     - `url` (Text): `URLs` (from step 2)
     - `llm` (Text): `auto`
4. Add action **Show Notification**: `Queued in PodLocal!`

> Want zero-server on-device iOS transcription instead? Join the free native SwiftUI iOS beta on [TestFlight](https://testflight.apple.com/join/AHvpt3Fr).
