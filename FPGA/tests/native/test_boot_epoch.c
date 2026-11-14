#define WAVEFORM_MODEL_ONLY
#include "mock_waveform_hardware.c"
int main(void)
{
    epoch_tests();
    printf("BOOT_EPOCH_PASS checks=%u hardware=NOT_RUN\n", checks);
    return 0;
}
