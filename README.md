# many-xml-files-fixture

A scale-test fixture that fills a project with **many small-to-medium XML
files** (default: 50,000 files × 100 KiB each ≈ 5 GB on disk). Companion
fixture to [`large-xml-files-fixture`][large], used to reproduce memory
pressure in the GitHub Copilot IntelliJ plugin's bundled language server
(`copilot-language-server`) on large repositories.

This fixture targets the symptom described in
[microsoft/copilot-intellij-feedback#1637][issue1637].

[issue1637]: https://github.com/microsoft/copilot-intellij-feedback/issues/1637
[large]: https://github.com/ghc-jetbrains/large-xml-files-fixture

## Why "many files" and not "large files"

The IntelliJ plugin caps the number of files it sends to the language
server at **20,000** per workspace (see `WorkspaceFileWatcher.MAX_TOTAL_FILES_TO_SEND`
in the `copilot-intellij` source). This fixture intentionally generates
**50,000 files** — far above the cap — to demonstrate the cap behaviour:

| Knob | Value |
|---|---|
| Files on disk | 50,000 |
| Files actually sent to CLS | 20,000 (the rest are silently dropped) |
| Per file | 100 KiB |
| Total disk | ~5 GB |
| File type | `.xml` (a known language extension) |

So while this fixture is **bigger on disk** than the headline fixture, it
exerts **less memory pressure** on the language server — because the cap
takes effect early. Use this fixture as a control variable when you want
to demonstrate that the cap is doing its job, or to study where in the
batch streaming the cap is enforced.

For an actual repro of the memory blowup, use [`large-xml-files-fixture`][large].

## Quick start

```powershell
git clone https://github.com/ghc-jetbrains/many-xml-files-fixture.git
cd many-xml-files-fixture
.\generate.ps1
```

That writes `src/xml/g0/doc-0.xml` ... `src/xml/g249/doc-49999.xml` plus a
root `pom.xml` so IntelliJ recognises the directory as a Maven project.
Generation takes ~25-35 minutes on a fast SSD.

Then in IntelliJ IDEA: `File → Open…` → select this directory.

## How to vary the shape

```powershell
# Default: 50,000 files × 100 KiB each
.\generate.ps1

# 10x file count, smaller files (still capped at 20k by the plugin)
.\generate.ps1 -Files 100000 -FileSizeKB 10 -Force

# Just past the cap (~2 GB)
.\generate.ps1 -Files 25000 -FileSizeKB 80 -Force

# Tiny smoke test (~50 MB)
.\generate.ps1 -Files 5000 -FileSizeKB 10 -Force
```

See `.\generate.ps1 -?` for all parameters.

The script never overwrites `README.md`, `LICENSE`, or `generate.ps1`
itself, even with `-Force`.

## What to look for during a repro run

In `%LOCALAPPDATA%\JetBrains\IntelliJIdea<version>\log\idea.log` you
should see:

```
WorkspaceFileWatcher - Watching 20000 (limited from 50000) files in workspace: ...
[Tfidf Search] Preparing files for indexing { totalFiles: 20000, filesToIndex: 20000, maxFileCount: 25000 }
[Embeddings Search] skipping automatic indexing due to too many files. Found 20000 files. Max: 750
```

The `limited from 50000` is the cap in action. CLS RSS should stay roughly
the same as for a 20k-file workspace of the same per-file size — confirming
that the on-disk file count above the cap has no effect on CLS memory.

## License

[MIT](./LICENSE).
