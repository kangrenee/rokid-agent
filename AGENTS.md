# Posture Guardian (rokid-agent)

Real-time monochrome-green neck posture HUD ("거북목 HUD") for Rokid Glasses.

## Capabilities

- Reads relative vertical head pitch from `AbsoluteOrientationSensor` against a user-calibrated upright baseline (`0 deg`).
- Automatically falls back to interactive Simulator Mode (`SIM`) when running in browsers without hardware IMU readings.
- Uses redundant single-green visual encoding (`[OK]` solid hairline, `[!]` caution border, `[!!]` pulsing dashed alert border) designed for transparent Rokid Glasses displays.
- Tracks session upright percentage, upright streak timer, and slouch alert count.

## Controls

- `ZERO 0d` / `Enter` / `GlobalHook`: Calibrate current posture as `0 deg` upright baseline.
- `TILT -5` / `TILT +5` (or `ArrowDown` / `ArrowUp` in `SIM` mode): Simulate head tilt down/up to test caution and slouch alerts.
- `LIMIT`: Cycle slouch angle threshold (`-12 deg`, `-15 deg`, `-20 deg`).
- `Backspace`: Default host back/exit behavior.
