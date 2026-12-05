/**
 * Named commute route presets for Seoul / Goyang Rokid Glasses HUD.
 * Public-safe landmarks and station names only (no private addresses).
 */

export const COMMUTE_PRESETS = Object.freeze([
  {
    id: 'to-work',
    label: '출근 · 원흥 → 구글코리아',
    shortLabel: '원흥 → 구글코리아',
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
  {
    id: 'to-home',
    label: '퇴근 · 구글코리아 → 원흥',
    shortLabel: '구글코리아 → 원흥',
    originName: '구글코리아',
    destinationName: '원흥역(3호선)',
    originAddress: 'Google Korea, 152 Teheran-ro, Gangnam-gu, Seoul, South Korea',
    destinationAddress: 'Wonheung Station, Goyang-si, Gyeonggi-do, South Korea',
    fallbackOrigin: { lat: 37.500012, lng: 127.0364185 },
    fallbackDestination: { lat: 37.650735, lng: 126.873188 },
    travelMode: 'TRANSIT',
    useGpsOrigin: false,
    returnHourKst: 21,
  },
  {
    id: 'gps-to-work',
    label: '현재위치 → 구글코리아',
    shortLabel: '현위치 → 구글코리아',
    originName: '현재위치',
    destinationName: '구글코리아',
    originAddress: 'Wonheung Station, Goyang-si, Gyeonggi-do, South Korea',
    destinationAddress: 'Google Korea, 152 Teheran-ro, Gangnam-gu, Seoul, South Korea',
    fallbackOrigin: { lat: 37.650735, lng: 126.873188 },
    fallbackDestination: { lat: 37.500012, lng: 127.0364185 },
    travelMode: 'TRANSIT',
    useGpsOrigin: true,
    returnHourKst: 18,
  },
  {
    id: 'gps-to-home',
    label: '현재위치 → 원흥역',
    shortLabel: '현위치 → 원흥역',
    originName: '현재위치',
    destinationName: '원흥역(3호선)',
    originAddress: 'Google Korea, 152 Teheran-ro, Gangnam-gu, Seoul, South Korea',
    destinationAddress: 'Wonheung Station, Goyang-si, Gyeonggi-do, South Korea',
    fallbackOrigin: { lat: 37.500012, lng: 127.0364185 },
    fallbackDestination: { lat: 37.650735, lng: 126.873188 },
    travelMode: 'TRANSIT',
    useGpsOrigin: true,
    returnHourKst: 21,
  },
]);

/**
 * Look up a preset by ID, defaulting to the primary commute preset.
 * @param {string | null | undefined} presetId
 */
export function findPreset(presetId) {
  return COMMUTE_PRESETS.find((item) => item.id === presetId) ?? COMMUTE_PRESETS[0];
}
