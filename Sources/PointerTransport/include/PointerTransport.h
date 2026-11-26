#pragma once
#include <stdint.h>
uint32_t SBPointerOpen(void);
int32_t SBPointerPlace(uint32_t connection, double x, double y);
void SBPointerClose(uint32_t connection);
