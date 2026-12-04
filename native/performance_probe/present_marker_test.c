#include "present_marker.h"
#include <assert.h>
#include <stdio.h>
#include <string.h>

static void render(uint8_t *pixels, unsigned scale, uint64_t word) {
  for (unsigned y = 0; y < 8 * scale; y++) {
    for (unsigned x = 0; x < 64 * scale; x++) {
      uint8_t *pixel = pixels + (y * 64 * scale + x) * 4;
      memset(pixel, (word >> (63 - x / scale)) & 1 ? 255 : 0, 3);
      pixel[3] = 255;
    }
  }
}

int main(void) {
  uint8_t pixels[64 * 8 * 4 * 4 * 4];
  const uint32_t nonce = 0x89abcdef;
  for (unsigned scale = 1; scale <= 4; scale++) {
    for (unsigned phase = 1; phase <= 2; phase++) {
      uint64_t word = probe_marker_encode(nonce, phase), decoded = 0;
      render(pixels, scale, word);
      assert(probe_marker_decode(pixels, 64 * scale * 4, scale, nonce, &decoded) == phase);
      assert(decoded == word);
      assert(!probe_marker_decode(pixels, 64 * scale * 4, scale, nonce + 1, NULL));
      render(pixels, scale, word ^ 1);
      assert(!probe_marker_decode(pixels, 64 * scale * 4, scale, nonce, NULL));
      render(pixels, scale, word);
      uint8_t *sample = pixels + ((4 * scale) * 64 * scale + scale / 2) * 4;
      sample[3] = 0;
      assert(!probe_marker_decode(pixels, 64 * scale * 4, scale, nonce, NULL));
      sample[3] = 255;
      memset(sample, 128, 3);
      assert(!probe_marker_decode(pixels, 64 * scale * 4, scale, nonce, NULL));
    }
    render(pixels, scale, probe_marker_encode(nonce, 3));
    assert(!probe_marker_decode(pixels, 64 * scale * 4, scale, nonce, NULL));
  }
  puts("presentation marker: scales, phases, nonce, checksum, opacity and gray rejection passed");
}
