<script def>
{
  "navigationBarTitleText": "3초 외출 브리핑"
}
</script>

<script setup>
import { BRIEFING_API_BASE_URL, ROUTE_PRESETS } from '../../config.js';

const GPS_TIMEOUT_MS = 4000;
const REQUEST_TIMEOUT_MS = 15000;
const VOICE_DEBOUNCE_MS = 600;
const VOICE_WAKEUP_DELAY_MS = 250;
const VOICE_BUSY_RETRY_DELAY_MS = 450;
const FETCH_MAX_ATTEMPTS = 3;
const FETCH_RETRY_DELAYS_MS = [900, 1800];

function waitMs(ms) {
  return new Promise((resolve) => {
    setTimeout(resolve, ms);
  });
}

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

function buildCompactTempLine(weather, fallbackLine) {
  if (weather && weather.origin && weather.destination) {
    const oTemp = weather.origin.tempC;
    const oFeels = weather.origin.feelsLikeC;
    const dTemp = weather.destination.tempC;
    return `출발 ${oTemp}°(체감 ${oFeels}°) → 도착 ${dTemp}°`;
  }
  return String(fallbackLine || '');
}

function extractTranscript(event) {
  const results = event && event.results ? event.results : null;
  if (!results || results.length === 0) {
    return { transcript: '', isFinal: false };
  }
  const latest = results[results.length - 1] || results[0];
  const alt = latest && latest[0] ? latest[0] : null;
  const transcript = alt && alt.transcript ? String(alt.transcript).trim() : '';
  // Treat undefined isFinal as final for simulator/host bridges that only emit final results.
  const isFinal = latest && typeof latest.isFinal === 'boolean' ? latest.isFinal : true;
  return { transcript, isFinal };
}

