#pragma once
// Stable ABI of core/apple_exports.go. Go copies all input before returning.
char *VBParse(const char *links);
int VBCheck(const char *config);
int VBStart(const char *config);
int VBInput(const void *bytes, int length);
int VBOutput(void *bytes, int capacity);
void VBStop(void);
