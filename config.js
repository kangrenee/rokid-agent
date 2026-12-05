/**
 * Public client configuration for Commute Weather HUD.
 * Contains NO secrets; Google Maps API key is kept strictly in Cloud Run Secret Manager.
 */

export const BRIEFING_API_BASE_URL = 'https://rokid-commute-briefing-798689472857.asia-northeast3.run.app';

export const ROUTE_PRESETS = [
  {
    id: 'to-work',
    shortLabel: '원흥역(3호선) → 구글코리아',
    tag: '출근',
    useGps: false,
  },
  {
    id: 'to-home',
    shortLabel: '구글코리아 → 원흥역(3호선)',
    tag: '퇴근',
    useGps: false,
  },
  {
    id: 'gps-to-work',
    shortLabel: '현재위치 → 구글코리아',
    tag: 'GPS',
    useGps: true,
  },
  {
    id: 'gps-to-home',
    shortLabel: '현재위치 → 원흥역(3호선)',
    tag: 'GPS',
    useGps: true,
  },
];
