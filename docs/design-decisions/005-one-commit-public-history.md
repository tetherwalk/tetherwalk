# 005. One-commit public history cut from an allow-list

## Context
The project was developed in a private repository with design drafts, test notes, contact records and tools tied to one machine. Opening that history as it is
would publish all of it, and removing files from a history that already exists is easy to get wrong.

## Decision
- The public repository starts as a single commit, produced by an export script from the private one.
- What goes in is an allow-list of paths, not a list of exclusions: a new file is private until it is added on purpose. Anything from the private area is refused outright.
- The export also scans the cut: secrets, private paths, internal wording, process traces such as phase codes or commit hashes in public documents, and images over a size budget. A failure stops the export.
- A check mode of that script runs the same rules without writing, and the rules have their own tests.
- The history is replaced by documents meant for readers: the [changelog](../../CHANGELOG.md), the [development log](../devlog.md) and these notes.

## Alternatives considered
- **Publish the full history.** Honest, but it exposes drafts and internal records that were never meant to be public.
- **Rewrite the history with a filter tool.** Keeps the commits but any missed path stays in an old commit forever.
- **Develop in public from the start.** Not possible once the first work had been done privately.

## Consequences
- Contributors see no blame history before the alpha; the changelog and development log carry the story instead.
- A rule that blocks a legitimate document is fixed in the rules file with a test, not by weakening the scan.
- Every new public document needs an entry in the allow-list, which doubles as a review step.
- Published history from here on is normal: later changes are ordinary commits.
