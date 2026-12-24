/*
 * ina226_meter - external power meter for sdk/examples/energy_bench (docs/ENERGY_METHOD.md, level 2).
 *
 * Run it on a 3.3 V board (ESP32, RP2040, a 3.3 V Arduino). Do not use a 5 V board: its pull-up
 * would put 5 V on the FPGA pin.
 *
 * Wiring:
 *   INA226 VCC/GND  -> meter 3V3/GND          INA226 SDA/SCL -> meter SDA/SCL
 *   INA226 IN+/IN-  -> in series with the supply under test (IN+ on the supply side)
 *   INA226 VBUS     -> IN- (load side)
 *   marker          -> DE2-115 GPIO header PIN_AB22 -> meter pin MARK_PIN
 *   common ground between the meter and the DE2-115
 *
 * Output (read by tools/energy/ina226_logger.py --port ... --reps 40):
 *   NRVPWR,v1,...   S,t_us,phase,bus_mV,shunt_uV,current_uA,power_uW   E,n,t0_us,t1_us,0   END,...
 * Order does not matter: the meter waits for the start signal of energy_bench (4 pulses of 10 ms), because the
 * pin also floats high while the FPGA is configured. After NEVENTS events it prints END and waits again.
 */
#include <Wire.h>

#ifndef MARK_PIN
#define MARK_PIN 4
#endif
#ifndef NEVENTS
#define NEVENTS 10
#endif
#ifndef SHUNT_MOHM
#define SHUNT_MOHM 100        /* the resistor on the INA226 board: R100 = 100 milliohm */
#endif
#ifndef TAIL_SAMPLES
#define TAIL_SAMPLES 30       /* idle samples kept after the last event */
#endif

#define INA_ADDR   0x40
#define INA_CONFIG 0x4327     /* 4 averages, 1.1 ms bus + 1.1 ms shunt, continuous: 8.8 ms per sample */
#define SAMPLE_US  8800UL

static bool write16(uint8_t reg, uint16_t v)
{
  Wire.beginTransmission(INA_ADDR);
  Wire.write(reg);
  Wire.write((uint8_t)(v >> 8));
  Wire.write((uint8_t)v);
  return Wire.endTransmission() == 0;
}

static bool read16(uint8_t reg, uint16_t *v)
{
  Wire.beginTransmission(INA_ADDR);
  Wire.write(reg);
  if (Wire.endTransmission(false) != 0) return false;
  if (Wire.requestFrom(INA_ADDR, 2) != 2) return false;
  uint16_t hi = (uint16_t)Wire.read();
  *v = (uint16_t)((hi << 8) | (uint16_t)Wire.read());
  return true;
}

#define SYNC_PULSES 4
#define SYNC_US     10000UL

static uint32_t t_edge, next_sample, samples, errors;
static int events, tail, last_mark, sync, measuring;

void setup()
{
  Serial.begin(115200);
  pinMode(MARK_PIN, INPUT_PULLUP);
  Wire.begin();
  Wire.setClock(400000);
  last_mark = digitalRead(MARK_PIN);
  t_edge = micros();
}

/* true once the start signal is complete */
static bool wait_for_start()
{
  uint32_t now = micros();
  int mark = digitalRead(MARK_PIN);
  if (mark == last_mark) return false;
  uint32_t width = now - t_edge;
  bool right = width > SYNC_US * 6 / 10 && width < SYNC_US * 14 / 10;
  if (mark == LOW) sync = right ? sync + 1 : 0;          /* a high pulse ended */
  else if (sync && !right) sync = 0;                     /* the gap before it was wrong */
  last_mark = mark;
  t_edge = now;
  if (sync < SYNC_PULSES) return false;
  sync = 0;
  return true;
}

static void begin_measurement()
{
  events = tail = 0;
  samples = errors = 0;
  if (!write16(0x00, INA_CONFIG)) {
    Serial.println("NRVPWR,error,no INA226 at 0x40");
    return;
  }
  Serial.print("NRVPWR,v1,clk_hz=0,shunt_mohm=");
  Serial.print(SHUNT_MOHM);
  Serial.print(",sample_us=");
  Serial.print(SAMPLE_US);
  Serial.println(",mode=ext");
  next_sample = micros() + 2 * SAMPLE_US;
  measuring = 1;
}

void loop()
{
  if (!measuring) {
    if (wait_for_start()) begin_measurement();
    return;
  }
  uint32_t now = micros();
  int mark = digitalRead(MARK_PIN);
  if (mark != last_mark) {
    last_mark = mark;
    if (mark == LOW) {
      Serial.print("E,"); Serial.print(events); Serial.print(',');
      Serial.print(t_edge); Serial.print(','); Serial.print(now); Serial.println(",0");
      events++;
    }
    t_edge = now;
  }
  if ((int32_t)(now - next_sample) < 0) return;
  next_sample += SAMPLE_US;
  uint16_t sh, bv;
  if (!read16(0x01, &sh) || !read16(0x02, &bv)) { errors++; return; }
  int32_t sh_uv = ((int32_t)(int16_t)sh * 5) / 2;               /* 2.5 uV per bit */
  int32_t bus_mv = ((int32_t)bv * 5) / 4;                       /* 1.25 mV per bit */
  int32_t i_ua = (int32_t)(((int64_t)sh_uv * 1000) / SHUNT_MOHM);
  int32_t p_uw = (int32_t)(((int64_t)i_ua * bus_mv) / 1000);
  Serial.print("S,"); Serial.print(now); Serial.print(','); Serial.print(mark == HIGH ? 1 : 0); Serial.print(',');
  Serial.print(bus_mv); Serial.print(','); Serial.print(sh_uv); Serial.print(',');
  Serial.print(i_ua); Serial.print(','); Serial.println(p_uw);
  samples++;
  if (events >= NEVENTS && ++tail >= TAIL_SAMPLES) {
    Serial.print("END,"); Serial.print(samples); Serial.print(','); Serial.print(events);
    Serial.print(",errors="); Serial.println(errors);
    measuring = 0;
  }
}
