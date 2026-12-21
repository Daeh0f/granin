# FigCraft MCP calls for Granin

Read this when connecting, looking up a call, exporting resources or maintaining component connections. Examples below show MCP tool names and arguments; use the corresponding `mcp__figcraft__…` tool when exposed by the agent client. Replace example IDs with IDs read from the intended document. Use absolute paths within the server's automation roots; its working directory may differ from the repository.

## Session and main document

Start with `run_command {"command":"doc.list"}`. Identify the main document of this repository's `ui.figcraft`, rather than a review branch or another file. `inspect_document` at shallow depth lists the pages and top-level frames; `get_node` reads a particular subtree. Pass the main `document` ID or path on subsequent calls so user tab switches do not redirect them. Inspect `open_file` results for unsaved/stale state before relying on the on-disk copy; do not discard unsaved user work by forcing a reload.

If the attached MCP channel is unavailable or reports a control-token/configuration error, do not repeatedly retry it or change the user's configuration. For reading the **saved** main design, a supported headless MCP session is sufficient:

```sh
/absolute/path/to/figcraft-cli mcp --headless \
  --automation-read-root /absolute/path/to/granin \
  --automation-write-root /absolute/path/to/scratch
```

The scratch directory must exist. Find the installed CLI rather than depending on a previous agent's temporary scripts. On this Linux setup it has been installed at `~/.local/share/flatpak/app/ai.storyteller.figcraft/current/active/files/bin/figcraft-cli`; verify it still exists. Do not write to the design during a read-only handoff. Headless sees saved data, not unsaved changes in the app; disclose that distinction if it affects the requested state. Do not read or rewrite ZIP internals as a substitute for MCP.

The CLI serves newline-delimited JSON-RPC on stdin/stdout. Initialize the session, discover the schemas, then call tools. A client reading responses should match request IDs, handle notifications and tool `isError` responses, and avoid logging image base64 as text.

```json
{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05","capabilities":{},"clientInfo":{"name":"granin-ui","version":"1"}}}
{"jsonrpc":"2.0","method":"notifications/initialized"}
{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}
{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"open_file","arguments":{"path":"/absolute/path/to/granin/ui.figcraft"}}}
```

Consume both `structuredContent` and text/image content as appropriate. For rendering a reference, `screenshot` returns an image block; view it directly or decode it to a scratch file and inspect the image. `export` with `format: "png"` and an absolute `path` can also save a frame reference through MCP.

If the MCP server cannot write to scratch, save the image content returned by `screenshot` through the agent's own permitted filesystem access. For a raw `tools/call` result named `result`:

```python
import base64
from pathlib import Path

block = next(item for item in result["content"] if item["type"] == "image")
assert block["mimeType"] == "image/png"
Path("/absolute/path/to/scratch/reference.png").write_bytes(base64.b64decode(block["data"]))
```

## Targeted reads and resource export

Tool arguments, after identifying the document and frame:

```json
{"name":"design_context","arguments":{"document":2,"ids":[45],"depth":5,"maxNodes":150}}
{"name":"screenshot","arguments":{"document":2,"ids":[45],"scale":1,"maxSize":1600}}
{"name":"component_mappings","arguments":{"document":2,"ids":[45],"root":"/absolute/path/to/granin"}}
{"name":"run_command","arguments":{"document":2,"command":"annotation.list","params":{"ids":[45,37]}}}
{"name":"run_command","arguments":{"document":2,"command":"variable.export","params":{"collections":["Granin / Цвета"],"format":"dart"}}}
{"name":"run_command","arguments":{"document":2,"command":"style.list","params":{"type":"text"}}}
{"name":"export_assets","arguments":{"document":2,"ids":[45],"dryRun":true}}
{"name":"export_assets","arguments":{"document":2,"ids":[37],"dir":"/absolute/path/to/scratch/assets"}}
{"name":"run_command","arguments":{"document":2,"command":"inspect.componentCode","params":{"id":37,"language":"flutter"}}}
```

The IDs are examples from the accepted ambitions page at the time this skill was authored, not a stable screen registry. `annotation.list` on the page returns descendant annotations too; keep those belonging to the target tree. `design_context` is often truncated at small depths: fetch the missing parts instead of inferring their appearance. Read relevant instances and overrides, not just their main components.

Dart variable export returns constants per selected collection/mode. It does not construct `ThemeData` or export complete text styles. Original fonts are not embedded in `ui.figcraft`. `export_assets` returns actual filenames; generated code may refer to other filenames, so reconcile and register them in `pubspec.yaml`. Honour vector/image transforms only once; check whether the exported resource already includes the effect. Do not export the entire screen as the UI implementation.

Asset export excludes hidden layers: `assets: []` together with `skipped: []` does not prove that a hidden variant contains no vectors. Inspect its subtree and annotations, and use the specified icon library or obtain a visible reference in a scratch copy through MCP. Preserve the accepted main design.

## Component connections

Check installed parameters with `list_commands` filtered to `codeConnect` before writing. A repository mapping entry has this shape:

```json
{
  "version": 1,
  "links": [
    {
      "component": "Амбиции / Строка амбиции",
      "language": "flutter",
      "importPath": "package:granin/ui/project_row.dart",
      "name": "ProjectRow",
      "template": "ProjectRow(title: {Название}, minutesLabel: {Время})",
      "source": "lib/ui/project_row.dart"
    }
  ]
}
```

This is a schema example, not existing code or a prescribed directory/package name. Verify the actual widget signature, package name and source before adding an entry; map all required parameters. Design property names inside `{…}` must exist on that component. Use `values` for variant translations when needed. Imports match design components by name, so verify uniqueness first and inspect warnings afterwards.

Apply repository mappings with `sync_mappings {"direction":"import","path":"/absolute/path/to/granin/figcraft.connect.json"}` under the review/save workflow in AGENTS: prefer a named native review branch and use its reversible fallback if branches are unavailable. Inspect the resulting Flutter snippets and source files with `component_mappings`. Alternatively set a connection with `codeConnect.set` and export it with `codeConnect.export`. These operations affect design metadata and follow the same review/save rules as other design edits. Do not create mappings before their target widgets exist.

## Android image comparison

After matching the app and frame's state and logical viewport, make an Android capture and account for the screenshot's system regions. A capture of 1179 × 2556 physical pixels for a 393 × 852 logical frame has density 3. Use Flutter's actual device pixel ratio and check both dimensions rather than assuming this example applies.

```json
{"name":"compare_design","arguments":{"document":2,"id":45,"image":"/absolute/path/to/scratch/android-content.png","density":3}}
```

The comparison only covers the captured area. Scrolled content and other states require their own inspection. Check `capture.sameSize`, `truncated` and layer differences before making claims; `changedPercent` is diagnostic, not an acceptance threshold. Keep transient captures in scratch unless the task calls for committed visual fixtures. A design render compared to itself tests the comparison tool, not the Flutter application.
