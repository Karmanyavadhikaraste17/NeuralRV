/**
 * ============================================================================
 * @file dht.c
 * @brief DHT11 Single-Wire Bit-Banging Driver Implementation
 *
 * @details
 * This driver interfaces with the DHT11 temperature and humidity sensor via GPIO Pin 4.
 * Because the DHT11 uses a proprietary single-wire bidirectional protocol with
 * tight microsecond-level timing tolerances, this implementation uses the SoC's
 * 64-bit hardware real-time cycle counter (`mtime`) for sub-microsecond precision.
 *
 * Timing & Clock Frequency Calibration:
 *   - CPU Clock Frequency: 50 MHz (1 clock cycle = 20 ns, 50 cycles = 1 us).
 *   - Wakeup Pulse: 20 ms active-low pulse from CPU to wake up the sensor.
 *   - Sensor Acknowledgment: DHT11 pulls low for ~80 us, then high for ~80 us.
 *   - Bit Frame Timing:
 *       Every bit begins with a 50 us low level.
 *       Bit '0': 26-28 us high level.
 *       Bit '1': ~70 us high level.
 *       Decision Threshold: 40 us (2,000 cycles at 50 MHz).
 *   - Open-Drain Emulation: The GPIO output is clamped to logic 0. Setting the
 *     direction to input lets the external 4.7k - 10k resistor pull the line high.
 * ============================================================================
 */

#include "dht.h"
#include "gpio.h"
#include "timer.h"
#include "soc.h"

/**
 * @name DHT11 Pin and Clock Configuration
 * @{
 */
#define DHT_PIN_BIT         (1 << 4)                                ///< GPIO Pin 4 mapped to DHT11 data line
#define CYCLES_PER_US       50                                      ///< 50 clock cycles per microsecond at 50 MHz
/** @} */

/**
 * @brief Drive the DHT11 data pin low (active drive).
 *
 * Enables GPIO output driver. Since GPIO_OUT bit 4 is set to 0 during init,
 * enabling output pulls the bus down to 0V (ground).
 */
static inline void set_pin_out(void) {
    GPIO_DIR |= DHT_PIN_BIT;
}

/**
 * @brief Release the DHT11 data pin to input mode (high impedance).
 *
 * Disables GPIO output driver, allowing the external pull-up resistor to
 * pull the line high to VDD.
 */
static inline void set_pin_in(void) {
    GPIO_DIR &= ~DHT_PIN_BIT;
}

/**
 * @brief Read the current digital logic level of the DHT11 data pin.
 *
 * Samples the synchronized GPIO input register.
 *
 * @return 1 if pin is High, 0 if pin is Low.
 */
static inline uint32_t read_pin(void) {
    return (GPIO_IN & DHT_PIN_BIT) ? 1 : 0;
}

/**
 * @brief Initialize GPIO pin state for DHT11 single-wire communication.
 */
void dht_init(void) {
    GPIO_OUT &= ~DHT_PIN_BIT; /* Always drive 0 when in output mode (open-drain emulation) */
    set_pin_in();             /* Default to input: allow pull-up resistor to hold line high */
}

/**
 * @brief Wait for the GPIO pin to transition to the expected logic state.
 *
 * Polls the pin status register with an absolute timeout calculated using the
 * 64-bit hardware MTIME counter.
 *
 * @param state  Target logic state (0 = Low, 1 = High).
 * @param max_us Maximum timeout in microseconds to wait before aborting.
 *
 * @return True if target state was reached before timeout; false if timed out.
 */
static bool wait_for_state(uint32_t state, uint32_t max_us) {
    uint64_t start = timer_get_mtime();
    uint64_t timeout = start + ((uint64_t)max_us * CYCLES_PER_US);

    while (read_pin() != state) {
        if (timer_get_mtime() > timeout) {
            return false;
        }
    }
    return true;
}

/**
 * @brief Execute a 40-bit readout transaction from the DHT11 sensor.
 *
 * Executes the 4-phase transaction sequence:
 *   Phase 1: MCU asserts active-low start signal for 20 ms.
 *   Phase 2: MCU releases line and validates sensor acknowledgment pulses.
 *   Phase 3: Samples 40 pulse-width modulated bits with individual bit timeout protection.
 *   Phase 4: Computes and validates 8-bit checksum byte.
 *
 * @param[out] humidity_int Relative humidity integer percentage (0..100%).
 * @param[out] humidity_dec Relative humidity fractional part.
 * @param[out] temp_int     Temperature integer value in degrees Celsius (0..50 C).
 * @param[out] temp_dec     Temperature fractional part.
 *
 * @return True if read succeeded and checksum verified; false otherwise.
 */
bool dht_read(uint8_t *humidity_int, uint8_t *humidity_dec, uint8_t *temp_int, uint8_t *temp_dec) {
    uint8_t data[5] = {0, 0, 0, 0, 0};

    /* ------------------------------------------------------------------------
     * Phase 1: MCU Start Signal (Wakeup Pulse)
     * Drive the bus Low for 20 ms, then release to input.
     * ------------------------------------------------------------------------ */
    set_pin_out();
    timer_delay_cycles(20000 * CYCLES_PER_US); /* 20 ms active low */
    set_pin_in();

    /* ------------------------------------------------------------------------
     * Phase 2: Sensor Acknowledgment Handshake
     * DHT11 should pull line Low (20-40 us), pull High (80 us), then pull Low (50 us).
     * ------------------------------------------------------------------------ */
    if (!wait_for_state(0, 80))  return false; /* Wait for DHT11 response Low */
    if (!wait_for_state(1, 100)) return false; /* Wait for DHT11 response High */
    if (!wait_for_state(0, 100)) return false; /* Wait for start of first data bit */

    /* ------------------------------------------------------------------------
     * Phase 3: Sample 40 Serial Data Bits
     * Each bit starts with a 50 us Low pulse. The duration of the following
     * High pulse conveys the bit value: 26-28 us for '0', ~70 us for '1'.
     * ------------------------------------------------------------------------ */
    for (int i = 0; i < 40; i++) {
        /* Wait for end of 50 us Low prefix (pin transitions to High) */
        if (!wait_for_state(1, 100)) return false;

        /* Measure duration of High pulse */
        uint64_t start = timer_get_mtime();
        if (!wait_for_state(0, 100)) return false; /* Timeout if High pulse exceeds 100 us */
        uint64_t duration_cycles = timer_get_mtime() - start;

        /* If pulse duration > 40 us (2000 cycles), bit is 1; otherwise bit is 0 */
        if (duration_cycles > (40 * CYCLES_PER_US)) {
            data[i / 8] |= (1 << (7 - (i % 8)));
        }
    }

    /* ------------------------------------------------------------------------
     * Phase 4: Validate Checksum Byte
     * The 5th byte must equal the low 8 bits of the sum of the first 4 bytes.
     * ------------------------------------------------------------------------ */
    uint8_t checksum = (uint8_t)(data[0] + data[1] + data[2] + data[3]);
    if (checksum != data[4]) {
        return false; /* Checksum mismatch: packet corrupted */
    }

    *humidity_int = data[0];
    *humidity_dec = data[1];
    *temp_int     = data[2];
    *temp_dec     = data[3];
    return true;
}

