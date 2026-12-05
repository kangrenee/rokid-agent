/**
 * Cloud Run HTTP server for Rokid Glasses Commute & Weather Briefing HUD.
 * Reads GOOGLE_MAPS_API_KEY solely from environment variables (Secret Manager in prod).
 */

import http from 'node:http';
import { COMMUTE_PRESETS, findPreset } from './presets.mjs';
import { computeCommuteRoute } from './routes.mjs';
import { fetchRouteWeather } from './weather.mjs';
import { buildBriefingPayload } from './briefing.mjs';
import {
  isInsideKorea,
  parseVoiceUtterance,
  qualifyAddressForKorea,
} from './voice.mjs';

const PORT = Number(process.env.PORT ?? 8080);

const CORS_HEADERS = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Methods': 'GET, OPTIONS',
  'Access-Control-Allow-Headers': 'Content-Type',
  'Cache-Control': 'no-store',
  'Content-Type': 'application/json; charset=utf-8',
};

/**
 * Send a JSON HTTP response with CORS headers.
 * @param {http.ServerResponse} res
 * @param {number} statusCode
 * @param {unknown} payload
 */
function sendJson(res, statusCode, payload) {
  res.writeHead(statusCode, CORS_HEADERS);
  res.end(JSON.stringify(payload));
}

/**
 * Parse optional finite GPS latitude/longitude query params.
 * @param {URLSearchParams} searchParams
 * @returns {{ lat: number, lng: number } | null}
 */
function parseCoordinates(searchParams) {
  const latStr = searchParams.get('lat');
  const lngStr = searchParams.get('lng');
  if (!latStr || !lngStr) {
    return null;
  }
  const lat = Number(latStr);
  const lng = Number(lngStr);
  if (!Number.isFinite(lat) || !Number.isFinite(lng)) {
    return null;
  }
  if (lat < -90 || lat > 90 || lng < -180 || lng > 180) {
    return null;
  }
  return { lat, lng };
}

/**
 * Resolve effective route parameters from preset + optional voice query + GPS.
 */
function resolveBriefingRequest(searchParams) {
  const basePreset = findPreset(searchParams.get('preset'));
  const rawVoice = searchParams.get('voice') ?? searchParams.get('destination') ?? '';
  const parsedVoice = parseVoiceUtterance(rawVoice);
  const rawGps = parseCoordinates(searchParams);

  const gpsUsableInKorea = isInsideKorea(rawGps);
  const gpsIgnoredOverseas = Boolean(rawGps && !gpsUsableInKorea);

  if (parsedVoice.destinationQuery) {
    const useVoiceOrigin = Boolean(parsedVoice.originQuery);
    const originCoords = !useVoiceOrigin && gpsUsableInKorea ? rawGps : null;
    const originName = useVoiceOrigin
      ? parsedVoice.originQuery
      : originCoords
        ? '현위치'
        : basePreset.originName;
    const originAddress = useVoiceOrigin
      ? qualifyAddressForKorea(parsedVoice.originQuery)
      : basePreset.originAddress;
    const destinationName = parsedVoice.destinationQuery;
    const destinationAddress = qualifyAddressForKorea(destinationName);

    return {
      preset: {
        ...basePreset,
        id: 'voice-custom',
        shortLabel: `${originName} → ${destinationName}`,
        originName,
        destinationName,
        originAddress,
        destinationAddress,
      },
      originCoords,
      usedGps: Boolean(originCoords),
      gpsNotice: gpsIgnoredOverseas ? '가상 해외 GPS → 기본역 기준' : '',
      voiceQuery: rawVoice.trim(),
    };
  }

  const originCoords = basePreset.useGpsOrigin && gpsUsableInKorea ? rawGps : null;
  return {
    preset: basePreset,
    originCoords,
    usedGps: Boolean(originCoords),
    gpsNotice: basePreset.useGpsOrigin && gpsIgnoredOverseas ? '해외 가상 GPS → 기본역 대체' : '',
    voiceQuery: '',
  };
}

/**
 * Core HTTP request handler exported for testing.
 * @param {http.IncomingMessage} req
 * @param {http.ServerResponse} res
 */
export async function handleRequest(req, res) {
  if (req.method === 'OPTIONS') {
    res.writeHead(204, CORS_HEADERS);
    res.end();
    return;
  }

  const url = new URL(req.url ?? '/', `http://${req.headers.host ?? 'localhost'}`);

  if (req.method === 'GET' && url.pathname === '/health') {
    sendJson(res, 200, {
      status: 'ok',
      service: 'rokid-commute-briefing',
      hasMapsKey: Boolean(process.env.GOOGLE_MAPS_API_KEY),
    });
    return;
  }

  if (req.method === 'GET' && url.pathname === '/api/presets') {
    sendJson(res, 200, {
      presets: COMMUTE_PRESETS.map(({ id, label, shortLabel, useGpsOrigin }) => ({
        id,
        label,
        shortLabel,
        useGpsOrigin,
      })),
    });
    return;
  }

  if (req.method === 'GET' && url.pathname === '/api/briefing') {
    const resolved = resolveBriefingRequest(url.searchParams);

    try {
      const route = await computeCommuteRoute({
        originAddress: resolved.preset.originAddress,
        destinationAddress: resolved.preset.destinationAddress,
        originCoords: resolved.originCoords,
        fallbackOrigin: resolved.preset.fallbackOrigin,
        fallbackDestination: resolved.preset.fallbackDestination,
        apiKey: process.env.GOOGLE_MAPS_API_KEY,
      });

      const weather = await fetchRouteWeather({
        origin: route.origin,
        destination: route.destination,
      });

      const payload = buildBriefingPayload({
        preset: resolved.preset,
        route,
        weather,
        usedGps: resolved.usedGps,
      });

      sendJson(res, 200, {
        ...payload,
        gpsNotice: resolved.gpsNotice,
        voiceQuery: resolved.voiceQuery,
      });
    } catch (err) {
      sendJson(res, 502, {
        error: 'briefing_unavailable',
        message: err instanceof Error ? err.message : 'Unknown error',
      });
    }
    return;
  }

  sendJson(res, 404, { error: 'not_found' });
}

if (import.meta.url === `file://${process.argv[1]}`) {
  const server = http.createServer((req, res) => {
    handleRequest(req, res).catch((err) => {
      sendJson(res, 500, {
        error: 'internal_error',
        message: err instanceof Error ? err.message : 'Unexpected server error',
      });
    });
  });

  server.listen(PORT, '0.0.0.0', () => {
    console.log(`rokid-commute-briefing listening on port ${PORT}`);
  });
}
