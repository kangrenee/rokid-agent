<script def>
{
  "navigationBarTitleText": "Posture Guardian",
  "description": "Real-time monochrome-green neck posture HUD for Rokid Glasses with IMU orientation tracking and simulator fallback.",
  "schema": {
    "data": {
      "type": "object",
      "properties": {
        "thresholdDeg": {
          "type": "number"
        }
      }
    }
  }
}
</script>

<script setup>
import {
  POSTURE_STATE,
  POSTURE_DEFAULTS,
  clamp,
  computeRelativePitchDeg,
  evaluatePosture,
  pitchToGaugePercent,
  formatDuration,
  formatSignedDegrees,
} from '../../lib/posture-math.js';

const SENSOR_FREQUENCY_HZ = 15;
const TICK_INTERVAL_MS = 250;
const SENSOR_FALLBACK_TIMEOUT_MS = 1800;
const THRESHOLD_PRESETS = [12, 15, 20];
const SIM_STEP_DEG = 5;

const ACTION_IDS = ['calibrate', 'tiltDown', 'tiltUp', 'mode'];

export default {
  data: {
    mode: 'INIT',
    modeLabel: 'INIT SENSOR',
    state: POSTURE_STATE.GOOD,
    isSlouch: false,
    isCaution: false,
    badge: '[OK] UPRIGHT POSTURE',
    hint: 'SIT UPRIGHT AND TAP CALIBRATE',
    pitchDeg: 0,
    pitchText: '0 deg',
    thresholdDeg: POSTURE_DEFAULTS.SLOUCH_THRESHOLD_DEG,
    gaugePercent: 50,
    thresholdMarkerPercent: 31,
    scorePercent: 100,
    streakText: '00:00',
    alertCount: 0,
    focusedIndex: 0,
    sensorNote: 'CHECKING IMU...',
  },

  onLoad(query) {
    const parsedThreshold = query && query.thresholdDeg ? Number(query.thresholdDeg) : NaN;
    const thresholdDeg = Number.isFinite(parsedThreshold)
      ? clamp(Math.round(parsedThreshold), 8, 30)
      : POSTURE_DEFAULTS.SLOUCH_THRESHOLD_DEG;

    this.sensor = null;
    this.sensorReadingHandler = null;
    this.sensorErrorHandler = null;
    this.tickTimer = null;
    this.fallbackTimer = null;

    this.baselineQuaternion = null;
    this.currentQuaternion = null;
    this.hasSensorReading = false;
    this.simPitchDeg = 0;

    this.slouchElapsedSec = 0;
    this.goodTicks = 0;
    this.totalTicks = 0;
    this.streakSec = 0;
    this.alertCount = 0;
    this.wasSlouching = false;
    this.thresholdIndex = Math.max(0, THRESHOLD_PRESETS.indexOf(thresholdDeg));

    this.setData({
      thresholdDeg,
      thresholdMarkerPercent: pitchToGaugePercent(-thresholdDeg),
    });
  },

  onShow() {
    this.startMonitoring();
  },

  onHide() {
    this.stopMonitoring();
  },

  onUnload() {
    this.stopMonitoring();
  },

  startMonitoring() {
    this.stopMonitoring();
    this.startSensor();
    this.tickTimer = setInterval(() => {
      this.onTick();
    }, TICK_INTERVAL_MS);
  },

  stopMonitoring() {
    if (this.tickTimer) {
      clearInterval(this.tickTimer);
      this.tickTimer = null;
    }
    if (this.fallbackTimer) {
      clearTimeout(this.fallbackTimer);
      this.fallbackTimer = null;
    }
    this.stopSensor();
  },

  startSensor() {
    if (typeof AbsoluteOrientationSensor !== 'function') {
      this.enterSimulatorMode('NO IMU API - SIM MODE');
      return;
    }

    try {
      const sensor = new AbsoluteOrientationSensor({ frequency: SENSOR_FREQUENCY_HZ });
      this.sensor = sensor;
      this.hasSensorReading = false;

      this.sensorReadingHandler = () => {
        if (!sensor.quaternion) {
          return;
        }
        const q = Array.from(sensor.quaternion);
        this.currentQuaternion = q;
        if (!this.baselineQuaternion) {
          this.baselineQuaternion = q.slice();
        }
        if (!this.hasSensorReading) {
          this.hasSensorReading = true;
          if (this.fallbackTimer) {
            clearTimeout(this.fallbackTimer);
            this.fallbackTimer = null;
          }
          if (this.data.mode !== 'SENSOR') {
            this.setData({
              mode: 'SENSOR',
              modeLabel: 'IMU LIVE',
              sensorNote: 'LIVE GLASSES IMU',
            });
          }
        }
      };

      this.sensorErrorHandler = () => {
        this.enterSimulatorMode('IMU UNAVAILABLE - SIM MODE');
      };

      sensor.addEventListener('reading', this.sensorReadingHandler);
      sensor.addEventListener('error', this.sensorErrorHandler);
      sensor.start();

      this.fallbackTimer = setTimeout(() => {
        this.fallbackTimer = null;
        if (!this.hasSensorReading) {
          this.enterSimulatorMode('SIM MODE · SWIPE FWD/BACK OR TAP BTNS');
        }
      }, SENSOR_FALLBACK_TIMEOUT_MS);
    } catch (_err) {
      this.enterSimulatorMode('SIM MODE · SWIPE FWD/BACK OR TAP BTNS');
    }
  },

  stopSensor() {
    if (!this.sensor) {
      return;
    }
    try {
      if (this.sensorReadingHandler) {
        this.sensor.removeEventListener('reading', this.sensorReadingHandler);
      }
      if (this.sensorErrorHandler) {
        this.sensor.removeEventListener('error', this.sensorErrorHandler);
      }
      this.sensor.stop();
    } catch (_err) {
      // Ignore sensor stop errors during teardown.
    }
    this.sensor = null;
    this.sensorReadingHandler = null;
    this.sensorErrorHandler = null;
  },

  enterSimulatorMode(note) {
    this.setData({
      mode: 'SIM',
      modeLabel: 'SIMULATOR',
      sensorNote: note,
    });
  },

  onTick() {
    const dtSec = TICK_INTERVAL_MS / 1000;
    let pitchDeg = this.simPitchDeg;

    if (this.data.mode === 'SENSOR' && this.baselineQuaternion && this.currentQuaternion) {
      const computed = computeRelativePitchDeg(this.baselineQuaternion, this.currentQuaternion);
      if (computed !== null) {
        pitchDeg = computed;
      }
    }

    const downTiltDeg = Math.max(0, -pitchDeg);
    const overThreshold = downTiltDeg >= this.data.thresholdDeg;

    if (overThreshold) {
      this.slouchElapsedSec += dtSec;
    } else {
      this.slouchElapsedSec = 0;
    }

    const evaluation = evaluatePosture({
      pitchDeg,
      thresholdDeg: this.data.thresholdDeg,
      slouchDurationSec: this.slouchElapsedSec,
      graceSec: POSTURE_DEFAULTS.SLOUCH_GRACE_SECONDS,
    });

    this.totalTicks += 1;
    if (evaluation.state === POSTURE_STATE.SLOUCH) {
      this.streakSec = 0;
      if (!this.wasSlouching) {
        this.alertCount += 1;
        this.wasSlouching = true;
      }
    } else {
      this.goodTicks += 1;
      this.streakSec += dtSec;
      this.wasSlouching = false;
    }

    const scorePercent =
      this.totalTicks > 0 ? Math.round((this.goodTicks / this.totalTicks) * 100) : 100;

    this.setData({
      state: evaluation.state,
      isSlouch: evaluation.state === POSTURE_STATE.SLOUCH,
      isCaution: evaluation.state === POSTURE_STATE.CAUTION,
      badge: evaluation.badge,
      hint: evaluation.hint,
      pitchDeg: Math.round(pitchDeg),
      pitchText: formatSignedDegrees(pitchDeg),
      gaugePercent: pitchToGaugePercent(pitchDeg),
      scorePercent,
      streakText: formatDuration(this.streakSec),
      alertCount: this.alertCount,
    });
  },

  handleCalibrate() {
    if (this.data.mode === 'SENSOR' && this.currentQuaternion) {
      this.baselineQuaternion = this.currentQuaternion.slice();
    } else {
      this.simPitchDeg = 0;
    }
    this.slouchElapsedSec = 0;
    this.wasSlouching = false;
    this.setData({
      hint: 'CALIBRATED TO 0 DEG UPRIGHT',
    });
    this.onTick();
  },

  handleTiltDown() {
    if (this.data.mode !== 'SIM') {
      this.enterSimulatorMode('MANUAL SIM OVERRIDE');
    }
    this.simPitchDeg = clamp(this.simPitchDeg - SIM_STEP_DEG, -35, 35);
    this.onTick();
  },

  handleTiltUp() {
    if (this.data.mode !== 'SIM') {
      this.enterSimulatorMode('MANUAL SIM OVERRIDE');
    }
    this.simPitchDeg = clamp(this.simPitchDeg + SIM_STEP_DEG, -35, 35);
    this.onTick();
  },

  handleCycleThreshold() {
    this.thresholdIndex = (this.thresholdIndex + 1) % THRESHOLD_PRESETS.length;
    const nextThreshold = THRESHOLD_PRESETS[this.thresholdIndex];
    this.setData({
      thresholdDeg: nextThreshold,
      thresholdMarkerPercent: pitchToGaugePercent(-nextThreshold),
      hint: `THRESHOLD SET TO -${nextThreshold} DEG`,
    });
    this.onTick();
  },

  triggerFocusedAction() {
    const action = ACTION_IDS[this.data.focusedIndex] || 'calibrate';
    if (action === 'calibrate') {
      this.handleCalibrate();
    } else if (action === 'tiltDown') {
      this.handleTiltDown();
    } else if (action === 'tiltUp') {
      this.handleTiltUp();
    } else {
      this.handleCycleThreshold();
    }
  },

  onKeyDown(event) {
    const code = (event && (event.code || event.key)) || '';
    if (code === 'Backspace' || code === 'Escape' || code === 'GoBack') {
      return;
    }
    if (
      code === 'ArrowDown' ||
      code === 'ArrowRight' ||
      code === 'ArrowUp' ||
      code === 'ArrowLeft' ||
      code === 'PageDown' ||
      code === 'PageUp'
    ) {
      if (event && typeof event.preventDefault === 'function') {
        event.preventDefault();
      }
    }
  },

  onKeyUp(event) {
    const code = (event && (event.code || event.key)) || '';
    if (code === 'Backspace' || code === 'Escape' || code === 'GoBack') {
      return;
    }

    if (code === 'ArrowDown' || code === 'ArrowRight' || code === 'PageDown') {
      if (event && typeof event.preventDefault === 'function') {
        event.preventDefault();
      }
      if (this.data.mode === 'SIM') {
        this.handleTiltDown();
      } else {
        const nextIdx = (this.data.focusedIndex + 1) % ACTION_IDS.length;
        this.setData({ focusedIndex: nextIdx });
      }
      console.log('[Posture] keyUp:', code, 'pitch:', this.simPitchDeg);
      return;
    }

    if (code === 'ArrowUp' || code === 'ArrowLeft' || code === 'PageUp') {
      if (event && typeof event.preventDefault === 'function') {
        event.preventDefault();
      }
      if (this.data.mode === 'SIM') {
        this.handleTiltUp();
      } else {
        const prevIdx = (this.data.focusedIndex + ACTION_IDS.length - 1) % ACTION_IDS.length;
        this.setData({ focusedIndex: prevIdx });
      }
      console.log('[Posture] keyUp:', code, 'pitch:', this.simPitchDeg);
      return;
    }

    if (code === 'Enter' || code === 'GlobalHook' || code === 'Space') {
      if (event && typeof event.preventDefault === 'function') {
        event.preventDefault();
      }
      if (this.data.mode === 'SIM') {
        this.handleCalibrate();
      } else {
        this.triggerFocusedAction();
      }
      console.log('[Posture] keyUp:', code, 'calibrated -> pitch:', this.simPitchDeg);
    }
  },
};
</script>

