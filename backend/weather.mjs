/**
 * Open-Meteo weather and air-quality fetcher (no API key required).
 */

const FORECAST_ENDPOINT = 'https://api.open-meteo.com/v1/forecast';
const AIR_QUALITY_ENDPOINT = 'https://air-quality-api.open-meteo.com/v1/air-quality';

/**
 * Translate a WMO weather code into a concise Korean label for the HUD.
 * @param {number} code
 * @returns {{ label: string, isPrecipitation: boolean }}
 */
export function describeWmoCode(code) {
  if (code === 0) return { label: '맑음', isPrecipitation: false };
  if (code === 1 || code === 2) return { label: '구름 조금', isPrecipitation: false };
  if (code === 3) return { label: '흐림', isPrecipitation: false };
  if (code === 45 || code === 48) return { label: '안개', isPrecipitation: false };
  if (code >= 51 && code <= 57) return { label: '이슬비', isPrecipitation: true };
  if (code >= 61 && code <= 67) return { label: '비', isPrecipitation: true };
  if (code >= 71 && code <= 77) return { label: '눈', isPrecipitation: true };
  if (code >= 80 && code <= 82) return { label: '소나기', isPrecipitation: true };
  if (code >= 85 && code <= 86) return { label: '눈소나기', isPrecipitation: true };
  if (code >= 95) return { label: '뇌우', isPrecipitation: true };
  return { label: '변화', isPrecipitation: false };
}

/**
 * Classify Korean fine dust (PM2.5) severity.
 * @param {number | null | undefined} pm25
 */
export function classifyPm25(pm25) {
  if (!Number.isFinite(pm25)) {
    return { grade: '정보없음', maskRecommended: false };
  }
  if (pm25 <= 15) return { grade: '좋음', maskRecommended: false };
  if (pm25 <= 35) return { grade: '보통', maskRecommended: false };
  if (pm25 <= 75) return { grade: '나쁨', maskRecommended: true };
  return { grade: '매우나쁨', maskRecommended: true };
}

/**
 * Find the index in Open-Meteo's hourly time array matching the current local hour.
 * @param {string[]} hourlyTimes
 * @param {string} currentTime
 * @returns {number}
 */
export function findCurrentHourIndex(hourlyTimes, currentTime) {
  if (!Array.isArray(hourlyTimes) || hourlyTimes.length === 0) {
    return 0;
  }
  const hourPrefix = typeof currentTime === 'string' ? currentTime.slice(0, 13) : '';
  const exactIndex = hourlyTimes.findIndex((t) => t.startsWith(hourPrefix));
  return exactIndex >= 0 ? exactIndex : 0;
}

/**
 * Build 4 compact rain-probability timeline slots across origin & destination.
 * Slots: 지금(0h), 도착(+1h), 4시간 후(+4h), 귀가/이후(+8h).
 *
 * @param {Record<string, any>} originForecast
 * @param {Record<string, any>} destForecast
 */
export function buildRainTimeline(originForecast, destForecast) {
  const times = originForecast.hourly?.time ?? [];
  const baseIdx = findCurrentHourIndex(times, originForecast.current?.time);
  const offsets = [
    { offset: 0, tag: '지금' },
    { offset: 1, tag: '+1h' },
    { offset: 4, tag: '+4h' },
    { offset: 8, tag: '+8h' },
  ];

  const oProb = originForecast.hourly?.precipitation_probability ?? [];
  const dProb = destForecast.hourly?.precipitation_probability ?? [];
  const oPrecip = originForecast.hourly?.precipitation ?? [];
  const dPrecip = destForecast.hourly?.precipitation ?? [];

  return offsets.map(({ offset, tag }) => {
    const idx = Math.min(baseIdx + offset, Math.max(0, times.length - 1));
    const originP = Number(oProb[idx] ?? 0);
    const destP = Number(dProb[idx] ?? 0);
    const maxProb = Math.max(originP, destP);
    const maxMm = Number(Math.max(Number(oPrecip[idx] ?? 0), Number(dPrecip[idx] ?? 0)).toFixed(1));
    const hourLabel = typeof times[idx] === 'string' ? `${times[idx].slice(11, 13)}시` : tag;

    return {
      label: offset === 0 ? '지금' : hourLabel,
      tag,
      rainProb: maxProb,
      precipMm: maxMm,
      where: destP > originP ? 'destination' : 'origin',
    };
  });
}

