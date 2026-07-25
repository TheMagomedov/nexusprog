# Authentication flow

## Email code

1. `POST /send-code` without Bearer: `{email,is_login}`.
2. `POST /verify-code`: `{email,code,device_name,device_type}`.
3. Existing user receives access/refresh pair. New user receives short-lived `temp_token`.
4. New user completes `POST /set-profile` with temp token, username, display name and device metadata.
5. Client loads `GET /users/me` and enters the authenticated app.

This route/model sequence matches `LiveAuthRemoteAPI` and OpenAPI: **EXISTS_AND_VERIFIED**.

## Refresh

`LiveAPIClient` performs unauthenticated `POST /refresh-token` with refresh token, single-flight across concurrent 401 responses. It atomically replaces both tokens and retries an authenticated request at most once. Refresh 401/403 invalidates only the matching active credential; timeout/network/5xx does not erase offline session state. Status: **EXISTS_AND_VERIFIED**.

Credentials are held in Keychain-backed account-scoped vaults. Request ownership uses `expectedAccountID` to prevent a response from one account being applied after account switching. Status: **CLIENT_ONLY**.

## Logout and revocation

The server contract requires best-effort deletion of push and VoIP registrations, followed by `POST /users/logout`, then local credential/cache/E2EE cleanup. Individual adapters for both token types and logout exist. Full atomic orchestration under every exit path was not live-tested in this audit: **EXISTS_BUT_INCOMPLETE**.

## Other auth capabilities

| Capability | Статус |
|---|---|
| QR login backend routes | EXISTS_BUT_INCOMPLETE |
| 2FA generate/enable backend routes | EXISTS_BUT_INCOMPLETE |
| Dedicated staging auth environment | UNKNOWN |

No access token, refresh token, temporary token or device token is logged or reproduced in these documents.