<page>
  <view class="hud-root">
    <view class="hud-header">
      <text class="app-title">POSTURE GUARDIAN</text>
      <view class="chip-row">
        <text class="chip">{{ modeLabel }}</text>
        <text class="chip">LIMIT -{{ thresholdDeg }}d</text>
      </view>
    </view>

    <view class="status-panel {{ isSlouch ? 'status-slouch' : (isCaution ? 'status-caution' : 'status-good') }}">
      <view class="status-top">
        <text class="status-badge">{{ badge }}</text>
        <text class="angle-readout">{{ pitchText }}</text>
      </view>
      <text class="status-hint">{{ hint }}</text>

      <view class="gauge-wrap">
        <view class="gauge-track">
          <view class="gauge-threshold" style="left: {{ thresholdMarkerPercent }}%;"></view>
          <view class="gauge-center"></view>
          <view class="gauge-needle" style="left: {{ gaugePercent }}%;"></view>
        </view>
        <view class="gauge-labels">
          <text class="gauge-label">DOWN -35</text>
          <text class="gauge-label">LEVEL 0</text>
          <text class="gauge-label">UP +35</text>
        </view>
      </view>
    </view>

    <view class="metrics-row">
      <view class="metric-cell">
        <text class="metric-label">UPRIGHT</text>
        <text class="metric-value">{{ scorePercent }}%</text>
      </view>
      <view class="metric-divider"></view>
      <view class="metric-cell">
        <text class="metric-label">STREAK</text>
        <text class="metric-value">{{ streakText }}</text>
      </view>
      <view class="metric-divider"></view>
      <view class="metric-cell">
        <text class="metric-label">ALERTS</text>
        <text class="metric-value">{{ alertCount }}</text>
      </view>
    </view>

    <view class="controls-row">
      <view class="hud-btn {{ focusedIndex === 0 ? 'hud-btn-focus' : '' }}" bindtap="handleCalibrate">
        <text class="hud-btn-text">ZERO 0d</text>
      </view>
      <view class="hud-btn {{ focusedIndex === 1 ? 'hud-btn-focus' : '' }}" bindtap="handleTiltDown">
        <text class="hud-btn-text">TILT -5</text>
      </view>
      <view class="hud-btn {{ focusedIndex === 2 ? 'hud-btn-focus' : '' }}" bindtap="handleTiltUp">
        <text class="hud-btn-text">TILT +5</text>
      </view>
      <view class="hud-btn {{ focusedIndex === 3 ? 'hud-btn-focus' : '' }}" bindtap="handleCycleThreshold">
        <text class="hud-btn-text">LIMIT</text>
      </view>
    </view>

    <text class="footer-note">{{ sensorNote }}</text>
  </view>
