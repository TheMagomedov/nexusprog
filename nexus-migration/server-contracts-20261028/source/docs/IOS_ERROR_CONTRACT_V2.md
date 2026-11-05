# Request-validation error contract (opt-in envelope v2)

Scope: `RequestValidationError` (HTTP 422) only. This is a source-level privacy
fix, not a declaration that all application errors/logging are audited, deployed,
or ready on a physical device. It does not wrap arbitrary `HTTPException`, change
authentication outcomes, expose private input, or contact a database.

Registration is explicit in the API application:

```python
from fastapi.exceptions import RequestValidationError
from app.services.api_errors import request_validation_exception_handler

app.add_exception_handler(RequestValidationError, request_validation_exception_handler)
```

## Backward-compatible default

The familiar 422 `detail` array remains. Each entry contains only `loc`, `msg`
and `type`. `input`, `ctx`, raw body, raw/custom validator message, parser context,
regex patterns, expected enum values and custom error types are never copied.
Messages/types are selected from a fixed server allowlist; unknown types become
`invalid_value` / `Invalid value`.

```json
{
  "detail": [
    {"loc":["body","otp"],"msg":"Invalid integer","type":"int_parsing"}
  ]
}
```

Client code should map field/type or a stable error code, not compare old English
validator prose. This intentionally changes unsafe free-form validation messages.

## Additive v2

Send `X-Nexus-Error-Format: 2` to receive the same redacted detail plus:

```json
{
  "detail": [
    {"loc":["body","otp"],"msg":"Invalid integer","type":"int_parsing"}
  ],
  "error": {
    "code": "validation_error",
    "retryable": false,
    "trace_id": "trc_1234567890abcdef1234567890abcdef",
    "details": {"validation_errors":1,"truncated":false}
  }
}
```

The example identifier is synthetic. An absent/unknown header keeps the legacy
shape and is never reflected. V2 `details` has only the two listed fields. The
counter is the number returned (maximum 32), not a raw exception/context dump.
`truncated=true` means further validation issues were omitted.

All such responses set `Cache-Control: no-store`, `Vary: X-Nexus-Error-Format`
and a bounded, validated `X-Nexus-Trace-Id`. A valid request-state/context trace is
reused; otherwise an opaque server-generated trace is created. The handler does
not copy raw incoming trace, Authorization, Cookie or arbitrary request headers.
Existing middleware may establish the validated trace before the handler.

## Location privacy

- Only declared field names from the actual route's request/parameter JSON schema
  are eligible for echo; aliases must also satisfy the bounded safe-name syntax.
- Dictionary keys are **values supplied by the client**, not field names. They
  become `[key]`, even if a key matches a schema field in another union branch.
- Unknown fields/union labels become `[redacted]`. Without a usable route schema,
  only the safe source marker and redaction placeholder are emitted.
- Array positions are retained only when the schema establishes an array; JSON
  parser byte offsets are not echoed. Location depth is at most eight elements.
- A schema that cannot be generated fails closed to a less-specific location.

Example: `body.by_user.<private-user-input>.otp` becomes
`["body","by_user","[key]","otp"]`, never the private dictionary key.

## Boundaries still requiring separate work

HTTP 400/401/403/409/429 and custom server errors keep existing contracts; do not
assume they use this envelope or that arbitrary legacy `detail` is safe. Mapping
those responses requires endpoint-specific code/detail allowlists and a client
compatibility audit. Retry-After/backoff, semantic error codes, response-validation
failures, proxy errors, request logging and external monitoring scrubbing are not
implemented by this handler. Server-wide privacy claims must include those paths.

Automated regression coverage is in `tests/test_api_error_privacy.py`, including
nested dict keys, OTP/credential input, malformed JSON, custom messages/types,
extra fields, private headers, bounded lists and opt-in compatibility. Tests use
a local ASGI test app through the isolated runner; there is no production traffic.
