#ifndef SHENVIEW_PRESENT_MARKER_H
#define SHENVIEW_PRESENT_MARKER_H
#include <stdint.h>
#include <stddef.h>

#define PROBE_MARKER_BITS 64
#define PROBE_MARKER_LEFT 8
#define PROBE_MARKER_TOP 8
#define PROBE_MARKER_HEIGHT 8

static inline uint8_t probe_marker_crc(uint64_t word) {
  uint8_t crc = 0xa7;
  for (unsigned shift = 8; shift < 64; shift += 8) crc ^= (uint8_t)(word >> shift);
  return crc;
}

static inline uint64_t probe_marker_encode(uint32_t nonce, unsigned phase) {
  uint64_t word = UINT64_C(0xd35a000000000000) | ((uint64_t)nonce << 16) | ((uint64_t)phase << 8);
  return word | probe_marker_crc(word);
}

// Only opaque black/white cell centers are accepted; text, antialiased edges,
// a previous process's surface, or an incomplete marker must not end a trial.
static inline unsigned probe_marker_decode(const uint8_t *pixels, size_t stride,
    unsigned scale, uint32_t nonce, uint64_t *decoded) {
  if (scale < 1 || scale > 4) return 0;
  uint64_t word = 0;
  const uint8_t *row = pixels + (PROBE_MARKER_HEIGHT * scale / 2) * stride;
  for (unsigned bit = 0; bit < PROBE_MARKER_BITS; bit++) {
    const uint8_t *pixel = row + (bit * scale + scale / 2) * 4;
    if (pixel[3] < 224) return 0;
    unsigned one = pixel[0] > 224 && pixel[1] > 224 && pixel[2] > 224;
    unsigned zero = pixel[0] < 32 && pixel[1] < 32 && pixel[2] < 32;
    if (!one && !zero) return 0;
    word = (word << 1) | one;
  }
  unsigned phase = (unsigned)((word >> 8) & 255);
  if ((word >> 48) != 0xd35a || (uint32_t)(word >> 16) != nonce ||
      (uint8_t)word != probe_marker_crc(word) || (phase != 1 && phase != 2)) return 0;
  if (decoded) *decoded = word;
  return phase;
}
#endif