</page>

<style>
.hud-root {
  display: flex;
  flex-direction: column;
  justify-content: space-between;
  width: 100%;
  height: 100vh;
  box-sizing: border-box;
  padding: 12px 16px;
  background-color: #000000;
  color: #40ff5e;
  font-family: sans-serif;
}

.hud-header {
  display: flex;
  flex-direction: row;
  justify-content: space-between;
  align-items: center;
  padding-bottom: 6px;
  border-bottom: 1px solid rgba(64, 255, 94, 0.24);
}

.app-title {
  font-size: 13px;
  font-weight: 500;
  line-height: 18px;
  color: #40ff5e;
}

.chip-row {
  display: flex;
  flex-direction: row;
  align-items: center;
  gap: 6px;
}

.chip {
  font-size: 10px;
  line-height: 16px;
  color: rgba(64, 255, 94, 0.72);
  border: 1px solid rgba(64, 255, 94, 0.36);
  border-radius: 4px;
  padding: 1px 6px;
}

.status-panel {
  display: flex;
  flex-direction: column;
  gap: 8px;
  padding: 12px;
  border-radius: 6px;
  box-sizing: border-box;
}

.status-good {
  background-color: rgba(64, 255, 94, 0.04);
  border: 1px solid rgba(64, 255, 94, 0.36);
}