function getCurrentCoordsOnce() {
  return new Promise((resolve) => {
    if (typeof navigator === 'undefined' || !navigator.geolocation || !navigator.geolocation.getCurrentPosition) {
      resolve({ coords: null, note: 'GPS 미지원 · 기본역' });
      return;
    }

    let settled = false;
    const finish = (value) => {
      if (settled) return;
      settled = true;
      resolve(value);
    };

    const guardTimer = setTimeout(() => {
      finish({ coords: null, note: 'GPS 시간초과 · 기본역' });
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
            finish({ coords: null, note: 'GPS 좌표 없음 · 기본역' });
          }
        },
        () => {
          clearTimeout(guardTimer);
          finish({ coords: null, note: 'GPS 거부 · 기본역' });
        },
        { enableHighAccuracy: false, timeout: GPS_TIMEOUT_MS, maximumAge: 60000 },
      );
    } catch (_err) {
      clearTimeout(guardTimer);
      finish({ coords: null, note: 'GPS 오류 · 기본역' });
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
    lastAction: 'voice',
    listening: false,
    voiceBannerText: '',
    customVoiceQuery: '',
    umbrellaLevel: 'NONE',
    umbrellaBadge: '[...] 브리핑 조회 중',
    umbrellaReason: 'Google Maps 경로와 실시간 날씨를 불러오고 있습니다.',
    routeHeadline: '--분 · --km',
    routeDetail: '경로 계산 중',
    routeSourceTag: 'GOOGLE ROUTES',
    tempLine: '기온 확인 중',
    clothingLine: '--',
    airLine: 'PM2.5 확인 중',
    slot0Label: '지금',
    slot0Prob: 0,
    slot0Width: 6,
    slot1Label: '+1h',
    slot1Prob: 0,
    slot1Width: 6,
    slot2Label: '+4h',
    slot2Prob: 0,
    slot2Width: 6,
    slot3Label: '+8h',
    slot3Prob: 0,
    slot3Width: 6,
  },

  onLoad() {
    this._abortController = null;
    this._recognition = null;
    this._voiceRetryTimer = null;
    this._voiceStartedAt = 0;
    this._voiceReceivedResult = false;
    this._voiceHadError = false;
    this._voiceBusyRetried = false;
    this._hasLoadedOnce = false;
    this._lastInterimTranscript = '';
    this._requestSeq = 0;
    const app = typeof getApp === 'function' ? getApp() : null;
    const savedIndex = app && app.globalData ? Number(app.globalData.lastPresetIndex || 0) : 0;
    const safeIndex = savedIndex >= 0 && savedIndex < ROUTE_PRESETS.length ? savedIndex : 0;
    this.selectPreset(safeIndex, true);
  },

  onShow() {
    if (this.data.status === 'error') {
      this.fetchBriefing(this.data.customVoiceQuery);
    }
  },

  onHide() {
    this.cancelPendingRequest();
    this.stopVoiceRecognition(true);
  },

  onUnload() {
    this.cancelPendingRequest();
    this.stopVoiceRecognition(true);
  },

  onNetworkStatus(event) {
    if (event && event.online === false) {
      this.setData({ statusBadge: 'OFFLINE' });
    } else if (this.data.status === 'error') {
      this.fetchBriefing(this.data.customVoiceQuery);
    }
  },

  onVoiceWakeup(event) {
    console.log('[Voice] onVoiceWakeup', event ? JSON.stringify(event) : '');
    if (event && typeof event.preventDefault === 'function') {
      event.preventDefault();
    }
    const directText = event && (event.text || event.transcript) ? String(event.text || event.transcript).trim() : '';
    if (directText) {
      this.applyVoiceDestination(directText);
      return;
    }
    this.clearVoiceTimer();
    this.setData({
      listening: true,
      statusBadge: 'MIC',
      voiceBannerText: '[MIC] 음성 스트림 준비 중...',
    });
    // Wait briefly for the host wakeup ASR stream to release before opening a new stream.
    this._voiceRetryTimer = setTimeout(() => {
      this._voiceRetryTimer = null;
      this.startVoiceDestination(false);
    }, VOICE_WAKEUP_DELAY_MS);
  },

  clearVoiceTimer() {
    if (this._voiceRetryTimer) {
      clearTimeout(this._voiceRetryTimer);
      this._voiceRetryTimer = null;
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

  stopVoiceRecognition(abortNow) {
    this.clearVoiceTimer();
    const recognition = this._recognition;
    if (!recognition) {
      if (this.data.listening) {
        this.setData({ listening: false });
      }
      return;
    }
    this._recognition = null;
    recognition.onstart = null;
    recognition.onaudiostart = null;
    recognition.onspeechstart = null;
    recognition.onresult = null;
    recognition.onnomatch = null;
    recognition.onerror = null;
    recognition.onend = null;
    try {
      if (abortNow) {
        recognition.abort();
      } else {
        recognition.stop();
      }
    } catch (_err) {
      // Ignore stop/abort errors on closed sessions.
    }
    this.setData({ listening: false });
  },

  startVoiceDestination(isRetry) {
    const now = Date.now();
    this.clearVoiceTimer();
    // Prevent duplicate Temple tap / Enter+GlobalHook bursts from immediately cancelling recognition.
    if (!isRetry && this._recognition) {
      if (now - this._voiceStartedAt < VOICE_DEBOUNCE_MS) {
        console.log('[Voice] ignored duplicate trigger within debounce window');
        return;
      }
      console.log('[Voice] manual stop requested');
      this.stopVoiceRecognition(true);
      this.setData({
        statusBadge: this.data.status === 'ready' ? 'LIVE' : 'IDLE',
        voiceBannerText: '[MIC] 음성 입력 중지됨 · Click으로 다시 시작',
      });
      return;
    }

    if (this._recognition) {
      this.stopVoiceRecognition(true);
    }

    if (typeof SpeechRecognition === 'undefined') {
      console.log('[Voice] SpeechRecognition API unavailable');
      this.setData({
        voiceBannerText: '[!] 이 환경에서 SpeechRecognition 미지원',
      });
      return;
    }

    let recognition;
    try {
      recognition = new SpeechRecognition();
    } catch (err) {
      const detail = err && err.message ? err.message : '초기화 실패';
      console.log('[Voice] constructor error:', detail);
      this.setData({
        voiceBannerText: `[!] 음성 초기화 실패 (${detail})`,
      });
      return;
    }

    // Leave lang empty so the runtime/host uses its configured recognition language without rejecting locale.
    recognition.lang = '';
    recognition.continuous = false;
    recognition.interimResults = true;
    recognition.maxAlternatives = 1;

    this._recognition = recognition;
    this._voiceStartedAt = now;
    this._voiceReceivedResult = false;
    this._voiceHadError = false;
    if (!isRetry) {
      this._voiceBusyRetried = false;
    }
    this._lastInterimTranscript = '';

    recognition.onstart = () => {
      console.log('[Voice] onstart');
      this.setData({
        listening: true,
        statusBadge: 'MIC',
        voiceBannerText: '[MIC] 듣는 중... 목적지를 말하세요 (예: 판교역)',
      });
    };

    recognition.onaudiostart = () => {
      console.log('[Voice] onaudiostart');
    };

    recognition.onspeechstart = () => {
      console.log('[Voice] onspeechstart');
      this.setData({
        voiceBannerText: '[MIC] 음성 감지됨...',
      });
    };

    recognition.onresult = (event) => {
      const { transcript, isFinal } = extractTranscript(event);
      console.log('[Voice] onresult:', transcript, 'isFinal:', isFinal);
      if (!transcript) return;

      this._lastInterimTranscript = transcript;
      this.setData({
        voiceBannerText: `[MIC] "${transcript}"`,
      });

      if (isFinal) {
        this._voiceReceivedResult = true;
        // Abort immediately once final text is captured so the host releases its ASR stream right away.
        this.stopVoiceRecognition(true);
        this.applyVoiceDestination(transcript);
      }
    };

    recognition.onnomatch = () => {
      console.log('[Voice] onnomatch');
      this._voiceHadError = true;
      this.setData({
        voiceBannerText: '[MIC] 인식 결과 없음 · 다시 Click 후 말하세요',
      });
    };

    recognition.onerror = (event) => {
      const errCode = event && event.error ? String(event.error) : 'unknown';
      const errMsg = event && event.message ? String(event.message) : '';
      console.log('[Voice] onerror:', errCode, errMsg);
      this._voiceHadError = true;

      const isStreamAlreadyActive = /already active/i.test(errMsg);
      if (isStreamAlreadyActive && !this._voiceBusyRetried) {
        this._voiceBusyRetried = true;
        this.stopVoiceRecognition(true);
        this.setData({
          listening: true,
          statusBadge: 'MIC',
          voiceBannerText: '[MIC] 기존 음성 스트림 정리 후 재시작 중...',
        });
        this._voiceRetryTimer = setTimeout(() => {
          this._voiceRetryTimer = null;
          this.startVoiceDestination(true);
        }, VOICE_BUSY_RETRY_DELAY_MS);
        return;
      }

      this.stopVoiceRecognition(true);
      const summary = errMsg ? `${errCode}: ${errMsg}` : errCode;
      this.setData({
        statusBadge: 'ERR',
        voiceBannerText: `[MIC 오류] ${summary}`,
      });
    };

    recognition.onend = () => {
      console.log('[Voice] onend, receivedResult:', this._voiceReceivedResult, 'hadError:', this._voiceHadError);
      const pending = this._lastInterimTranscript;
      const gotResult = this._voiceReceivedResult;
      const hadError = this._voiceHadError;
      this._recognition = null;
      this._lastInterimTranscript = '';
      this.setData({ listening: false });

      if (!gotResult && pending) {
        this.applyVoiceDestination(pending);
        return;
      }

      if (!gotResult && !hadError) {
        this.setData({
          statusBadge: this.data.status === 'ready' ? 'LIVE' : 'IDLE',
          voiceBannerText: '[MIC] 음성 미감지 · Click 후 Voice Input 입력/발화',
        });
      }
    };

    this.setData({
      listening: true,
      lastAction: 'voice',
      statusBadge: 'MIC',
      errorMessage: '',
      voiceBannerText: '[MIC] 음성 인식 시작 중...',
    });

    try {
      console.log('[Voice] calling recognition.start()');
      recognition.start();
    } catch (err) {
      this._recognition = null;
      const detail = err && err.message ? err.message : 'start 실패';
      console.log('[Voice] start() threw:', detail);
      this.setData({
        listening: false,
        statusBadge: 'ERR',
        voiceBannerText: `[MIC 시작 실패] ${detail}`,
      });
    }
  },

  applyVoiceDestination(utterance) {
    const clean = String(utterance || '').trim();
    if (!clean) return;
    console.log('[Voice] applyVoiceDestination:', clean);
    this.setData({
      presetTag: 'VOICE',
      routeTitle: `음성 · ${clean}`,
      customVoiceQuery: clean,
      voiceBannerText: `[VOICE] "${clean}" 경로 조회 중...`,
    });
    this.fetchBriefing(clean);
  },

  selectPreset(nextIndex, shouldFetch) {
    this.stopVoiceRecognition(true);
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
      customVoiceQuery: '',
      voiceBannerText: '',
    });

    if (shouldFetch) {
      this.fetchBriefing('');
    }
  },

  async fetchBriefing(voiceOverride) {
    this.cancelPendingRequest();
    const seq = ++this._requestSeq;
    const preset = ROUTE_PRESETS[this.data.presetIndex] || ROUTE_PRESETS[0];
    const voiceQuery = typeof voiceOverride === 'string' ? voiceOverride.trim() : '';
    const isVoiceMode = voiceQuery.length > 0;

    this.setData({
      status: 'loading',
      statusBadge: 'SYNC',
      errorMessage: '',
      umbrellaBadge: '[...] 확인 중',
      umbrellaReason: isVoiceMode
        ? `"${voiceQuery}" 경로·날씨 조회 중`
        : preset.useGps
          ? 'GPS 및 경로·날씨 조회 중'
          : '경로·날씨 조회 중',
    });

    let gpsQuery = '';
    let gpsNote = '';
    if (preset.useGps || isVoiceMode) {
      const gpsResult = await getCurrentCoordsOnce();
      if (seq !== this._requestSeq) return;
      gpsNote = gpsResult.note;
      if (gpsResult.coords) {
        gpsQuery = `&lat=${gpsResult.coords.lat.toFixed(5)}&lng=${gpsResult.coords.lng.toFixed(5)}`;
      }
    }

    const voiceParam = isVoiceMode ? `&voice=${encodeURIComponent(voiceQuery)}` : '';
    const requestUrl = `${BRIEFING_API_BASE_URL}/api/briefing?preset=${encodeURIComponent(preset.id)}${gpsQuery}${voiceParam}`;

    let lastError = null;
    for (let attempt = 1; attempt <= FETCH_MAX_ATTEMPTS; attempt += 1) {
      if (seq !== this._requestSeq) return;

      const controller = typeof AbortController !== 'undefined' ? new AbortController() : null;
      this._abortController = controller;

      try {
        if (attempt > 1) {
          this.setData({
            statusBadge: `RETRY ${attempt}`,
            umbrellaBadge: `[...] 재연결 중 (${attempt}/${FETCH_MAX_ATTEMPTS})`,
            umbrellaReason: '글래스 네트워크 프록시에 다시 연결하는 중입니다.',
          });
        }

        const fetchOptions = {
          method: 'GET',
          timeout: REQUEST_TIMEOUT_MS,
        };
        if (controller) {
          fetchOptions.signal = controller.signal;
        }

        console.log(`[Briefing] fetch attempt ${attempt}/${FETCH_MAX_ATTEMPTS}:`, requestUrl);
        const response = await fetch(requestUrl, fetchOptions);
        if (seq !== this._requestSeq) return;

        if (!response.ok) {
          const httpErr = new Error(`HTTP ${response.status}`);
          httpErr.retryable = response.status >= 500 || response.status === 429;
          throw httpErr;
        }

        const payload = await response.json();
        if (seq !== this._requestSeq) return;

        const rawTimeline = payload.weather && Array.isArray(payload.weather.timeline)
          ? payload.weather.timeline
          : [];
        const s0 = rawTimeline[0] || { label: '지금', rainProb: 0 };
        const s1 = rawTimeline[1] || { label: '+1h', rainProb: 0 };
        const s2 = rawTimeline[2] || { label: '+4h', rainProb: 0 };
        const s3 = rawTimeline[3] || { label: '+8h', rainProb: 0 };

        const umbrella = payload.umbrella || {};
        const route = payload.route || {};
        const weather = payload.weather || {};
        const resolvedGpsNote = payload.gpsNotice
          ? String(payload.gpsNotice)
          : payload.usedGps
            ? 'GPS 적용'
            : (isVoiceMode ? '기본역 출발' : gpsNote);

        this._hasLoadedOnce = true;
        this.setData({
          status: 'ready',
          statusBadge: route.source === 'google_routes_v2' ? 'LIVE' : 'WEATHER',
          errorMessage: '',
          routeTitle: String(payload.routeTitle || this.data.routeTitle),
          gpsNote: resolvedGpsNote,
          voiceBannerText: isVoiceMode ? `[VOICE] "${voiceQuery}"` : '',
          updatedClock: formatObservedClock(payload.updatedAt),
          umbrellaLevel: String(umbrella.level || 'NONE'),
          umbrellaBadge: String(umbrella.badge || '[OK] 우산 불필요'),
          umbrellaReason: String(umbrella.reason || ''),
          routeHeadline: String(route.headline || '--분 · --km'),
          routeDetail: String(route.detail || ''),
          routeSourceTag: route.source === 'google_routes_v2' ? 'GOOGLE ROUTES' : 'ROUTE FALLBACK',
          tempLine: buildCompactTempLine(weather, weather.tempLine),
          clothingLine: String(weather.clothing || ''),
          airLine: String(weather.airLine || ''),
          slot0Label: String(s0.label || '지금'),
          slot0Prob: Number(s0.rainProb || 0),
          slot0Width: formatSlotWidth(s0.rainProb),
          slot1Label: String(s1.label || '+1h'),
          slot1Prob: Number(s1.rainProb || 0),
          slot1Width: formatSlotWidth(s1.rainProb),
          slot2Label: String(s2.label || '+4h'),
          slot2Prob: Number(s2.rainProb || 0),
          slot2Width: formatSlotWidth(s2.rainProb),
          slot3Label: String(s3.label || '+8h'),
          slot3Prob: Number(s3.rainProb || 0),
          slot3Width: formatSlotWidth(s3.rainProb),
        });
        return;
      } catch (err) {
        if (seq !== this._requestSeq) return;
        if (err && err.name === 'AbortError') return;

        lastError = err;
        const canRetry = err && err.retryable !== false && attempt < FETCH_MAX_ATTEMPTS;
        console.log(`[Briefing] attempt ${attempt} failed:`, err && err.message ? err.message : err);
        if (canRetry) {
          const delayMs = FETCH_RETRY_DELAYS_MS[attempt - 1] || 1500;
          await waitMs(delayMs);
          continue;
        }
        break;
      } finally {
        if (this._abortController === controller) {
          this._abortController = null;
        }
      }
    }

    if (seq !== this._requestSeq) return;
    const detail = lastError && lastError.message ? lastError.message : '네트워크 오류';
    const nextState = {
      status: 'error',
      statusBadge: 'ERR',
      errorMessage: `연결 실패 (${detail}) · Swipe로 재시도`,
    };
    if (!this._hasLoadedOnce) {
      nextState.umbrellaLevel = 'FOLDABLE';
      nextState.umbrellaBadge = '[!] 네트워크 확인';
      nextState.umbrellaReason = `폰 연결 후 Swipe로 다시 시도하세요 (${detail})`;
    }
    this.setData(nextState);
  },

  handleDefaultPreset() {
    this.setData({ lastAction: 'preset' });
    this.selectPreset(0, true);
  },

  onKeyUp(event) {
    const code = event && event.code ? event.code : '';
    console.log('[Voice] onKeyUp code:', code);
    if (code === 'ArrowUp' || code === 'ArrowDown') {
      if (typeof event.preventDefault === 'function') event.preventDefault();
      this.handleDefaultPreset();
      return;
    }
    if (code === 'Enter' || code === 'GlobalHook') {
      if (typeof event.preventDefault === 'function') event.preventDefault();
      this.startVoiceDestination(false);
    }
  },
};
</script>

