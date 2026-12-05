<script def>
{
  "navigationBarTitleText": "3초 외출 브리핑"
}
</script>

<script setup>
import { BRIEFING_API_BASE_URL, ROUTE_PRESETS } from '../../config.js';

const GPS_TIMEOUT_MS = 4000;
const REQUEST_TIMEOUT_MS = 10000;

function formatSlotWidth(rainProb) {
  const numeric = Number(rainProb || 0);
  if (numeric <= 0) return 6;
  return Math.min(100, Math.max(10, Math.round(numeric)));
}

function formatObservedClock(isoText) {
  if (typeof isoText !== 'string' || isoText.length < 16) {
    return '--:--';
  }
  return isoText.slice(11, 16);
}

function getCurrentCoordsOnce() {
  return new Promise((resolve) => {
    if (typeof navigator === 'undefined' || !navigator.geolocation || !navigator.geolocation.getCurrentPosition) {
      resolve({ coords: null, note: 'GPS 미지원 · 기본역 사용' });
      return;
    }

    let settled = false;
    const finish = (value) => {
      if (settled) return;
      settled = true;
      resolve(value);
    };

    const guardTimer = setTimeout(() => {
      finish({ coords: null, note: 'GPS 시간초과 · 기본역 사용' });
    }, GPS_TIMEOUT_MS + 300);

    try {
      navigator.geolocation.getCurrentPosition(
        (pos) => {
          clearTimeout(guardTimer);
          const lat = pos && pos.coords ? pos.coords.latitude : NaN;
          const lng = pos && pos.coords ? pos.coords.longitude : NaN;
          if (Number.isFinite(lat) && Number.isFinite(lng)) {
            finish({ coords: { lat, lng }, note: 'GPS 기준' });
          } else {
            finish({ coords: null, note: 'GPS 좌표 없음 · 기본역 사용' });
          }
        },
        () => {
          clearTimeout(guardTimer);
          finish({ coords: null, note: 'GPS 권한 거부 · 기본역 사용' });
        },
        { enableHighAccuracy: false, timeout: GPS_TIMEOUT_MS, maximumAge: 60000 },
      );
    } catch (_err) {
      clearTimeout(guardTimer);
      finish({ coords: null, note: 'GPS 조회 실패 · 기본역 사용' });
    }
  });
}

