---
paths:
  - "src/server/brain/**"
  - "src/app/**/brain/**"
---
# Company Brain rules

Spec: BR-01 (what the Brain is), BR-02 (visibility), BR-04 (chunking and embeddings), BR-11 (privacy), BR-12 (retention), plus the section for the part you touch.

- Visibility is `company` or `personal`. Personal rows are seen only by their owner: never by other members, tenant owners or agency staff, and never in digests or a shared-channel Slack Ask.
- Every query goes through `brain_search()` or repo functions that apply `can_see_row()`. No raw selects on Brain tables.
- Ingest respects each source's sync cursor and backfill window, is idempotent, and skips excluded channels and labels.
- Embeddings are local (`EMBEDDING_MODEL`, 384 dimensions, "query: " and "passage: " prefixes). Changing the model means a re-embed job, never mixed vectors.
- Nightly understanding uses batches where allowed and respects `brain.max_items_per_night` and the tenant budget.
- Answers cite their sources. If the Brain doesn't know, it says so.
