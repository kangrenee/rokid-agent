import test from 'node:test';
import assert from 'node:assert/strict';
import { parseDurationMinutes, summarizeRouteSteps } from './routes.mjs';
import { describeWmoCode, classifyPm25, buildRainTimeline } from './weather.mjs';
import { decideUmbrella, recommendClothing } from './briefing.mjs';
import {
  isInsideKorea,
  parseVoiceUtterance,
  qualifyAddressForKorea,
} from './voice.mjs';

test('parseDurationMinutes converts Google Routes duration strings cleanly', () => {
  assert.equal(parseDurationMinutes('1994s'), 33);
  assert.equal(parseDurationMinutes('45s'), 1);
  assert.equal(parseDurationMinutes(undefined), 0);
});

test('summarizeRouteSteps extracts transit chain and total walk minutes', () => {
  const result = summarizeRouteSteps([
    { travelMode: 'WALK', staticDuration: '300s' },
    {
      travelMode: 'TRANSIT',
      transitDetails: {
        transitLine: { nameShort: '3호선' },
        localizedValues: {
          departureTime: { time: { text: '오전 8:10' } },
          arrivalTime: { time: { text: '오전 8:50' } },
        },
      },
    },
    { travelMode: 'WALK', staticDuration: '420s' },
    {
      travelMode: 'TRANSIT',
      transitDetails: {
        transitLine: { nameShort: '2호선' },
        localizedValues: {
          arrivalTime: { time: { text: '오전 9:05' } },
        },
      },
    },
  ]);

  assert.equal(result.transitSummary, '3호선 → 2호선');
  assert.equal(result.walkMinutes, 12);
  assert.equal(result.firstDeparture, '오전 8:10');
  assert.equal(result.lastArrival, '오전 9:05');
});

test('decideUmbrella flags REQUIRED when currently raining or peak >= 50%', () => {
  const wetNow = decideUmbrella({
    originName: '원흥역',
    destinationName: '구글코리아',
    walkMinutes: 8,
    weather: {
      origin: { precipMm: 2.1, condition: '비', isPrecipitationNow: true },
      destination: { precipMm: 0.4, condition: '이슬비', isPrecipitationNow: true },
      timeline: [{ label: '지금', rainProb: 80, precipMm: 2.1, where: 'origin' }],
    },
  });
  assert.equal(wetNow.level, 'REQUIRED');

  const dryDay = decideUmbrella({
    originName: '원흥역',
    destinationName: '구글코리아',
    walkMinutes: 6,
    weather: {
      origin: { precipMm: 0, condition: '맑음', isPrecipitationNow: false },
      destination: { precipMm: 0, condition: '구름 조금', isPrecipitationNow: false },
      timeline: [{ label: '18시', rainProb: 10, precipMm: 0, where: 'destination' }],
    },
  });
  assert.equal(dryDay.level, 'NONE');
});

test('decideUmbrella flags FOLDABLE for moderate rain probability with walking', () => {
  const foldable = decideUmbrella({
    originName: '원흥역',
    destinationName: '구글코리아',
    walkMinutes: 12,
    weather: {
      origin: { precipMm: 0, condition: '흐림', isPrecipitationNow: false },
      destination: { precipMm: 0, condition: '흐림', isPrecipitationNow: false },
      timeline: [{ label: '18시', rainProb: 35, precipMm: 0.2, where: 'destination' }],
    },
  });
  assert.equal(foldable.level, 'FOLDABLE');
});

test('parseVoiceUtterance extracts destination and optional origin from Korean speech', () => {
  assert.deepEqual(parseVoiceUtterance('판교역'), {
    originQuery: null,
    destinationQuery: '판교역',
  });
  assert.deepEqual(parseVoiceUtterance('여의도역까지 날씨 어때?'), {
    originQuery: null,
    destinationQuery: '여의도역',
  });
  assert.deepEqual(parseVoiceUtterance('강남역에서 성수역까지 우산 챙겨야 해?'), {
    originQuery: '강남역',
    destinationQuery: '성수역',
  });
  assert.equal(qualifyAddressForKorea('성수역'), '성수역, 대한민국');
  assert.equal(isInsideKorea({ lat: 37.5, lng: 127.0 }), true);
  assert.equal(isInsideKorea({ lat: 30.27, lng: 120.15 }), false);
});

test('recommendClothing, describeWmoCode, classifyPm25, and timeline work on boundaries', () => {
  assert.equal(recommendClothing(3), '패딩 · 목도리 추천');
  assert.equal(recommendClothing(14), '자켓 · 가디건');
  assert.equal(describeWmoCode(65).isPrecipitation, true);
  assert.equal(classifyPm25(42).maskRecommended, true);

  const slots = buildRainTimeline(
    {
      current: { time: '2026-12-05T08:00' },
      hourly: {
        time: Array.from({ length: 12 }, (_, i) => `2026-12-05T${String(8 + i).padStart(2, '0')}:00`),
        precipitation_probability: [10, 20, 20, 30, 45, 50, 55, 60, 70, 40, 20, 10],
        precipitation: Array(12).fill(0),
      },
    },
    {
      current: { time: '2026-12-05T08:00' },
      hourly: {
        time: Array.from({ length: 12 }, (_, i) => `2026-12-05T${String(8 + i).padStart(2, '0')}:00`),
        precipitation_probability: [15, 25, 25, 35, 50, 55, 60, 65, 80, 45, 25, 15],
        precipitation: Array(12).fill(0),
      },
    },
  );
  assert.equal(slots.length, 4);
  assert.equal(slots[3].rainProb, 80);
  assert.equal(slots[3].where, 'destination');
});
