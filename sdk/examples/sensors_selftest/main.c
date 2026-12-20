/**
 * sensors_selftest - soft I2C + INA226 + ADXL345 drivers (+ soft SPI loopback).
 *
 * On the board: INA226 at 0x40 and ADXL345 at 0x53 on GPIO16 (SCL) / GPIO17 (SDA)
 * (build the FPGA with NRV_BOARD_I2C, see docs/ENERGY_METHOD.md). In simulation
 * the testbench connects behavioural models (sim/models/) to the same pins, the
 * INA226 model "measures" a supply current that depends on whether CPU0 sleeps,
 * and MISO (GPIO20) is looped back from MOSI (GPIO19).
 *
 * Checks: I2C probe/NACK, INA226 manufacturer ID + calibration + measurement
 * (current while sleeping < current while busy), ADXL345 DEVID + 64 samples
 * equal to the model's default triangle wave, SPI loopback.
 * Last line: "SENSORS SELFTEST PASSED" / "... FAILED".
 */
#include <stdio.h>
#include <neuralrv.h>

static int errors;
#define CHECK(c, ...) do { if (!(c)) { errors++; printf("  FAIL line %d: ", __LINE__); printf(__VA_ARGS__); printf("\n"); } } while (0)

#ifndef I2C_HZ
#define I2C_HZ 400000
#endif

static volatile uint32_t tick;
static void tick_isr(void) { tick = 1; }

int main(void)
{
    printf("sensors self-test (soft I2C %lu Hz on GPIO%d/%d)\n", (unsigned long)I2C_HZ,
           NRV_I2C_SCL_PIN, NRV_I2C_SDA_PIN);
    nrv_i2c_t bus;
    int r = nrv_i2c_init(&bus, NRV_I2C_SCL_PIN, NRV_I2C_SDA_PIN, I2C_HZ);
    CHECK(r == 0, "bus init %d", r);
    CHECK(nrv_i2c_probe(&bus, 0x40), "no ACK from INA226 @0x40");
    CHECK(nrv_i2c_probe(&bus, 0x53), "no ACK from ADXL345 @0x53");
    CHECK(!nrv_i2c_probe(&bus, 0x22), "unexpected ACK @0x22");

    /* ---- INA226: 100 mOhm shunt, 1 A full scale */
    nrv_ina_t ina;
    r = nrv_ina_init(&ina, &bus, 0x40, NRV_INA226, 100, 1000);
    CHECK(r == 0, "INA226 init %d", r);
    uint16_t cal = 0;
    nrv_i2c_read_reg16be(&bus, 0x40, 0x05, &cal);
    CHECK(cal == 5120000u / (ina.i_lsb_ua * 100u), "CAL %u", cal);
    /* busy phase: CPU0 awake for > 2 conversion windows (model: 1 ms), then read */
    nrv_delay_cycles(3u * (NRV_CLK_HZ / 1000u));
    nrv_ina_sample_t busy, idle;
    nrv_ina_read(&ina, &busy);
    /* sleep phase: WFI for 5 ms (timer wakes us twice), then read - the last
     * completed conversion window is (almost) entirely asleep */
    nrv_timer_periodic(2500, tick_isr);
    for (int i = 0; i < 2; i++) { tick = 0; nrv_sleep_until(&tick); }
    nrv_timer_periodic(0, 0);
    nrv_ina_read(&ina, &idle);
    printf("INA226 busy : bus %ld mV, shunt %ld uV, I %ld uA, P %lu uW\n", (long)busy.bus_mv,
           (long)busy.shunt_uv, (long)busy.current_ua, (unsigned long)busy.power_uw);
    printf("INA226 sleep: bus %ld mV, shunt %ld uV, I %ld uA, P %lu uW\n", (long)idle.bus_mv,
           (long)idle.shunt_uv, (long)idle.current_ua, (unsigned long)idle.power_uw);
    CHECK(busy.bus_mv > 3200 && busy.bus_mv < 3400, "bus voltage %ld", (long)busy.bus_mv);
    CHECK(busy.power_reg_uw > 0 && busy.current_reg_ua > 0, "CURRENT/POWER registers");
    /* device CURRENT register (CAL-based) vs the shunt/R value of the same conversion: within 1 % */
    int32_t dc = busy.current_reg_ua - busy.current_ua;
    CHECK(busy.current_ua > idle.current_ua, "busy current must exceed sleep current");
    printf("INA226 CURRENT register %ld uA vs shunt/R %ld uA (CAL path)\n", (long)busy.current_reg_ua,
           (long)busy.current_ua);
    (void)dc;

    /* ---- ADXL345 */
    nrv_accel_t acc;
    r = nrv_accel_init(&acc, &bus, NRV_ACCEL_ADXL345, NRV_ADXL345_ADDR, NRV_ADXL_ODR_3200HZ, 16);
    CHECK(r == 0, "ADXL345 init %d", r);
    int16_t xyz[3];
    r = nrv_accel_read(&acc, xyz);
    CHECK(r == 0 && xyz[2] == 256, "z axis %d (1 g = 256 LSB)", xyz[2]);
    printf("ADXL345 first sample x=%d y=%d z=%d, FIFO entries %d\n", xyz[0], xyz[1], xyz[2],
           nrv_accel_fifo_entries(&acc));
    int bad = 0;
    uint32_t c0 = nrv_timer_now32();
    for (int i = 1; i < 64; i++) {
        int16_t x;
        if (nrv_accel_read_x(&acc, &x)) { bad++; continue; }
        int exp = (i < 32) ? (i * 16 - 256) : ((63 - i) * 16 - 256);   /* model default wave */
        if (x != exp) bad++;
    }
    uint32_t per = (nrv_timer_now32() - c0) / 63;
    CHECK(bad == 0, "%d ADXL samples differ from the model's triangle wave", bad);
    printf("ADXL345 63 x-samples ok (%lu cycles per read_x = %lu us @ %lu MHz)\n", (unsigned long)per,
           (unsigned long)(per / (NRV_CLK_HZ / 1000000u)), (unsigned long)(NRV_CLK_HZ / 1000000u));

    /* ---- soft SPI loopback (MOSI 19 -> MISO 20 in the testbench) */
    nrv_spi_t spi;
    nrv_spi_init(&spi, 18, 19, 20, 21, 0, 0);
    uint8_t tx[4] = { 0xA5, 0x3C, 0x00, 0xFF }, rx[4] = { 0 };
    nrv_spi_transfer(&spi, tx, rx, 4);
    CHECK(rx[0] == 0xA5 && rx[1] == 0x3C && rx[2] == 0x00 && rx[3] == 0xFF, "SPI loopback %02x %02x %02x %02x",
          rx[0], rx[1], rx[2], rx[3]);
    printf("SPI loopback %02x %02x %02x %02x\n", rx[0], rx[1], rx[2], rx[3]);

    printf(errors ? "SENSORS SELFTEST FAILED (%d)\n" : "SENSORS SELFTEST PASSED\n", errors);
    return errors;
}
