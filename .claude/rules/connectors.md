---
paths:
  - "src/server/connectors/**"
  - "src/app/api/oauth/**"
  - "src/app/api/whatsapp/**"
  - "src/app/api/slack/**"
---
# Connector rules

Spec: CN-01 (ConnectorDef), CN-02 (secret and config shapes), the connector's own CN-xx or CH-xx section, and SC-04 (platform rules).

- Tokens and keys live only in Vault (via `src/server/secrets/vault.ts`). The `connections` row keeps config and a secret ID, nothing secret.
- Client-owned apps: the client's Google OAuth client, Slack app and WhatsApp Business account. WeFlow never shares one app across clients.
- OAuth: PKCE plus a signed `state` (`OAUTH_STATE_SECRET`), exact redirect URIs, least scopes from the scopes table.
- Verify webhook signatures (Meta app secret, Slack signing secret) before parsing. Reject old timestamps.
- Respect rate limits with backoff. On 401 or revoked access, mark the connection `error`, notify the tenant and stop retrying.
- WhatsApp: templates outside the 24-hour window, human handoff available, no debt collection, never ask for PAN, Aadhaar or account numbers in chat.
- Every connector has a `healthCheck()` and unit tests with recorded fixtures (msw). No live calls in tests.
