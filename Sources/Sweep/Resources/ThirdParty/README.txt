Sweep 0.6.0 UI reference

macos27-claude by a2d2-dev
https://github.com/a2d2-dev/macos27-claude

The native SwiftUI appearance adapts the glass material hierarchy, Finder sidebar selection and toolbar proportions from src/styles/glass.css and src/apps/finder/index.tsx. The reference MIT license is included alongside this file.

---

Mole — independent bundled program (GPL-3.0)
https://github.com/tw93/Mole

Sweep bundles Mole as a separate, unmodified program in
Contents/Resources/Mole. Sweep (MIT) does NOT link against Mole; it launches
the `mole` entrypoint through Process and reads JSON from stdout. Only
read-only commands are exposed: `status --json`, `analyze --json <dir>`,
`uninstall --list` and `--version`. Mole's cleaning, purge, installer, slim,
optimize and uninstall (without --list) commands are never invoked.

The GPL-3.0 full text, the exact source revision, rebuild instructions and
the complete corresponding source (Go + shell) are included in that same
directory: see LICENSE and SOURCE.txt.