/**
 * Fetch current + hourly weather for origin & destination plus destination air quality.
 *
 * @param {{
 *   origin: { lat: number, lng: number },
 *   destination: { lat: number, lng: number },
 *   fetchImpl?: typeof fetch,
 * }} params
 */
export async function fetchRouteWeather(params) {
  const fetchFn = params.fetchImpl ?? fetch;
  const latParam = `${params.origin.lat.toFixed(4)},${params.destination.lat.toFixed(4)}`;
  const lngParam = `${params.origin.lng.toFixed(4)},${params.destination.lng.toFixed(4)}`;

  const forecastUrl =
    `${FORECAST_ENDPOINT}?latitude=${latParam}&longitude=${lngParam}` +
    '&current=temperature_2m,apparent_temperature,precipitation,weather_code,wind_speed_10m' +
    '&hourly=temperature_2m,apparent_temperature,precipitation_probability,precipitation,weather_code' +
    '&timezone=Asia%2FSeoul&forecast_days=2';

  const airUrl =
    `${AIR_QUALITY_ENDPOINT}?latitude=${params.destination.lat.toFixed(4)}` +
    `&longitude=${params.destination.lng.toFixed(4)}&current=pm10,pm2_5&timezone=Asia%2FSeoul`;

  const [forecastRes, airRes] = await Promise.all([
    fetchFn(forecastUrl, { signal: AbortSignal.timeout(8000) }),
    fetchFn(airUrl, { signal: AbortSignal.timeout(8000) }).catch(() => null),
  ]);

  if (!forecastRes.ok) {
    throw new Error(`Open-Meteo HTTP ${forecastRes.status}`);
  }

  const forecastRaw = await forecastRes.json();
  const list = Array.isArray(forecastRaw) ? forecastRaw : [forecastRaw, forecastRaw];
  const originData = list[0];
  const destData = list[1] ?? list[0];

  let pm25 = null;
  let pm10 = null;
  if (airRes && airRes.ok) {
    const airData = await airRes.json();
    pm25 = airData.current?.pm2_5 ?? null;
    pm10 = airData.current?.pm10 ?? null;
  }

  const originWmo = describeWmoCode(Number(originData.current?.weather_code ?? 0));
  const destWmo = describeWmoCode(Number(destData.current?.weather_code ?? 0));
  const timeline = buildRainTimeline(originData, destData);
  const airGrade = classifyPm25(pm25);

  const originFeels = Math.round(Number(originData.current?.apparent_temperature ?? 0));
  const destFeels = Math.round(Number(destData.current?.apparent_temperature ?? 0));

  return {
    observedAt: originData.current?.time ?? '',
    origin: {
      tempC: Math.round(Number(originData.current?.temperature_2m ?? 0)),
      feelsLikeC: originFeels,
      precipMm: Number(Number(originData.current?.precipitation ?? 0).toFixed(1)),
      windKmh: Math.round(Number(originData.current?.wind_speed_10m ?? 0)),
      condition: originWmo.label,
      isPrecipitationNow: originWmo.isPrecipitation,
    },
    destination: {
      tempC: Math.round(Number(destData.current?.temperature_2m ?? 0)),
      feelsLikeC: destFeels,
      precipMm: Number(Number(destData.current?.precipitation ?? 0).toFixed(1)),
      windKmh: Math.round(Number(destData.current?.wind_speed_10m ?? 0)),
      condition: destWmo.label,
      isPrecipitationNow: destWmo.isPrecipitation,
    },
    airQuality: {
      pm25: pm25 !== null ? Math.round(pm25) : null,
      pm10: pm10 !== null ? Math.round(pm10) : null,
      grade: airGrade.grade,
      maskRecommended: airGrade.maskRecommended,
    },
    timeline,
  };
}
