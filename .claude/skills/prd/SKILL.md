---
name: prd
description: Load only the WeFlow PRD sections you need, by ID, instead of reading whole PRD files. Use whenever a task, rule, code comment or message cites IDs like [RT-06], DM-03 or T-033, and before building anything the PRD specifies.
argument-hint: "<ID ...> | --grep <text> | --list [PREFIX]"
---
# Load PRD sections by ID

The PRD is 17 files in docs/prd/ (about 300 KB, roughly 80,000 tokens). Reading a whole file wastes context and pushes the task out of memory. Load only what the work needs.

If arguments were given, run `scripts/prd.sh $ARGUMENTS` and use the output.

How:
1. A task: `scripts/prd.sh T-033` prints the task. Its "Context:" line lists the section IDs to load next.
2. Sections: `scripts/prd.sh RT-06 DM-03 AI-05` prints them in order. Ask for all of them in one call.
3. Unknown ID: `scripts/prd.sh --grep "send window"` lists matching sections as `[ID] Title · file:lines`. Then print the one you need.
4. A chapter's contents: `scripts/prd.sh --list AI` (prefixes: OV AR ST DM AU UI RT AI PR BR CH CN AM PK SC BP T CC).
5. No Bash (read-only agents): find the ID in docs/prd/INDEX.md, for example `- [RT-06] Run lifecycle endpoints · 06-automation-runtime.md:60-98`, then Read that file with offset 60 and limit 39.

Rules:
- Load a section once per session. After a compaction, reload it instead of trusting your memory of its text.
- Follow a cross-reference only when the work needs it. Two levels deep is usually enough.
- The PRD beats assumptions. docs/DECISIONS.md beats the PRD when it records a later decision.
- Edit the PRD only when the project lead agrees or a task says so. Keep the `## [ID] Title` heading format, never renumber or reuse IDs, add new IDs at the end of their chapter, then run `scripts/prd.sh --index` to refresh INDEX.md.
