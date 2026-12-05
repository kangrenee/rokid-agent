# Commute Weather HUD (Rokid Glasses AIUI)

3-second doorway commute & weather briefing HUD for Rokid Glasses.

## Architecture
- **Rokid AIUI Frontend**: `app.json`, `app.js`, `config.js`, `pages/index/index.ink`
- **Cloud Run Backend** (`backend/`, excluded from `.aix` via `.aixignore`):
  - Queries Google Maps Routes API v2 (`GOOGLE_MAPS_API_KEY` injected via GCP Secret Manager, never stored in git)
  - Queries Open-Meteo Forecast & Air Quality APIs
  - Returns a compact briefing payload tailored for 480x352 monochrome-green HUD rendering

## Default Preset & Voice Search
- **Preset**: `to-work` — 3호선 원흥역 → 구글코리아
- **Voice Search**: Temple Click / Voice Wakeup for any spoken Korean destination (e.g., `"판교역"`, `"강남역에서 성수역까지"`)
