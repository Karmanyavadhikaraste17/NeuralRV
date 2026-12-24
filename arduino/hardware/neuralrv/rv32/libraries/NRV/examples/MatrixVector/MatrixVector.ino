// y = A * x on the systolic array. Nothing in this sketch is about hardware.
#include <nrv.h>

int8_t A[32][64], x[64];
int    y[32];

void setup() {
  Serial.begin(115200);
  for (int i = 0; i < 32; i++)
    for (int k = 0; k < 64; k++) A[i][k] = i - k;
  for (int k = 0; k < 64; k++) x[k] = k % 7;

  unsigned long t = micros();
  nrv_matvec(y, A, x, 32, 64);
  t = micros() - t;

  Serial.print("y[0] = ");
  Serial.println(y[0]);
  Serial.print("microseconds: ");
  Serial.println(t);
  nrv_explain();
}

void loop() {}