<page>
  <view class="hud">
    <view class="top-bar">
      <view class="route-ident">
        <text class="preset-pill">{{ presetTag }}</text>
        <text class="route-title">{{ routeTitle }}</text>
      </view>
      <view class="status-group">
        <text class="clock-text">{{ updatedClock }}</text>
        <text class="status-pill">{{ statusBadge }}</text>
      </view>
    </view>

    <view class="voice-banner {{ voiceBannerText ? '' : 'hidden' }} {{ listening ? 'voice-banner-active' : '' }}">
      <text class="voice-text">{{ voiceBannerText }}</text>
    </view>

    <view class="verdict-panel {{ umbrellaLevel === 'REQUIRED' ? 'verdict-required' : (umbrellaLevel === 'FOLDABLE' ? 'verdict-foldable' : 'verdict-none') }}">
      <view class="verdict-top">
        <text class="verdict-badge">{{ umbrellaBadge }}</text>
        <text class="gps-note {{ gpsNote ? '' : 'hidden' }}">{{ gpsNote }}</text>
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
        <view class="slot-item">
          <view class="slot-head">
            <text class="slot-label">{{ slot0Label }}</text>
            <text class="slot-prob">{{ slot0Prob }}%</text>
          </view>
          <view class="bar-track">
            <view class="bar-fill" style="width: {{ slot0Width }}%;"></view>
          </view>
        </view>

        <view class="slot-item">
          <view class="slot-head">
            <text class="slot-label">{{ slot1Label }}</text>
            <text class="slot-prob">{{ slot1Prob }}%</text>
          </view>
          <view class="bar-track">
            <view class="bar-fill" style="width: {{ slot1Width }}%;"></view>
          </view>
        </view>

        <view class="slot-item">
          <view class="slot-head">
            <text class="slot-label">{{ slot2Label }}</text>
            <text class="slot-prob">{{ slot2Prob }}%</text>
          </view>
          <view class="bar-track">
            <view class="bar-fill" style="width: {{ slot2Width }}%;"></view>
          </view>
        </view>

        <view class="slot-item">
          <view class="slot-head">
            <text class="slot-label">{{ slot3Label }}</text>
            <text class="slot-prob">{{ slot3Prob }}%</text>
          </view>
          <view class="bar-track">
            <view class="bar-fill" style="width: {{ slot3Width }}%;"></view>
          </view>
        </view>
      </view>
    </view>

    <view class="error-banner {{ status === 'error' ? '' : 'hidden' }}">
      <text class="error-text">{{ errorMessage }}</text>
    </view>

    <view class="control-bar">
      <view class="button-row">
        <view class="hud-pill {{ lastAction === 'preset' ? 'hud-pill-focus' : '' }}">
          <text class="hud-pill-text">◀▶ 스와이프: 원흥→구글 갱신</text>
        </view>
        <view class="hud-pill {{ listening || lastAction === 'voice' ? 'hud-pill-focus' : '' }}">
          <text class="hud-pill-text">{{ listening ? '● 듣는 중...' : '● 클릭: 음성 목적지' }}</text>
        </view>
      </view>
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
  gap: 7px;
}

