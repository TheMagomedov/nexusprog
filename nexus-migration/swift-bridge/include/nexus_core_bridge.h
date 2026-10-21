#ifndef NEXUS_CORE_BRIDGE_H
#define NEXUS_CORE_BRIDGE_H
#include <stddef.h>
#include <stdint.h>

/* ABI v1. Requests/responses are UTF-8 JSON, never null-terminated. Handles are
 * process-local integers, never addresses. All calls are synchronous and thread
 * safe but blocking: use a dedicated serial worker, never the UI thread.
 *
 * Caller provides valid readable request[0..length) / writable destination
 * [0..capacity) memory for the full call, without concurrent modification.
 * Request is copied/decoded before returning; no caller pointer is retained.
 *
 * Call once per command; size/copy MUST NOT re-execute the command. Release each
 * returned response once after copying. Zero handle means transport failure
 * with an uncertain execution outcome: reconcile before retrying a mutation.
 *
 * An in-flight synchronous mutation cannot be rolled back by cancelling Swift
 * Task. Cancellation accepted before worker execution prevents the command.
 * After start, receive/reconcile the result. No network is opened by this API.
 */
uint64_t nexus_bridge_call(const uint8_t *request, size_t length);
size_t nexus_bridge_response_size(uint64_t response);
/* 0 success; 1 null destination; 2 stale handle; 3 insufficient capacity;
 * 4 poisoned/unavailable registry. */
uint32_t nexus_bridge_response_copy(uint64_t response, uint8_t *destination, size_t capacity);
uint32_t nexus_bridge_response_release(uint64_t response);
#endif
