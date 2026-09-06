# labeler

A designer for thermal label printers.

An Elm web UI served from a single Go binary. Labels are designed as movable
objects — text, shapes, barcodes, QR codes, images — and rendered server-side to
a 1-bit 203 dpi raster that is both the on-screen preview and the exact bitmap
sent to the printer. What you see is what prints, by construction.

The raster is the document. TSPL is one of the things it can be sent out as,
and the first one implemented; prototyped against an Xprinter XP-420B.

## Building

    make

Requires Go 1.25+, Elm 0.19.1, and `ver`, `revive`, `staticcheck` on PATH
(`make install-deps` covers the last three).

## Layout

    cmd/labelerd/        the server binary
    pkg/model/        label, object, media and printer types
    pkg/raster/       document -> 1-bit bitmap at 203 dpi
    pkg/tspl/         TSPL command emission
    pkg/store/        persistence; sqlitestore implementation
    pkg/api/          REST handlers
    pkg/printer/      transports to the physical printer
    pkg/web/          embedded frontend
    web/              Elm sources
    plan/             design notes, research and the implementation plan

Start with `plan/research.md` for how TSPL works and why this renders the way it
does, then `plan/plan.md` for what is built and in what order.
`plan/design/decisions.md` covers the interface: what the design handoff asked
for, what was followed, and what was not.
