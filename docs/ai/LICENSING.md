# Licensing

[Apache License 2.0 with the LLVM Exception](../../LICENSE) — SPDX:
`Apache-2.0 WITH LLVM-exception`.<!-- CLAIM(lic-apache) --> Use it, fork it, and sell what you build with
it.<!-- CLAIM(lic-grant) -->

**What this means for a binary you ship:** Blitz's runtime
([`lib/preamble.h`](../../lib/preamble.h)) is header-only, so it is compiled *into*
every program Blitz produces.<!-- CLAIM(lic-header) --> The LLVM Exception exists for exactly that: it
waives Apache §§4(a), 4(b) and 4(d) for the portions of Blitz embedded in object
code; and where you combine that code with GPLv2 software and a court finds that a
section of the license conflicts with the GPLv2, you may deem that section waived,
whole and for the combined software only.<!-- CLAIM(lic-exception) --> **Your binaries carry no attribution, notice, or license
obligation to Blitz.**<!-- CLAIM(lic-binaries) --> This is the same instrument LLVM uses, for the same
reason.<!-- CLAIM(lic-llvm) ref=https://llvm.org/LICENSE.txt -->
One part of the runtime,
[`lib/preamble_crypto_ed25519.h`](../../lib/preamble_crypto_ed25519.h), derives from
TweetNaCl and ref10, which their authors released into the public domain and on
which they impose no conditions ([NOTICE](../../NOTICE)).<!-- CLAIM(lic-crypto) -->

**What this means for the C that Blitz writes:** the C generated from your program is
yours to use, change and distribute, as source or compiled, under terms of your
choice, with the parts of the standard library that are in it.<!-- CLAIM(lic-generated) -->
A second exception in [LICENSE](../../LICENSE) says so, because the LLVM one speaks
of object code.<!-- CLAIM(lic-generated-why) --> It does not cover Blitz's own
files: that C includes headers of `lib/`, `preamble.h` first, and if you pass them on
too, they stay under Blitz's licence, as does the C of the Blitz compiler itself.<!-- CLAIM(lic-generated-not) -->
A package that your program uses keeps its own licence, in the C as well.<!-- INTENT -->

**Attribution is a convention here, not a term:** `blz` writes one static
comment line at the top of the C it generates.<!-- CLAIM(lic-line) --> A
"Made with Blitz" mention is appreciated and never required — strip the line if
you like; nothing in the license asks for it back.<!-- CLAIM(lic-optional) -->

## Made with Blitz (optional)

If Blitz was useful, a mention is welcome.<!-- OPINION --> This is an invitation, not a term —
the licence asks nothing of your binaries and this section does not change that.<!-- CLAIM(lic-invitation) -->

[![made with Blitz](../assets/made-with-blitz.svg)](https://github.com/1043PM/Blitz-lang)

```markdown
[![made with Blitz](https://raw.githubusercontent.com/1043PM/Blitz-lang/master/docs/assets/made-with-blitz.svg)](https://github.com/1043PM/Blitz-lang)
```
