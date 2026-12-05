/**
 * Cloud Run HTTP server for Rokid Glasses Commute & Weather Briefing HUD.
 * Reads GOOGLE_MAPS_API_KEY solely from environment variables (Secret Manager in prod).
 */

import http from 'node:http';
import { COMMUTE_PRESETS, findPreset } from './presets.mjs';
import { computeCommuteRoute } from './routes.mjs';
import { fetchRouteWeather } from './weather.mjs';
import { buildBriefingPayload } from './briefing.mjs';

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
    const preset = findPreset(url.searchParams.get('preset'));
    const gpsCoords = preset.useGpsOrigin ? parseCoordinates(url.searchParams) : null;

    try {
      const route = await computeCommuteRoute({
        originAddress: preset.originAddress,
        destinationAddress: preset.destinationAddress,
        originCoords: gpsCoords,
        fallbackOrigin: preset.fallbackOrigin,
        fallbackDestination: preset.fallbackDestination,
        apiKey: process.env.GOOGLE_MAPS_API_KEY,
      });

      const weather = await fetchRouteWeather({
        origin: route.origin,
        destination: route.destination,
      });

      const payload = buildBriefingPayload({
        preset,
        route,
        weather,
        usedGps: Boolean(gpsCoords),
      });

      sendJson(res, 200, payload);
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
