# If an update breaks the site

The site is served straight from the `main` branch of this repository (GitHub Pages),
so going back = putting the previous version back on `main`.

## Fastest: undo the last update (1 minute)
On GitHub: **Commits** → open the bad commit → **Revert** (or ask Claude: "revert the last TCM update").
From a terminal:

    git revert --no-edit HEAD && git push

The live site updates in about 1 minute. Customers may need to reopen the page.

## Go back to a known good day
Every update is one commit with a plain-English message. To return to an earlier one:

    git log --oneline                   # find the last good commit (e.g. 91dc406)
    git revert --no-edit 91dc406..HEAD  # undo everything after it
    git push

On GitHub without a terminal: open the repository → History → each bad commit → Revert.

## Database changes
Database changes are the numbered files in `setup/` and are run by hand in the Supabase
SQL editor; a site rollback does not undo them. Each file says what it changes. If one
causes trouble, the previous version of a function is in the earlier numbered file: run
that function's `create or replace` block again.

## Lost data
Nightly encrypted backups: GitHub → Actions → "Nightly database backup" → latest run →
download `tcm-db-backup`. Unlock with `gpg -d file.sql.gz.gpg | gunzip > backup.sql`
(your BACKUP_PASSPHRASE), then run `backup.sql` in a new Supabase project's SQL editor.
