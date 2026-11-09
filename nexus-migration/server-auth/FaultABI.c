/* Synthetic transport faults only. Never link this file into the app or the
 * real Rust ABI probe. It pretends a mutation ran before losing its response. */
#include <stdatomic.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

static _Atomic uint32_t fault;
static _Atomic uint64_t calls, mutations, releases, closes, live;
static uint32_t response_fault;
static const char *response_body;
static uint64_t response_identity;

void nexus_auth_test_fault(uint32_t value) { atomic_store(&fault, value); }
uint64_t nexus_auth_test_calls(void) { return atomic_load(&calls); }
uint64_t nexus_auth_test_mutations(void) { return atomic_load(&mutations); }
uint64_t nexus_auth_test_releases(void) { return atomic_load(&releases); }
uint64_t nexus_auth_test_closes(void) { return atomic_load(&closes); }
uint64_t nexus_auth_test_live(void) { return atomic_load(&live); }

uint64_t nexus_bridge_call(const uint8_t *request, size_t length) {
    atomic_fetch_add(&calls, 1);
    char *text = malloc(length + 1);
    if (!text) return 0;
    memcpy(text, request, length);
    text[length] = 0;
    response_fault = 0;
    if (strstr(text, "server_auth_flow_open") || strstr(text, "server_auth_durable_open")) {
        response_body = "{\"version\":1,\"ok\":true,\"result\":{\"session\":17,\"state\":{\"stage\":\"idle\"}}}";
    } else if (strstr(text, "server_auth_flow_close") || strstr(text, "server_auth_durable_close")) {
        atomic_fetch_add(&closes, 1);
        response_body = "{\"version\":1,\"ok\":true,\"result\":{\"closed\":true}}";
    } else {
        if (strstr(text, "\"action\":\"send_code\"")) {
            atomic_fetch_add(&mutations, 1);
            response_fault = atomic_exchange(&fault, 0);
        }
        response_body = "{\"version\":1,\"ok\":true,\"result\":{\"state\":{\"stage\":\"idle\"},\"effect\":null,\"failure\":null}}";
    }
    free(text);
    if (response_fault == 1) return 0;
    if (response_fault == 3) response_body = "{malformed";
    if (response_fault == 5) response_body = "{\"version\":2,\"ok\":true,\"result\":{}}";
    atomic_fetch_add(&live, 1);
    return ++response_identity;
}
size_t nexus_bridge_response_size(uint64_t response) {
    if (response != response_identity || !atomic_load(&live) || response_fault == 6) return 0;
    return response_fault == 4 ? 3 * 1024 * 1024 : strlen(response_body);
}
uint32_t nexus_bridge_response_copy(uint64_t response, uint8_t *destination, size_t capacity) {
    if (response != response_identity || !atomic_load(&live)) return 2;
    if (response_fault == 2) return 4;
    size_t count = strlen(response_body);
    if (capacity < count) return 3;
    memcpy(destination, response_body, count);
    return 0;
}
uint32_t nexus_bridge_response_release(uint64_t response) {
    if (response != response_identity || !atomic_load(&live)) return 2;
    atomic_fetch_sub(&live, 1);
    atomic_fetch_add(&releases, 1);
    return 0;
}
