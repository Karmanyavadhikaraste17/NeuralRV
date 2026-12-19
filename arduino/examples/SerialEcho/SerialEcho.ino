// SerialEcho - echoes received bytes in upper case, counts button presses on
// PIN_SENSOR with attachInterrupt (emulated by 1 kHz pin sampling).
volatile unsigned presses = 0;
void onPress() { presses++; }

void setup() {
  Serial.begin(115200);
  pinMode(LED1, OUTPUT);
  pinMode(PIN_SENSOR, INPUT);
  attachInterrupt(digitalPinToInterrupt(PIN_SENSOR), onPress, RISING);
  Serial.println("SerialEcho ready");
}

void loop() {
  while (Serial.available()) {
    int c = Serial.read();
    Serial.write((uint8_t)toupper(c));
  }
  static unsigned last = 0;
  if (presses != last) {
    last = presses;
    digitalWrite(LED1, last & 1);
    Serial.printf("presses=%u t=%lu ms\r\n", last, millis());
  }
}