.status-caution {
  background-color: rgba(64, 255, 94, 0.08);
  border: 1px solid rgba(64, 255, 94, 0.72);
}

.status-slouch {
  background-color: rgba(64, 255, 94, 0.14);
  border: 2px dashed #40ff5e;
  animation-name: slouch-pulse;
  animation-duration: 1200ms;
  animation-iteration-count: infinite;
  animation-direction: alternate;
}

@keyframes slouch-pulse {
  0% {
    opacity: 0.72;
  }
  100% {
    opacity: 1;
  }
}

.status-top {
  display: flex;
  flex-direction: row;
  justify-content: space-between;
  align-items: center;
}

.status-badge {
  font-size: 15px;
  font-weight: 500;
  line-height: 20px;
  color: #40ff5e;
}

.angle-readout {
  font-family: monospace;
  font-size: 18px;
  font-weight: 500;
  line-height: 22px;
  color: #40ff5e;
}

.status-hint {
  font-size: 12px;
  line-height: 16px;
  color: rgba(64, 255, 94, 0.72);
}

.gauge-wrap {
  display: flex;
  flex-direction: column;
  gap: 4px;
  margin-top: 4px;
}

.gauge-track {
  position: relative;
  width: 100%;
  height: 14px;
  background-color: rgba(64, 255, 94, 0.08);
  border: 1px solid rgba(64, 255, 94, 0.24);
  border-radius: 4px;
}

