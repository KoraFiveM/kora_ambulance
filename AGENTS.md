# kora_ambulance agent guide

kora_ambulance is the server-authoritative EMS job for Kora: it covers the death state machine, anatomical wounds, treatment and CPR, hospital check-in and billing, duty vehicles, stretchers, dispatch, and a guarded `hospital:*` compatibility layer. `config.lua` holds all settings. `shared/` has the pure helpers (wounds, items, downed health, hospital menu), `server/` holds the authority (`server/compat/` for the legacy adapter), `client/` handles presentation only, and `.workspace/test/` contains plain-Lua smoke tests (`.workspace/test/run.sh`).

## Documentation

User-facing documentation lives in `.workspace/docs/` (Markdown, published via the Kora Docusaurus site, kora_docs_next). Read `.workspace/docs/index.md` first (overview and a map of every page). Layout: `installation.md` (dependencies, start order, manifest, requirements), `how-to-use.md` (how the modules fit together), `commands.md` (commands, keybinds, controls), `api/` (exports: `api/index.md`, `api/death.md`, `api/hospital-compat.md`), and topic pages (`configuration.md`, `items.md`, `events.md`, `database.md`, `compatibility.md`, `features/*`). Update the page that owns the topic; there is no separate exports page.

When you add, change, or remove a feature, config option, command, export, event, item, permission, or database table/column, update the matching page in `.workspace/docs/` in the same change. Keep docs accurate to the code; do not document behaviour that does not exist.

Docs rules: plain Markdown with `title`/`sidebar_position` front matter (no `id`/`slug`), relative links only between docs pages, assets inside `.workspace/docs/`, fenced code blocks with a language, and no raw `<`, `>`, `{`, `}` outside code (pages are parsed as MDX). The release version comes from `fxmanifest.lua`'s `version` field.

Docs live in `.workspace/docs/`, kora_qa scenarios in `.workspace/qa/`. Release notes live in `.workspace/CHANGELOG.md` and `.workspace/patchnotes.md`; the version check is `server/kora_versioncheck.lua`.

## Shared contribution standards

Read [CONTRIBUTING.md](.github/CONTRIBUTING.md) before editing. Humans and agents follow
the same Kora standards and self-contained local Lua checks. Preserve the domain
constraints above and in module guides; record policy conflicts explicitly.

Copyright © 2026 Kora Framework (new contribution guidance).