export default {
  data: {
    presetIndex: 0,
    presetCount: ROUTE_PRESETS.length,
    presetTag: ROUTE_PRESETS[0].tag,
    routeTitle: ROUTE_PRESETS[0].shortLabel,
    status: 'loading',
    statusBadge: 'SYNC',
    errorMessage: '',
    gpsNote: '',
    updatedClock: '--:--',
    focusIndex: 2,
    umbrellaLevel: 'NONE',
    umbrellaBadge: '[...] 브리핑 조회 중',
    umbrellaReason: 'Google Maps 경로와 실시간 날씨를 불러오고 있습니다.',
    routeHeadline: '--분 · --km',
    routeDetail: '경로 계산 중',
    routeSourceTag: 'ROUTES',
    tempLine: '기온 확인 중',
    clothingLine: '--',
    airLine: 'PM2.5 확인 중',
    timeline: [
      { label: '지금', rainProb: 0, barWidth: 6 },
      { label: '+1h', rainProb: 0, barWidth: 6 },
      { label: '+4h', rainProb: 0, barWidth: 6 },
      { label: '+8h', rainProb: 0, barWidth: 6 },
    ],
  },

  onLoad() {
    this._abortController = null;
    this._requestSeq = 0;
    const app = typeof getApp === 'function' ? getApp() : null;
    const savedIndex = app && app.globalData ? Number(app.globalData.lastPresetIndex || 0) : 0;
    const safeIndex = savedIndex >= 0 && savedIndex < ROUTE_PRESETS.length ? savedIndex : 0;
    this.selectPreset(safeIndex, true);
  },

  onShow() {
    if (this.data.status === 'error') {
      this.fetchBriefing();
    }
  },

  onHide() {
    this.cancelPendingRequest();
  },

  onUnload() {
    this.cancelPendingRequest();
  },

  onNetworkStatus(event) {
    if (event && event.online === false) {
      this.setData({ statusBadge: 'OFFLINE' });
    } else if (this.data.status === 'error') {
      this.fetchBriefing();
    }
  },

  cancelPendingRequest() {
    if (this._abortController) {
      try {
        this._abortController.abort();
      } catch (_err) {
        // Ignore already-aborted controllers.
      }
      this._abortController = null;
    }
  },

  selectPreset(nextIndex, shouldFetch) {
    const count = ROUTE_PRESETS.length;
    const normalized = ((nextIndex % count) + count) % count;
    const preset = ROUTE_PRESETS[normalized];
    const app = typeof getApp === 'function' ? getApp() : null;
    if (app && app.globalData) {
      app.globalData.lastPresetIndex = normalized;
    }

    this.setData({
      presetIndex: normalized,
      presetTag: preset.tag,
      routeTitle: preset.shortLabel,
      gpsNote: '',
    });

    if (shouldFetch) {
      this.fetchBriefing();
    }
  },

  async fetchBriefing() {
    this.cancelPendingRequest();
    const seq = ++this._requestSeq;
    const preset = ROUTE_PRESETS[this.data.presetIndex] || ROUTE_PRESETS[0];

    this.setData({
      status: 'loading',
      statusBadge: 'SYNC',
      errorMessage: '',
      umbrellaBadge: '[...] 확인 중',
      umbrellaReason: preset.useGps ? 'GPS 및 경로·날씨 조회 중' : '경로·날씨 조회 중',
    });

    let gpsQuery = '';
    let gpsNote = '';
    if (preset.useGps) {
      const gpsResult = await getCurrentCoordsOnce();
      if (seq !== this._requestSeq) return;
      gpsNote = gpsResult.note;
      if (gpsResult.coords) {
        gpsQuery = `&lat=${gpsResult.coords.lat.toFixed(5)}&lng=${gpsResult.coords.lng.toFixed(5)}`;
      }
    }

    const controller = typeof AbortController !== 'undefined' ? new AbortController() : null;
    this._abortController = controller;
    const requestUrl = `${BRIEFING_API_BASE_URL}/api/briefing?preset=${encodeURIComponent(preset.id)}${gpsQuery}`;

    try {
      const fetchOptions = {
        method: 'GET',
        timeout: REQUEST_TIMEOUT_MS,
      };
      if (controller) {
        fetchOptions.signal = controller.signal;
      }

      const response = await fetch(requestUrl, fetchOptions);
      if (seq !== this._requestSeq) return;

      if (!response.ok) {
        throw new Error(`HTTP ${response.status}`);
      }

      const payload = await response.json();
      if (seq !== this._requestSeq) return;

      const rawTimeline = payload.weather && Array.isArray(payload.weather.timeline)
        ? payload.weather.timeline
        : [];

      const timeline = rawTimeline.slice(0, 4).map((slot) => ({
        label: String(slot.label || '--'),
        rainProb: Number(slot.rainProb || 0),
        barWidth: formatSlotWidth(slot.rainProb),
      }));

      const umbrella = payload.umbrella || {};
      const route = payload.route || {};
      const weather = payload.weather || {};

      this.setData({
        status: 'ready',
        statusBadge: route.source === 'google_routes_v2' ? 'LIVE' : 'WEATHER',
        errorMessage: '',
        gpsNote: payload.usedGps ? 'GPS 적용' : gpsNote,
        updatedClock: formatObservedClock(payload.updatedAt),
        umbrellaLevel: String(umbrella.level || 'NONE'),
        umbrellaBadge: String(umbrella.badge || '[OK] 우산 불필요'),
        umbrellaReason: String(umbrella.reason || ''),
        routeHeadline: String(route.headline || '--분 · --km'),
        routeDetail: String(route.detail || ''),
        routeSourceTag: route.source === 'google_routes_v2' ? 'GOOGLE ROUTES' : 'ROUTE FALLBACK',
        tempLine: String(weather.tempLine || ''),
        clothingLine: String(weather.clothing || ''),
        airLine: String(weather.airLine || ''),
        timeline: timeline.length > 0 ? timeline : this.data.timeline,
      });
    } catch (err) {
      if (seq !== this._requestSeq) return;
      if (err && err.name === 'AbortError') return;

      const detail = err && err.message ? err.message : '네트워크 오류';
      this.setData({
        status: 'error',
        statusBadge: 'ERR',
        errorMessage: `브리핑 조회 실패 (${detail}) · Enter로 재시도`,
        umbrellaLevel: 'FOLDABLE',
        umbrellaBadge: '[!] 연결 오류',
        umbrellaReason: `서버 응답을 받지 못했습니다 (${detail})`,
      });
    } finally {
      if (this._abortController === controller) {
        this._abortController = null;
      }
    }
  },

  handlePrevPreset() {
    this.setData({ focusIndex: 0 });
    this.selectPreset(this.data.presetIndex - 1, true);
  },

  handleNextPreset() {
    this.setData({ focusIndex: 1 });
    this.selectPreset(this.data.presetIndex + 1, true);
  },

  handleRefresh() {
    this.setData({ focusIndex: 2 });
    this.fetchBriefing();
  },

  onKeyUp(event) {
    const code = event && event.code ? event.code : '';
    if (code === 'ArrowUp') {
      if (typeof event.preventDefault === 'function') event.preventDefault();
      this.handlePrevPreset();
      return;
    }
    if (code === 'ArrowDown') {
      if (typeof event.preventDefault === 'function') event.preventDefault();
      this.handleNextPreset();
      return;
    }
    if (code === 'Enter' || code === 'GlobalHook') {
      if (typeof event.preventDefault === 'function') event.preventDefault();
      this.handleRefresh();
    }
  },
};
</script>

