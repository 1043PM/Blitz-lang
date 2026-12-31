<!-- EVIDENCE(readme-no-tooling): the editor support is a grammar and a language configuration, with no language server -->
# Blitz Language — editor support

<!-- UNVERIFIED -->

> This page has not been checked against the code yet.

Syntax highlighting for `.blz` files. Works in any VS Code-based editor:
VS Code, **Google Antigravity**, Cursor, Windsurf, VSCodium.

The grammar is a TextMate grammar (`syntaxes/blitz.tmLanguage.json`) driven by the
exact keyword set of the native compiler (`src/lexer.blz`). It colors:

- keywords (control flow, declarations, `machine`/`state`/`on`, logical `and`/`or`/`not`)
- contracts (`require` / `ensure` / `invariant`), effects (`performs sync`, `allocs`)
- annotations (`@derive`, `@doc`)
- strings (`"..."`, `'...'`) and **f-strings** with `{expr}` interpolation and `:spec` format specs
- numbers (decimal, `0x`, `0b`, `0o`, floats)
- primitive types (`i64`, `f64`, `bool`, `string`, …) and builtin containers (`Vec`, `HashMap`, `Pool`, `Channel`, `Result`, …)
- a type's members — union variants, machine states, enum members (`Shape.Circle`, `Door.Open`, `Color.Red`), function definitions/calls, operators (`?`, `??`, `?.`, `->`, `=>`, `..=`)

## Install

### Google Antigravity / VS Code / Cursor / Windsurf

Copy this folder into the editor's extensions directory and reload:

```sh
# Antigravity
cp -r editor/blitz-vscode ~/.antigravity/extensions/blitz-lang-0.1.0

# VS Code
cp -r editor/blitz-vscode ~/.vscode/extensions/blitz-lang-0.1.0
```

Then reload the window: Command Palette → **Developer: Reload Window**
(or just restart the editor).

### Verify

Open any `.blz` file. The language indicator in the status bar (bottom-right)
should read **Blitz**. If it shows *Plain Text*, click it and pick "Blitz", or
reload the window.
