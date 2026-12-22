---
paths:
  - "n8n/**"
  - "src/server/n8n/**"
  - "src/automations/**"
---
# n8n and automation rules

Spec: RT-02 (n8n setup), RT-03 (template rules), RT-04 (deploy), AM-00 (automation anatomy), plus the automation's AM-xx section.

- n8n orchestrates, WeFlow code acts. Workflows only trigger, branch, wait, loop and call `/api/runtime/*` over HTTP. No client credentials, no LLM nodes, no direct calls to Gmail, WhatsApp, Slack or CRMs.
- Build and change templates in the local dev n8n through the `n8n-builder` agent and the n8n-mcp tools. Never hand-write or hand-edit workflow JSON beyond placeholder fixes, and never guess node parameters or typeVersions.
- Exported templates drop `id`, `active`, `versionId`, `meta`, `pinData` and `tags`, and use the placeholders in [RT-03].
- Every role JSON has test payloads in `n8n/templates/<key>/test-payloads/`, and the template lint test passes.
- Changing a template or its settings bumps the automation `version` in `definition.ts`.
- Never point the n8n-mcp server or `src/server/n8n` tests at production n8n.
