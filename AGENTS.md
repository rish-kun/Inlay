# Agent instructions for Snapline

## Code review

- Code reviews are done by a **GPT-6.1 Sol** agent (Codex model `gpt-6.1-sol`). Don't use another model for reviews unless the user names one.
- Review once per round of work, not at every checkpoint: one review of the whole round's changes before they are merged into `main`. Fix the confirmed findings, then merge.
