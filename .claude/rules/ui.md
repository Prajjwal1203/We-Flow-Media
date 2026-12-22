---
paths:
  - "src/app/**/*.tsx"
  - "src/components/**"
---
# Console UI rules

Spec: UI-01 (design tokens), UI-02 (layout), UI-16 (formatting and states checklist), plus the page's own UI-xx section and the AU-02 permission rows it needs.

- Server components by default. Client components only for interaction; they never import `src/server/**`.
- Mutations are server actions or route handlers that call `requireRole()`, validate with zod and write an audit row. Never write to Supabase from the browser.
- Use shadcn/ui components and the design tokens. No new colours, fonts or one-off spacing.
- Every list and page has loading, empty, error and no-permission states ([UI-16]).
- Money with `formatINR()`, times with `formatInTz()` in the tenant's time zone.
- Hide what the role can't do, and still enforce it on the server.
- Founder-facing words: plain English, no internal names (no "n8n", "run_events", "tenant").
- Check the page in the Playwright MCP browser at 1440 px and 390 px before saying it's done.
