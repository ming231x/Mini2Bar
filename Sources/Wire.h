#pragma once
#include <stdint.h>
typedef struct {
    int ok, concealed, invalid, submitErrors, readErrors, pulls, zeros;
    double inputPower, outputPower, peak;
} LabStats;
int LabStart(uint32_t externalDevice);
void LabDecode(const uint8_t *payload, uint64_t stamp);
LabStats LabSnapshot(void);
void LabStop(void);
uint32_t CheckVirtual(void);
