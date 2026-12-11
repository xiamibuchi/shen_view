#include <stdint.h>
#include <time.h>

uint64_t probe_uptime_us(void) {
  return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1000;
}
