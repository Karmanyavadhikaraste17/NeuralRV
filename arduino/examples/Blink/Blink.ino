// Blink - the classic Arduino sketch on NeuralRV (LEDG0 on the DE2-115).
void setup() {
  pinMode(LED_BUILTIN, OUTPUT);
  Serial.begin(115200);
  Serial.println("Blink on NeuralRV");
}

void loop() {
  digitalWrite(LED_BUILTIN, HIGH);
  delay(500);
  digitalWrite(LED_BUILTIN, LOW);
  delay(500);
  Serial.print("millis = ");
  Serial.println(millis());
}
