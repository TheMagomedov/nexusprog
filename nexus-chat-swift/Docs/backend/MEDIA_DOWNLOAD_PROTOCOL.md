# Media download protocol

## Confirmed contract

1. Resolve absolute HTTPS or server-relative media URL against API origin.
2. Treat URL and query signature as opaque.
3. When expired, call `POST /files/media-url/refresh` with the old URL.
4. Use returned URL; downloads can answer `206 Partial Content` and support `Range`.

Signed refresh and ordinary foreground document/media download are **EXISTS_AND_VERIFIED**. `OrdinaryMediaResourceService` validates Nexus hosts/paths, deduplicates refreshes per account+URL, caps document bytes, rejects protected/view-once assets and creates app-owned temporary copies for sharing.

## Current limitations

| Capability | Статус | Причина |
|---|---|---|
| Foreground full download | EXISTS_AND_VERIFIED | URLSession download with size/redirect validation |
| Background URLSession | EXISTS_BUT_INCOMPLETE | intentionally not inferred |
| Resume from partial data | EXISTS_BUT_INCOMPLETE | server supports Range, but ETag/version/renewal semantics are not confirmed |
| Persistent download task store | MISSING | no confirmed unified durable transfer contract |
| Sharing protected/view-once media | NOT_REQUIRED | deliberately prohibited |

Failed refresh with authoritative 4xx must not fall back to an old signed URL. Network/server failure handling can preserve an unexpired original URL, but a forced ownership refresh rejects 4xx.