.gauge-center {
  position: absolute;
  top: 0;
  left: 50%;
  width: 1px;
  height: 14px;
  background-color: rgba(64, 255, 94, 0.48);
}

.gauge-threshold {
  position: absolute;
  top: 0;
  width: 2px;
  height: 14px;
  background-color: rgba(64, 255, 94, 0.72);
}

.gauge-needle {
  position: absolute;
  top: 1px;
  width: 6px;
  height: 12px;
  margin-left: -3px;
  background-color: #40ff5e;
  border-radius: 2px;
}

.gauge-labels {
  display: flex;
  flex-direction: row;
  justify-content: space-between;
}

.gauge-label {
  font-family: monospace;
  font-size: 10px;
  line-height: 14px;
  color: rgba(64, 255, 94, 0.48);
}

.metrics-row {
  display: flex;
  flex-direction: row;
  align-items: center;
  justify-content: space-between;
  padding: 6px 8px;
  border-top: 1px solid rgba(64, 255, 94, 0.24);
  border-bottom: 1px solid rgba(64, 255, 94, 0.24);
}

.metric-cell {
  display: flex;
  flex-direction: column;
  align-items: center;
  flex: 1;
}

.metric-divider {
  width: 1px;
  height: 26px;
  background-color: rgba(64, 255, 94, 0.24);
}

.metric-label {
  font-size: 10px;
  line-height: 14px;
  color: rgba(64, 255, 94, 0.48);
}

.metric-value {
  font-family: monospace;
  font-size: 14px;
  font-weight: 500;
  line-height: 18px;
  color: #40ff5e;
}

.controls-row {
  display: flex;
  flex-direction: row;
  justify-content: space-between;
  gap: 8px;
}

.hud-btn {
  display: flex;
  flex: 1;
  align-items: center;
  justify-content: center;
  height: 32px;
  background-color: transparent;
  border: 1px solid rgba(64, 255, 94, 0.48);
  border-radius: 4px;
  box-sizing: border-box;
  padding: 0 4px;
}

.hud-btn-text {
  font-size: 11px;
  font-weight: 500;
  line-height: 16px;
  text-align: center;
  color: rgba(64, 255, 94, 0.72);
}

.hud-btn-focus {
  background-color: rgba(64, 255, 94, 0.14);
  border: 2px solid #40ff5e;
}

.hud-btn-focus .hud-btn-text {
  color: #40ff5e;
}

.footer-note {
  font-family: monospace;
  font-size: 10px;
  line-height: 14px;
  text-align: center;
  color: rgba(64, 255, 94, 0.48);
}
</style>
