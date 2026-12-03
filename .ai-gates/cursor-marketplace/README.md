# Cursor marketplace root files

Copy the files listed below from this directory to the GitHub repo root of `zhaobolun-code/ai-gates`, as a sibling of `.ai-gates/`.

Do not copy this README.md. The repository root `README.md` is the English homepage. Copying this file over it replaces that homepage.

```text
.cursor-plugin/plugin.json
plugin-hooks.json
assets/logo.svg
skills/ai-gates/SKILL.md
```

`plugin.json` `version` must match `.ai-gates/skills/VERSION`.

Do not point `"skills"` at `.ai-gates/skills` (that would double-load job skills next to the project portal).

`plugin-hooks.json` uses `pwsh` (PowerShell 7) on every platform. Windows users who install the marketplace plugin need PowerShell 7 available on `PATH`; this does not change Windows project hooks, which still use PowerShell 5.1.
