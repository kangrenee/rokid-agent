/**
 * Commute briefing decision engine for Rokid Glasses 3-second HUD.
 */

/**
 * Determine umbrella guidance from current precipitation, timeline peaks, and walk exposure.
 *
 * @param {{
 *   originName: string,
 *   destinationName: string,
 *   walkMinutes: number,
 *   weather: ReturnType<typeof Object>,
 * }} params
 */
export function decideUmbrella({ originName, destinationName, walkMinutes, weather }) {
  const nowPrecipMm = Math.max(weather.origin.precipMm, weather.destination.precipMm);
  const nowWet =
    nowPrecipMm > 0 ||
    weather.origin.isPrecipitationNow ||
    weather.destination.isPrecipitationNow;

  const peakSlot = weather.timeline.reduce(
    (best, slot) => (slot.rainProb > best.rainProb ? slot : best),
    weather.timeline[0] ?? { label: '지금', rainProb: 0, precipMm: 0, where: 'origin' },
  );

  const peakPlace = peakSlot.where === 'destination' ? destinationName : originName;

  if (nowWet) {
    const wetPlace =
      weather.destination.precipMm > weather.origin.precipMm ? destinationName : originName;
    const mmNote = nowPrecipMm > 0 ? ` ${nowPrecipMm}mm` : '';
    return {
      level: 'REQUIRED',
      badge: '[!] 우산 필수',
      shortTitle: '우산 필수',
      reason: `지금 ${wetPlace} ${weather.origin.condition}/${weather.destination.condition}${mmNote}`,
    };
  }

  if (peakSlot.rainProb >= 50) {
    return {
      level: 'REQUIRED',
      badge: '[!] 우산 필수',
      shortTitle: '우산 필수',
      reason: `${peakSlot.label} ${peakPlace} 강수 ${peakSlot.rainProb}%`,
    };
  }

  if (peakSlot.rainProb >= 30 || (walkMinutes >= 10 && peakSlot.rainProb >= 25)) {
    return {
      level: 'FOLDABLE',
      badge: '[~] 접이식 권장',
      shortTitle: '접이식 권장',
      reason: `${peakSlot.label} ${peakPlace} 비 ${peakSlot.rainProb}% · 도보 ${walkMinutes}분`,
    };
  }

  return {
    level: 'NONE',
    badge: '[OK] 우산 불필요',
    shortTitle: '우산 불필요',
    reason: `8시간 내 최대 강수 ${peakSlot.rainProb}% · 맑은 이동 예상`,
  };
}

/**
 * Recommend clothing layer based on minimum feels-like temperature across the trip.
 * @param {number} minFeelsLikeC
 * @returns {string}
 */
export function recommendClothing(minFeelsLikeC) {
  if (minFeelsLikeC <= 4) return '패딩 · 목도리 추천';
  if (minFeelsLikeC <= 9) return '코트 · 두꺼운 니트';
  if (minFeelsLikeC <= 16) return '자켓 · 가디건';
  if (minFeelsLikeC <= 22) return '긴팔 · 얇은 겉옷';
  return '반팔 · 가벼운 복장';
}

/**
 * Assemble the final compact HUD briefing response payload.
 */
export function buildBriefingPayload({ preset, route, weather, usedGps }) {
  const originLabel = usedGps ? '현위치' : preset.originName;
  const destinationLabel = preset.destinationName;

  const umbrella = decideUmbrella({
    originName: originLabel,
    destinationName: destinationLabel,
    walkMinutes: route.walkMinutes ?? 0,
    weather,
  });

  const minFeels = Math.min(weather.origin.feelsLikeC, weather.destination.feelsLikeC);
  const clothing = recommendClothing(minFeels);

  const routeHeadline = route.durationMinutes
    ? `${route.durationMinutes}분 · ${route.distanceKm ?? '-'}km`
    : '경로 정보 대기';

  const routeDetail =
    route.source === 'google_routes_v2'
      ? `${route.transitSummary} · 도보 ${route.walkMinutes}분`
      : route.transitSummary;

  const tempLine = `${originLabel} ${weather.origin.tempC}°(체감 ${weather.origin.feelsLikeC}°) → ${destinationLabel} ${weather.destination.tempC}°`;
  const airLine = weather.airQuality.maskRecommended
    ? `PM2.5 ${weather.airQuality.grade}(${weather.airQuality.pm25}) · 마스크`
    : `PM2.5 ${weather.airQuality.grade}${weather.airQuality.pm25 !== null ? `(${weather.airQuality.pm25})` : ''}`;

  return {
    presetId: preset.id,
    routeTitle: preset.shortLabel,
    usedGps,
    updatedAt: weather.observedAt,
    umbrella,
    route: {
      source: route.source,
      headline: routeHeadline,
      detail: routeDetail,
      durationMinutes: route.durationMinutes,
      distanceKm: route.distanceKm,
      walkMinutes: route.walkMinutes,
      firstDeparture: route.firstDeparture,
      lastArrival: route.lastArrival,
    },
    weather: {
      tempLine,
      clothing,
      airLine,
      origin: weather.origin,
      destination: weather.destination,
      airQuality: weather.airQuality,
      timeline: weather.timeline,
    },
  };
}