<page>
  <view class="hud">
    <view class="top-bar">
      <view class="route-ident">
        <text class="preset-pill">{{ presetTag }} {{ presetIndex + 1 }}/{{ presetCount }}</text>
        <text class="route-title">{{ routeTitle }}</text>
      </view>
      <view class="status-group">
        <text class="clock-text">{{ updatedClock }}</text>
        <text class="status-pill">{{ statusBadge }}</text>
      </view>
    </view>

    <view class="verdict-panel {{ umbrellaLevel === 'REQUIRED' ? 'verdict-required' : (umbrellaLevel === 'FOLDABLE' ? 'verdict-foldable' : 'verdict-none') }}">
      <view class="verdict-top">
        <text class="verdict-badge">{{ umbrellaBadge }}</text>
        <text class="gps-note" wx:if="{{ gpsNote }}">{{ gpsNote }}</text>
      </view>
      <text class="verdict-reason">{{ umbrellaReason }}</text>
    </view>

    <view class="metrics-row">
      <view class="metric-panel">
        <text class="panel-label">{{ routeSourceTag }}</text>
        <text class="metric-value">{{ routeHeadline }}</text>
        <text class="metric-sub">{{ routeDetail }}</text>
      </view>

      <view class="metric-panel">
        <text class="panel-label">WEATHER · CLOTHING</text>
        <text class="metric-value-sm">{{ clothingLine }}</text>
        <text class="metric-sub">{{ tempLine }}</text>
        <text class="metric-sub-dim">{{ airLine }}</text>
      </view>
    </view>

    <view class="timeline-panel">
      <text class="panel-label">RAIN TIMELINE (ORIGIN / DEST MAX)</text>
      <view class="timeline-grid">
        <view class="slot-item" wx:for="{{ timeline }}" wx:key="label">
          <view class="slot-head">
            <text class="slot-label">{{ item.label }}</text>
            <text class="slot-prob">{{ item.rainProb }}%</text>
          </view>
          <view class="bar-track">
            <view class="bar-fill" style="width: {{ item.barWidth }}%;"></view>
          </view>
        </view>
      </view>
    </view>

    <view class="error-banner" wx:if="{{ status === 'error' }}">
      <text class="error-text">{{ errorMessage }}</text>
    </view>

    <view class="control-bar">
      <view class="button-row">
        <button class="hud-btn {{ focusIndex === 0 ? 'hud-btn-focus' : '' }}" bindtap="handlePrevPreset">이전 경로</button>
        <button class="hud-btn {{ focusIndex === 1 ? 'hud-btn-focus' : '' }}" bindtap="handleNextPreset">다음 경로</button>
        <button class="hud-btn {{ focusIndex === 2 ? 'hud-btn-focus' : '' }}" bindtap="handleRefresh">새로고침</button>
      </view>
      <text class="key-hint">▲▼ 경로 · ● 갱신</text>
    </view>
  </view>
</page>

<style>
.hud {
  --hud-ink: #40ff5e;
  --hud-ink-primary: rgba(64, 255, 94, 0.78);
  --hud-ink-secondary: rgba(64, 255, 94, 0.52);
  --hud-line-strong: rgba(64, 255, 94, 0.78);
  --hud-line-default: rgba(64, 255, 94, 0.44);
  --hud-line-muted: rgba(64, 255, 94, 0.24);
  --hud-tint-active: rgba(64, 255, 94, 0.14);
  --hud-tint-subtle: rgba(64, 255, 94, 0.06);

  display: flex;
  flex-direction: column;
  justify-content: space-between;
  width: 100%;
  height: 100vh;
  padding: 12px 16px;
  box-sizing: border-box;
  background-color: #000000;
  color: var(--hud-ink);
  font-family: sans-serif;
  gap: 8px;
}

.top-bar {
  display: flex;
  flex-direction: row;
  justify-content: space-between;
  align-items: center;
  padding-bottom: 6px;
  border-bottom: 1px solid var(--hud-line-muted);
  gap: 8px;
}

.route-ident {
  display: flex;
  flex-direction: row;
  align-items: center;
  gap: 8px;
  flex: 1;
  overflow: hidden;
}

.preset-pill {
  font-size: 11px;
  font-weight: 500;
  line-height: 14px;
  color: var(--hud-ink);
  border: 1px solid var(--hud-line-default);
  border-radius: 4px;
  padding: 2px 6px;
  white-space: nowrap;
}

