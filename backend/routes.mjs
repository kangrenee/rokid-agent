/**
 * Google Maps Routes API v2 client for transit commute summaries.
 */

const ROUTES_ENDPOINT = 'https://routes.googleapis.com/directions/v2:computeRoutes';
const ROUTES_FIELD_MASK = [
  'routes.duration',
  'routes.distanceMeters',
  'routes.legs.startLocation',
  'routes.legs.endLocation',
  'routes.legs.steps.travelMode',
  'routes.legs.steps.staticDuration',
  'routes.legs.steps.transitDetails.transitLine.nameShort',
  'routes.legs.steps.transitDetails.transitLine.name',
  'routes.legs.steps.transitDetails.stopDetails.departureStop.name',
  'routes.legs.steps.transitDetails.stopDetails.arrivalStop.name',
  'routes.legs.steps.transitDetails.localizedValues.departureTime.time.text',
  'routes.legs.steps.transitDetails.localizedValues.arrivalTime.time.text',
].join(',');

/**
 * Parse a Google Routes duration string like "1994s" into whole minutes.
 * @param {string | undefined} durationStr
 * @returns {number}
 */
export function parseDurationMinutes(durationStr) {
  if (typeof durationStr !== 'string') {
    return 0;
  }
  const match = /^(\d+(?:\.\d+)?)s$/.exec(durationStr.trim());
  if (!match) {
    return 0;
  }
  return Math.max(1, Math.round(Number(match[1]) / 60));
}

/**
 * Extract compact transit line chain and total walking exposure from route steps.
 * @param {Array<Record<string, any>>} steps
 */
export function summarizeRouteSteps(steps) {
  const lineNames = [];
  let walkSeconds = 0;
  let firstDeparture = '';
  let lastArrival = '';

  for (const step of steps ?? []) {
    if (step.travelMode === 'WALK') {
      const match = /^(\d+(?:\.\d+)?)s$/.exec(String(step.staticDuration ?? ''));
      if (match) {
        walkSeconds += Number(match[1]);
      }
      continue;
    }

    if (step.travelMode === 'TRANSIT' && step.transitDetails) {
      const line = step.transitDetails.transitLine ?? {};
      const label = line.nameShort || line.name || '대중교통';
      if (lineNames[lineNames.length - 1] !== label) {
        lineNames.push(label);
      }

      const localized = step.transitDetails.localizedValues ?? {};
      if (!firstDeparture && localized.departureTime?.time?.text) {
        firstDeparture = localized.departureTime.time.text;
      }
      if (localized.arrivalTime?.time?.text) {
        lastArrival = localized.arrivalTime.time.text;
      }
    }
  }

  return {
    transitSummary: lineNames.length > 0 ? lineNames.join(' → ') : '도보/이동',
    walkMinutes: Math.round(walkSeconds / 60),
    firstDeparture,
    lastArrival,
  };
}

/**
 * Build a Routes API waypoint payload from coordinates or an address string.
 * @param {{ lat: number, lng: number } | null} coords
 * @param {string} address
 */
function buildWaypoint(coords, address) {
  if (coords && Number.isFinite(coords.lat) && Number.isFinite(coords.lng)) {
    return {
      location: {
        latLng: { latitude: coords.lat, longitude: coords.lng },
      },
    };
  }
  return { address };
}

/**
 * Compute transit route summary using Google Maps Routes API v2.
 * Falls back cleanly to preset coordinates if API key is absent or no transit route is returned.
 *
 * @param {{
 *   originAddress: string,
 *   destinationAddress: string,
 *   originCoords: { lat: number, lng: number } | null,
 *   fallbackOrigin: { lat: number, lng: number },
 *   fallbackDestination: { lat: number, lng: number },
 *   apiKey: string | undefined,
 *   fetchImpl?: typeof fetch,
 * }} params
 */
export async function computeCommuteRoute(params) {
  const fetchFn = params.fetchImpl ?? fetch;
  const fallbackOrigin = params.originCoords ?? params.fallbackOrigin;
  const fallbackDestination = params.fallbackDestination;

  if (!params.apiKey) {
    return {
      source: 'fallback',
      travelMode: 'TRANSIT',
      durationMinutes: null,
      distanceKm: null,
      walkMinutes: 10,
      transitSummary: '경로 API 미설정',
      firstDeparture: '',
      lastArrival: '',
      origin: fallbackOrigin,
      destination: fallbackDestination,
    };
  }

  const requestBody = {
    origin: buildWaypoint(params.originCoords, params.originAddress),
    destination: buildWaypoint(null, params.destinationAddress),
    travelMode: 'TRANSIT',
    languageCode: 'ko',
  };

  try {
    const response = await fetchFn(ROUTES_ENDPOINT, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        'X-Goog-Api-Key': params.apiKey,
        'X-Goog-FieldMask': ROUTES_FIELD_MASK,
      },
      body: JSON.stringify(requestBody),
      signal: AbortSignal.timeout(8000),
    });

    if (!response.ok) {
      throw new Error(`Routes API HTTP ${response.status}`);
    }

    const payload = await response.json();
    const route = payload.routes?.[0];
    const leg = route?.legs?.[0];
    if (!route || !leg) {
      throw new Error('No transit route available for this time window');
    }

    const stepInfo = summarizeRouteSteps(leg.steps);
    const startLatLng = leg.startLocation?.latLng;
    const endLatLng = leg.endLocation?.latLng;

    return {
      source: 'google_routes_v2',
      travelMode: 'TRANSIT',
      durationMinutes: parseDurationMinutes(route.duration),
      distanceKm: route.distanceMeters
        ? Number((route.distanceMeters / 1000).toFixed(1))
        : null,
      walkMinutes: stepInfo.walkMinutes,
      transitSummary: stepInfo.transitSummary,
      firstDeparture: stepInfo.firstDeparture,
      lastArrival: stepInfo.lastArrival,
      origin: startLatLng
        ? { lat: startLatLng.latitude, lng: startLatLng.longitude }
        : fallbackOrigin,
      destination: endLatLng
        ? { lat: endLatLng.latitude, lng: endLatLng.longitude }
        : fallbackDestination,
    };
  } catch (err) {
    return {
      source: 'fallback',
      error: err instanceof Error ? err.message : String(err),
      travelMode: 'TRANSIT',
      durationMinutes: null,
      distanceKm: null,
      walkMinutes: 10,
      transitSummary: '실시간 경로 일시 불가',
      firstDeparture: '',
      lastArrival: '',
      origin: fallbackOrigin,
      destination: fallbackDestination,
    };
  }
}
