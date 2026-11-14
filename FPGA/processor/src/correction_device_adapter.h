#ifndef CORRECTION_DEVICE_ADAPTER_H
#define CORRECTION_DEVICE_ADAPTER_H
#include "correction_controller.h"

/* A53 standalone adapter. Installs the manager before TCP initialization. */
int correction_device_adapter_init(void);
correction_controller_t *correction_device_adapter_controller(void);

#endif
