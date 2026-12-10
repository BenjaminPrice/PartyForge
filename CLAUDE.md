# Project operating instructions

## Authority and workflow

- Read `.ai/README.md` and the private project handoff before planning or changing anything. If the private handoff is missing, stop and ask the project owner to supply it. This file may reference the private folder; product code, code comments, commits, pull requests and public documentation must not.
- The project owner approves all designs before implementation. Research and read-only inspection may proceed without design approval. Present concrete designs, alternatives, trade-offs, acceptance criteria and unresolved issues, then wait for explicit approval. A request to start the project is not approval of every design. Material changes to an approved design require new approval.
- All repository changes must be made on a feature or research branch and submitted through a pull request for user review. Never commit directly to the default branch, self-approve, merge a PR, enable auto-merge, bypass checks or force-push shared history. The owner reviews and merges. Do not begin dependent work on an unmerged branch unless explicitly authorized.
- Keep changes small, focused, tested and independently reviewable. Use the repository's existing conventions where compatible with these instructions. Preserve unrelated work. Do not create or modify remote repositories, publish releases or contact third parties without owner authorization.
- `.ai/` is private and must be excluded using the repository-local `.git/info/exclude`, not a tracked `.gitignore`. Verify exclusion and the staged diff before every commit. Never stage, commit, upload or disclose private planning documents or their identifiers. Do not reference them in commits, PRs, source, public issues, release notes or comments. This top-level file is the explicit exception for mentioning the folder's existence; whether it is tracked is an owner decision.

## Code and comments

- Prefer clear names, small functions, explicit contracts and readable control flow over explanatory comments.
- Add a comment only when the current code genuinely needs explanation. Keep it short. Describe the current invariant, constraint, behavior or reason for a non-obvious decision; never describe past state, previous implementation, migration history or what changed. Do not narrate obvious code, repeat names, add boilerplate, or use comments as task tracking.
- Never include private document references, task identifiers, planning references or AI attribution in code or comments. Preserve legally required third-party notices; do not strip license notices to satisfy the comment preference.
- No AI attribution, generated-by footers or AI co-author trailers in commits or PRs. Use the existing configured Git identity; do not invent identities or remove legally required attribution.
- Do not leave debug logging, dead code, temporary workarounds or TODO placeholders in production changes unless explicitly approved as part of a design. Use explicit failure handling and meaningful tests.

## Product and technical constraints

- Build PartyForge: an interoperable WoW Forever Dungeon Finder and Party Finder, sharing a listing and discovery ecosystem.
- Prefer documented, supported WoW addon APIs. Verify behavior against the current Forever build. Never circumvent protected actions, secret-value restrictions, server grouping boundaries, throttles, or addon policy. Do not use external clients or services for matchmaking. No unattended gameplay automation.
- Full queue matchmaking requires an explicit 60-second Join confirmation from every participant (or an approved, genuine consent mechanism for mixed-addon parties). No actual party formation until all required participants confirm the same current match terms. Never claim external players have confirmed without evidence.
- Preserve advertised group and member messages, distinguish unavailable data from empty data, and respect privacy. Do not relay private conversations.
- Interoperate with OpenGroup and other relevant tools through verified, permitted interfaces. Avoid isolated networks and duplicate traffic. Do not copy code without license compatibility and required notices.
- All UI designs require owner approval, including dialogs, layout, settings, accessibility, combat behavior, and skin integration. Support default UI and common third-party UI setups including Ellesmere, ElvUI and TukUI using verified supported hooks or graceful fallbacks. Do not assume exact addon names or APIs; research them first.

## Before reporting completion

Run relevant tests, review the full diff, check packaging and privacy rules, and provide the owner with actual results, known limitations, in-game validation status, and a reviewable PR link when authorized and available. Never report unperformed tests or unverified API behavior as successful. Stop at approval and merge gates.
