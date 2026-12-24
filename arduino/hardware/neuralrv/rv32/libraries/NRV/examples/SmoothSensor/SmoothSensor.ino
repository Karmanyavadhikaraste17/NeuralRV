// Low-pass filter over a block of samples from a sensor: 32 taps, 16-bit data, Q15 coefficients.
#include <nrv.h>

const int TAPS = 32, BLOCK = 128;
int16_t taps[TAPS];
int16_t samples[BLOCK + TAPS - 1];   // the last TAPS-1 samples of the previous block come first
int16_t smooth[BLOCK];

int16_t readSensor() {               // replace by your sensor, e.g. the I2C accelerometer
  static uint32_t n = 0;
  n++;
  return (int16_t)((n % 50 < 25 ? 6000 : -6000) + (int)(n * 7919 % 2000) - 1000);
}

void setup() {
  Serial.begin(115200);
  for (int i = 0; i < TAPS; i++) taps[i] = 32767 / TAPS;
}

void loop() {
  memmove(samples, samples + BLOCK, (TAPS - 1) * sizeof(int16_t));
  for (int i = 0; i < BLOCK; i++) samples[TAPS - 1 + i] = readSensor();
  nrv_fir_q15(smooth, samples, BLOCK + TAPS - 1, taps, TAPS);
  Serial.println(smooth[BLOCK - 1]);
}
