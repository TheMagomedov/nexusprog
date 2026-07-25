#ifndef NEXUS_E2EE_H
#define NEXUS_E2EE_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

char *nexus_e2ee_call(
    const uint8_t *request,
    size_t request_len,
    const uint8_t *storage_key,
    size_t storage_key_len
);

void nexus_e2ee_string_free(char *value);

#ifdef __cplusplus
}
#endif

#endif

