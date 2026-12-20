#include "vibnet.h"
static int8_t in[VIBNET_INPUT_SIZE], out[VIBNET_OUTPUT_SIZE];
int main(void) { return vibnet_run(in, out, 0); }
