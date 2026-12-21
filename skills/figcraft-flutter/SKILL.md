---
name: figcraft-flutter
description: Implement or update Granin Flutter Android UI from the accepted ui.figcraft design using FigCraft MCP, reusable widgets, design tokens and visual verification. Use for design-to-code work and checking implementation against the mockup; canvas editing follows the separate FigCraft review workflow in AGENTS.md.
---

# FigCraft to Flutter

Use the repository's `AGENTS.md`, `DESIGN.MD`, `UX.MD` and `SPEC.MD` for the current requirements. The accepted main version of `ui.figcraft` specifies appearance. UX and SPEC define application behaviour and calculations; prototype expressions and example data are not an implementation of them. Raise material contradictions rather than silently changing the requirements or mockup.

This skill lives at `skills/figcraft-flutter/SKILL.md` and is loaded through `AGENTS.md`. Do not assume it is installed in Codex's skill menu. Resolve repository files from the repository root and references below from this skill's directory.

## Read the intended design

1. Identify the main document and requested page, frame IDs and states. Use `run_command` with `doc.list` and a shallow `inspect_document`; then pass the document explicitly to reads. Do not implement whichever review branch or selection happens to be in front. In a headless session, `open_file` on the saved `ui.figcraft` opens the main document; do not open a branch. See [MCP details](references/mcp.md) for connection fallback and call examples.
2. Read `design_context` for the target IDs. Fetch required subtrees when `truncated` or `childCount` indicates missing children. `explicit` holds authored values; `derived` is layout at this size. Read relevant annotations with `annotation.list`, component variants and instance overrides. A missing breakpoint is not a requirement for a new platform.
3. Capture **and inspect** a `screenshot` of the same frame/state before implementing it. For dynamic states, read the interactions and relevant fixture values too: the default canvas image may differ from the state shown in the prototype. Record which state the reference represents. Do not change or save main to obtain a reference.
4. Inspect the existing Flutter code, theme, assets and widget conventions. Check `component_mappings` with the repository root for the components the frame uses. Reuse an existing Flutter mapping only after checking its language, source, parameters and variants. A React or missing/stale mapping is not Dart code to paste. Search the codebase before creating an unmapped widget.

## Transfer resources and layout

- Export only design collections. Granin's colour collection is `Granin / Цвета`; use `variable.export` with `collections` and `format: "dart"`. Collections named `Прототип / …` and other demonstration state are not theme tokens. Read text styles separately: Dart variable export does not export font files or complete typography styles. Where shared styles or tokens are absent, derive named values from the actual target layers. Integrate values into the existing theme; do not create a second independently maintained palette.
- Reuse the accepted Phosphor icon name and weight through the project's icon mechanism. If unavailable, export the actual vector. Do not silently substitute an emoji or another icon family. Use `export_assets` for required vectors/images; inspect `truncated`, `skipped`, `source` and `adjustments`. Obtain and register the listed fonts and weights in Flutter with their licences. Bundle resources for offline use, rather than depending on MCP/localhost URLs at runtime.
- Optional `inspect.code` / `inspect.componentCode` with `language: "flutter"` can provide a starting point. Generated `Component()` names, placeholder image paths, fixed positions and sample values need adaptation. The exporter does not supply routing, persistence, business rules or accessible controls.
- Translate fill/hug, constraints and auto layout into Flutter layout using the available width. Use meaningful reusable widgets and named parameters for data, actions and states. Keep absolute positioning for genuinely overlaid elements; do not copy the whole phone as a fixed-size `Stack`. Draw charts from calculated data, not exported chart screenshots.
- Follow SPEC for system insets, scrolling, hit targets and semantics. Status and system navigation bars drawn in the mockup represent Android chrome, not app widgets. Keep the app's bottom navigation. Apply text scaling without clipping controls or losing access to graph intervals. Read `unsupported` and `missing` entries in context of the platform and report any relevant approximation.

If the repository has no Flutter application yet, create its structure only when the requested task authorizes that work. A request to prepare a handoff or inspect a design does not authorize scaffolding the app or adding dependencies.

## Keep component connections useful

As real widgets appear, mappings may be recorded in repository `figcraft.connect.json` using language `flutter`, actual component names and source paths. See [mapping examples](references/mcp.md#component-connections). Check for ambiguous design component names and unresolved properties; do not publish invented paths or create empty mappings as a prerequisite to coding.

`sync_mappings` with direction `import` and `codeConnect.set` modify the design. Follow the FigCraft review workflow in AGENTS for approval and saving: prefer a named native review branch; if branches are unavailable, use its reversible fallback. Reading a design and implementing its accepted appearance do not need a new design approval. Do not alter the accepted mockup to hide an implementation mismatch.

## Verify the result

1. Run the application on Android when the environment permits. Seed a test fixture matching the selected frame/state without shipping its example ambitions in the initial database. For date-dependent examples, control the date and locale through the test harness rather than changing the user's device settings. Compare the rendered layout, typography, icons and colours with the reference at the logical viewport stated in SPEC; also inspect a narrow screen and increased system text scale.
2. Capture the Android app viewport, account for device pixel ratio and the system areas on both images, then optionally call `compare_design` with that capture and the frame ID. It accepts a local image; a browser is not required for Android. Do not stretch mismatched screenshots to make them fit. Where Android chrome cannot be matched, compare an equivalent content frame or inspect the content separately and report the excluded areas. Read `capture.sameSize`, `truncated` and layer differences. Allow for renderer/font antialiasing differences rather than changing the design to chase a pixel score. Zero reported differences is not proof of pixel identity, correct behaviour or accessibility.
3. Exercise the relevant UX transitions and data changes, and run checks appropriate to the code changed. Visual comparison cannot validate plan arithmetic or persistence. An Android golden test is optional when it provides useful regression coverage; do not generate snapshots for every frame by default.
4. Report the implemented frame IDs/states, changed files, reused/new widgets and any material assumptions or deviations. State which visual/runtime checks actually ran. If the SDK, emulator, assets or MCP are unavailable, name the unverified part; do not label a static code review as a successful Android run. Continue independent work where possible.

## Sources

Workflow adapted for Granin from OpenAI's [Figma skill](https://github.com/openai/skills/blob/main/skills/.curated/figma/SKILL.md) and [implement-design skill](https://github.com/openai/skills/blob/main/skills/.curated/figma-implement-design/SKILL.md), and FigCraft's built-in `implement_design` MCP prompt. Check the installed server's tool schemas and `list_commands` when a signature differs from the [upstream MCP documentation](https://github.com/storytold/figcraft/blob/main/docs/mcp.md).