.hidden {
  display: none;
}

.top-bar {
  display: flex;
  flex-direction: row;
  justify-content: space-between;
  align-items: center;
  padding-bottom: 5px;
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

.voice-banner {
  padding: 5px 10px;
  border: 1px solid var(--hud-line-default);
  border-radius: 5px;
  background-color: var(--hud-tint-subtle);
}

.voice-banner-active {
  border: 2px solid var(--hud-ink);
  background-color: var(--hud-tint-active);
}

.voice-text {
  font-size: 12px;
  line-height: 16px;
  color: var(--hud-ink);
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
}

.verdict-panel {
  display: flex;
  flex-direction: column;
  padding: 9px 12px;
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
  gap: 10px;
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
  padding-top: 3px;
}

.button-row {
  display: flex;
  flex-direction: row;
  width: 100%;
  gap: 6px;
}

.hud-pill {
  flex: 1;
  display: flex;
  flex-direction: row;
  justify-content: center;
  align-items: center;
  padding: 4px 6px;
  border: 1px solid var(--hud-line-default);
  border-radius: 4px;
  background-color: #000000;
}

.hud-pill-focus {
  border: 2px solid var(--hud-ink);
  background-color: var(--hud-tint-active);
}

.hud-pill-text {
  color: var(--hud-ink);
  font-size: 10px;
  line-height: 15px;
  text-align: center;
  white-space: nowrap;
}
</style>
