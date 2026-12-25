# Third-party notices — Littleroot extraction tooling

This file covers **tooling code and format research** only. The extracted
Littleroot map and game art are not open-source software and are not
relicensed by any notice below. See `docs/assets-littleroot.md` for the
provenance and distribution-risk note.

## cuebitt/hypercutter — selected under MIT OR Apache-2.0

- Repository: <https://github.com/cuebitt/hypercutter>
- Pinned commit: `e8c4e137950ae0a071634472af3d97c743cf1b1a`
- Upstream Rust crate is dual-licensed `MIT OR Apache-2.0`; the local Python
  tool uses the **MIT** option.
- Local use: the Emerald symbol constants for the map-layout table and the
  General/Petalburg tileset headers, plus the small set of ROM format rules
  needed to decode LZ10 tiles, 4bpp pixels, flips, and palette indices. The
  tool is an independent Python port/implementation for this project; no
  upstream binary or Rust crate is bundled.

Required MIT notice (upstream `LICENSE`, Copyright © 2026 Cuebitt):

> Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the “Software”), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions:
>
> The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.
>
> THE SOFTWARE IS PROVIDED “AS IS”, WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.

## eonlynx/poryeasy — MIT, golden-reference validation only

- Repository: <https://github.com/eonlynx/poryeasy>
- Pinned commit: `21f57e120a81b2bdc301a7f059c2d9763c3e0b9a`
- Upstream `LICENSE`: MIT License, Copyright (c) 2026 eonlynx.
- Local use: run in a temporary directory as an independent renderer to
  compare the generated map against a decomp-tree export. No poryeasy source
  or exported files are copied into the deliverable, and it is not a runtime
  dependency. The notice is retained as attribution for that validation.

## huderlem/porymap — LGPL-3.0, read-only semantics survey

- Repository: <https://github.com/huderlem/porymap>
- Pinned commit: `26b919d7ff4b54152de010abd5bf344af2ebe116`
- No porymap source is copied or linked into the deliverable; it was read only
  to confirm tile-ID/palette-bank and out-of-range-reference semantics.

## pret/pokeemerald — research reference only

- Repository: <https://github.com/pret/pokeemerald>
- Pinned commit: `d2e25d26edb99e4341377c8c42af1c41e452a635`
- No decomp source or graphics are copied into the deliverable. The pinned
  tree was used in a temporary directory to cross-check the ROM metadata and
  to render the independent poryeasy golden preview. The extractor never reads
  that tree and is not built from it.