.route-title {
  font-size: 14px;
  font-weight: 500;
  line-height: 18px;
  color: var(--hud-ink);
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
}

.status-group {
  display: flex;
  flex-direction: row;
  align-items: center;
  gap: 6px;
}

.clock-text {
  font-family: monospace;
  font-size: 11px;
  color: var(--hud-ink-secondary);
}

.status-pill {
  font-family: monospace;
  font-size: 10px;
  line-height: 13px;
  color: var(--hud-ink-primary);
  border: 1px solid var(--hud-line-muted);
  border-radius: 4px;
  padding: 2px 5px;
}

.verdict-panel {
  display: flex;
  flex-direction: column;
  padding: 10px 12px;
  border-radius: 6px;
  gap: 4px;
}

.verdict-required {
  border: 2px solid var(--hud-ink);
  background-color: var(--hud-tint-active);
}

.verdict-foldable {
  border: 1px dashed var(--hud-line-strong);
  background-color: var(--hud-tint-subtle);
}

.verdict-none {
  border: 1px solid var(--hud-line-default);
  background-color: #000000;
}

.verdict-top {
  display: flex;
  flex-direction: row;
  justify-content: space-between;
  align-items: center;
  gap: 8px;
}

.verdict-badge {
  font-size: 20px;
  font-weight: 600;
  line-height: 24px;
  color: var(--hud-ink);
}

.gps-note {
  font-size: 11px;
  color: var(--hud-ink-secondary);
  white-space: nowrap;
}

.verdict-reason {
  font-size: 13px;
  line-height: 18px;
  color: var(--hud-ink-primary);
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
}

.metrics-row {
  display: flex;
  flex-direction: row;
  gap: 8px;
  flex: 1;
}

.metric-panel {
  display: flex;
  flex-direction: column;
  flex: 1;
  padding: 8px 10px;
  border: 1px solid var(--hud-line-muted);
  border-radius: 6px;
  gap: 4px;
  overflow: hidden;
}

.panel-label {
  font-size: 10px;
  font-weight: 500;
  line-height: 13px;
  color: var(--hud-ink-secondary);
}

.metric-value {
  font-family: monospace;
  font-size: 16px;
  font-weight: 600;
  line-height: 20px;
  color: var(--hud-ink);
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
}

.metric-value-sm {
  font-size: 14px;
  font-weight: 600;
  line-height: 19px;
  color: var(--hud-ink);
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
}

.metric-sub {
  font-size: 12px;
  line-height: 16px;
  color: var(--hud-ink-primary);
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
}

.metric-sub-dim {
  font-size: 11px;
  line-height: 15px;
  color: var(--hud-ink-secondary);
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
}

.timeline-panel {
  display: flex;
  flex-direction: column;
  padding: 8px 10px;
  border: 1px solid var(--hud-line-muted);
  border-radius: 6px;
  gap: 6px;
}

.timeline-grid {
  display: flex;
  flex-direction: row;
  gap: 8px;
}

.slot-item {
  display: flex;
  flex-direction: column;
  flex: 1;
  gap: 4px;
}

.slot-head {
  display: flex;
  flex-direction: row;
  justify-content: space-between;
  align-items: center;
}

.slot-label {
  font-size: 11px;
  color: var(--hud-ink-secondary);
}

.slot-prob {
  font-family: monospace;
  font-size: 11px;
  font-weight: 500;
  color: var(--hud-ink);
}

.bar-track {
  width: 100%;
  height: 5px;
  border-radius: 2px;
  background-color: var(--hud-tint-active);
  overflow: hidden;
}

.bar-fill {
  height: 5px;
  border-radius: 2px;
  background-color: var(--hud-ink);
}

.error-banner {
  padding: 4px 8px;
  border: 1px dashed var(--hud-line-strong);
  border-radius: 4px;
}

.error-text {
  font-size: 11px;
  color: var(--hud-ink);
}

.control-bar {
  display: flex;
  flex-direction: row;
  justify-content: space-between;
  align-items: center;
  padding-top: 4px;
  gap: 8px;
}

.button-row {
  display: flex;
  flex-direction: row;
  gap: 6px;
}

.hud-btn {
  padding: 4px 10px;
  border: 1px solid var(--hud-line-default);
  border-radius: 4px;
  background-color: #000000;
  color: var(--hud-ink-primary);
  font-size: 11px;
  line-height: 16px;
  text-align: center;
}

.hud-btn-focus {
  border: 2px solid var(--hud-ink);
  background-color: var(--hud-tint-active);
  color: var(--hud-ink);
}

.key-hint {
  font-size: 10px;
  color: var(--hud-ink-secondary);
  white-space: nowrap;
}
</style>
