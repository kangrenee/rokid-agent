/**
 * Named commute route preset for Seoul / Goyang Rokid Glasses HUD.
 * Public-safe landmarks and station names only (no private addresses).
 */

export const COMMUTE_PRESETS = Object.freeze([
  {
    id: 'to-work',
    label: '출근 · 원흥 → 구글코리아',
    shortLabel: '원흥역(3호선) → 구글코리아',
    originName: '원흥역(3호선)',
    destinationName: '구글코리아',
    originAddress: 'Wonheung Station, Goyang-si, Gyeonggi-do, South Korea',
    destinationAddress: 'Google Korea, 152 Teheran-ro, Gangnam-gu, Seoul, South Korea',
    fallbackOrigin: { lat: 37.650735, lng: 126.873188 },
    fallbackDestination: { lat: 37.500012, lng: 127.0364185 },
    travelMode: 'TRANSIT',
    useGpsOrigin: false,
    returnHourKst: 18,
  },
]);

/**
 * Look up a preset by ID, defaulting to the primary commute preset.
 * @param {string | null | undefined} presetId
 */
export function findPreset(presetId) {
  return COMMUTE_PRESETS.find((item) => item.id === presetId) ?? COMMUTE_PRESETS[0];
}
