/**
 * Korean/English voice utterance parser for commute destination queries.
 * Supports patterns like:
 * - "판교역" -> { originQuery: null, destinationQuery: "판교역" }
 * - "여의도역까지 날씨 어때?" -> { originQuery: null, destinationQuery: "여의도역" }
 * - "강남역에서 성수역까지" -> { originQuery: "강남역", destinationQuery: "성수역" }
 */

const TRAILING_NOISE_PATTERNS = [
  /(?:까지|쪽으로|으로|로)?\s*(?:가는\s*길|경로|날씨|우산|브리핑|어때|어때요|알려\s*줘|알려줘|보여\s*줘|보여줘|확인해\s*줘|확인해줘|챙겨야\s*해|챙겨야\s*돼|가자|갈래|가고\s*싶어)[?.!\s]*$/u,
  /(?:까지|으로|로)\s*$/u,
  /[?.!]+$/u,
];

/**
 * Strip trailing Korean conversational suffixes to isolate a clean place name.
 * @param {string} raw
 * @returns {string}
 */
function cleanPlaceText(raw) {
  let text = String(raw ?? '').trim().replace(/\s+/g, ' ');
  for (let pass = 0; pass < 3; pass += 1) {
    const prev = text;
    for (const pattern of TRAILING_NOISE_PATTERNS) {
      text = text.replace(pattern, '').trim();
    }
    if (text === prev) break;
  }
  return text.replace(/^(?:목적지\s*[:：]?\s*)/u, '').trim();
}

/**
 * Parse a spoken destination or origin->destination utterance.
 * @param {string | null | undefined} utterance
 * @returns {{ originQuery: string | null, destinationQuery: string | null }}
 */
export function parseVoiceUtterance(utterance) {
  const trimmed = String(utterance ?? '').trim();
  if (!trimmed) {
    return { originQuery: null, destinationQuery: null };
  }

  const fromToMatch = /^(.+?)(?:에서|부터)\s+(.+)$/u.exec(trimmed);
  if (fromToMatch) {
    const originQuery = cleanPlaceText(fromToMatch[1]);
    const destinationQuery = cleanPlaceText(fromToMatch[2]);
    if (originQuery && destinationQuery) {
      return { originQuery, destinationQuery };
    }
  }

  const destinationQuery = cleanPlaceText(trimmed);
  return {
    originQuery: null,
    destinationQuery: destinationQuery || null,
  };
}

/**
 * Append South Korea region hint when a query looks like a short Korean place name.
 * @param {string} placeQuery
 * @returns {string}
 */
export function qualifyAddressForKorea(placeQuery) {
  const trimmed = String(placeQuery ?? '').trim();
  if (!trimmed) return trimmed;
  if (/korea|한국|대한민국/i.test(trimmed)) {
    return trimmed;
  }
  return `${trimmed}, 대한민국`;
}

/**
 * Check whether GPS coordinates fall inside the Korean peninsula bounding box.
 * Helps detect overseas simulator mock GPS coordinates cleanly.
 * @param {{ lat: number, lng: number } | null} coords
 * @returns {boolean}
 */
export function isInsideKorea(coords) {
  if (!coords) return false;
  return (
    coords.lat >= 33.0 &&
    coords.lat <= 39.0 &&
    coords.lng >= 124.0 &&
    coords.lng <= 132.0
  );
}
