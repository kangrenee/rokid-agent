# Commute Weather HUD (Rokid Glasses AIUI)

3-second doorway commute & weather briefing HUD for Rokid Glasses.

## Architecture
- **Rokid AIUI Frontend**: `app.json`, `app.js`, `config.js`, `pages/index/index.ink`
- **Cloud Run Backend** (`backend/`, excluded from `.aix` via `.aixignore`):
  - Queries Google Maps Routes API v2 (`GOOGLE_MAPS_API_KEY` injected via GCP Secret Manager, never stored in git)
  - Queries Open-Meteo Forecast & Air Quality APIs
  - Returns a compact briefing payload tailored for 480x352 monochrome-green HUD rendering

## Presets
1. `to-work`: 3호선 원흥역 → 구글코리아
2. `to-home`: 구글코리아 → 3호선 원흥역
3. `gps-to-work`: 현재 위치(GPS) → 구글코리아
4. `gps-to-home`: 현재 위치(GPS) → 3호선 원흥역
