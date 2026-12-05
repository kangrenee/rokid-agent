/**
 * Pure posture angle and state calculations for Posture Guardian HUD.
 * Quaternion format follows AIUI AbsoluteOrientationSensor: [x, y, z, w].
 */

export const POSTURE_STATE = Object.freeze({
  GOOD: 'GOOD',
  CAUTION: 'CAUTION',
  SLOUCH: 'SLOUCH',
});

export const POSTURE_DEFAULTS = Object.freeze({
  SLOUCH_THRESHOLD_DEG: 15,
  CAUTION_MARGIN_DEG: 5,
  SLOUCH_GRACE_SECONDS: 5,
  GAUGE_MAX_DEG: 35,
  RAD_TO_DEG: 180 / Math.PI,
});

export function clamp(value, min, max) {
  return Math.min(Math.max(value, min), max);
}

export function isValidQuaternion(q) {
  return Boolean(
    Array.isArray(q) &&
      q.length >= 4 &&
      Number.isFinite(q[0]) &&
      Number.isFinite(q[1]) &&
      Number.isFinite(q[2]) &&
      Number.isFinite(q[3])
  );
}

export function normalizeQuaternion(q) {
  if (!isValidQuaternion(q)) {
    return null;
  }
  const [x, y, z, w] = q;
  const norm = Math.sqrt(x * x + y * y + z * z + w * w);
  if (!Number.isFinite(norm) || norm === 0) {
    return null;
  }
  return [x / norm, y / norm, z / norm, w / norm];
}

export function invertQuaternion(q) {
  return [-q[0], -q[1], -q[2], q[3]];
}

export function multiplyQuaternions(a, b) {
  const [ax, ay, az, aw] = a;
  const [bx, by, bz, bw] = b;
  return [
    aw * bx + ax * bw + ay * bz - az * by,
    aw * by - ax * bz + ay * bw + az * bx,
    aw * bz + ax * by - ay * bx + az * bw,
    aw * bw - ax * bx - ay * by - az * bz,
  ];
}

/**
 * Computes vertical head pitch in degrees relative to a calibrated upright quaternion.
 * Matches Rokid AIUI gyroscope-test convention:
 *   positive -> looking UP
 *   negative -> looking DOWN (forward/slouched neck)
 */
export function computeRelativePitchDeg(baselineQuaternion, currentQuaternion) {
  const base = normalizeQuaternion(baselineQuaternion);
  const curr = normalizeQuaternion(currentQuaternion);
  if (!base || !curr) {
    return null;
  }
  const rel = normalizeQuaternion(multiplyQuaternions(invertQuaternion(base), curr));
  if (!rel) {
    return null;
  }
  const sign = rel[3] < 0 ? -1 : 1;
  const x = rel[0] * sign;
  const y = rel[1] * sign;
  const z = rel[2] * sign;
  const w = clamp(rel[3] * sign, -1, 1);
  const vecLen = Math.sqrt(x * x + y * y + z * z);
  if (vecLen === 0) {
    return 0;
  }
  const angleDeg = 2 * Math.atan2(vecLen, w) * POSTURE_DEFAULTS.RAD_TO_DEG;
  return (x / vecLen) * angleDeg;
}

/**
 * Evaluates current posture state from relative pitch (negative = head tilted down).
 */
export function evaluatePosture({
  pitchDeg,
  thresholdDeg = POSTURE_DEFAULTS.SLOUCH_THRESHOLD_DEG,
  slouchDurationSec = 0,
  graceSec = POSTURE_DEFAULTS.SLOUCH_GRACE_SECONDS,
}) {
  const downTiltDeg = Math.max(0, -pitchDeg);
  const isOverThreshold = downTiltDeg >= thresholdDeg;
  const cautionFloor = Math.max(5, thresholdDeg - POSTURE_DEFAULTS.CAUTION_MARGIN_DEG);

  if (isOverThreshold && slouchDurationSec >= graceSec) {
    return {
      state: POSTURE_STATE.SLOUCH,
      downTiltDeg,
      remainingGraceSec: 0,
      badge: '[!!] STRAIGHTEN NECK',
      hint: '^ LIFT CHIN TO UPRIGHT ^',
    };
  }

  if (isOverThreshold) {
    const remaining = Math.max(1, Math.ceil(graceSec - slouchDurationSec));
    return {
      state: POSTURE_STATE.CAUTION,
      downTiltDeg,
      remainingGraceSec: remaining,
      badge: '[!] HEAD TILTED DOWN',
      hint: `HOLDING SLOUCH - ALERT IN ${remaining}s`,
    };
  }

  if (downTiltDeg >= cautionFloor) {
    return {
      state: POSTURE_STATE.CAUTION,
      downTiltDeg,
      remainingGraceSec: graceSec,
      badge: '[!] SLIGHT FORWARD TILT',
      hint: 'KEEP EYES LEVEL WITH HORIZON',
    };
  }

  return {
    state: POSTURE_STATE.GOOD,
    downTiltDeg,
    remainingGraceSec: graceSec,
    badge: '[OK] UPRIGHT POSTURE',
    hint: 'NECK ALIGNED - KEEP GOING',
  };
}

/**
 * Maps pitchDeg (-GAUGE_MAX_DEG .. +GAUGE_MAX_DEG) to percentage [6 .. 94] for HUD gauge needle.
 */
export function pitchToGaugePercent(pitchDeg, maxDeg = POSTURE_DEFAULTS.GAUGE_MAX_DEG) {
  const clamped = clamp(pitchDeg, -maxDeg, maxDeg);
  const normalized = (clamped + maxDeg) / (2 * maxDeg);
  return Math.round(6 + normalized * 88);
}

export function formatDuration(totalSeconds) {
  const safe = Math.max(0, Math.floor(totalSeconds));
  const mins = Math.floor(safe / 60);
  const secs = safe % 60;
  const mm = mins < 10 ? `0${mins}` : `${mins}`;
  const ss = secs < 10 ? `0${secs}` : `${secs}`;
  return `${mm}:${ss}`;
}

export function formatSignedDegrees(deg) {
  if (!Number.isFinite(deg)) {
    return '--';
  }
  const rounded = Math.round(deg);
  if (rounded > 0) {
    return `+${rounded} deg`;
  }
  return `${rounded} deg`;
}
