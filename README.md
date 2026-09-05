# tspl

A label designer for TSPL/TSPL2 thermal label printers.

An Elm web UI served from a single Go binary. Labels are designed as movable
objects — text, shapes, barcodes, QR codes, images — and rendered server-side to
a 1-bit 203 dpi raster that is both the on-screen preview and the exact bitmap
sent to the printer. What you see is what prints, by construction.

Prototyped against an Xprinter XP-420B over TSPL2.

## Building

    make

Requires Go 1.25+, Elm 0.19.1, and `ver`, `revive`, `staticcheck` on PATH
(`make install-deps` covers the last three).

## Layout

    cmd/tspld/        the server binary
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
