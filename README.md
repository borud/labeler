# labeler

A designer for thermal label printers.

An Elm web UI served from a single Go binary. Labels are designed as movable
objects — text, shapes, barcodes, QR codes, images — and rendered server-side to
a 1-bit 203 dpi raster that is both the on-screen preview and the exact bitmap
sent to the printer. What you see is what prints, by construction.

The raster is the document. TSPL is one of the things it can be sent out as,
and the first one implemented; prototyped against an Xprinter XP-420B.

## Building

```sh
make
```

Requires Go 1.25+, Elm 0.19.1 and elm-test, plus `revive` and `staticcheck`
on PATH (`make install-deps` installs the Go tools).

## Packaging

```sh
make package
```

Builds a `.deb` per architecture (amd64, arm64, armhf) into `dist/` using
`nfpm`. The package installs `labelerd` as a systemd service listening on port
80, with its database in `/var/lib/labeler`. Settings live in
`/etc/default/labeler`.

## Layout

```text
cmd/labelerd/     the server binary
pkg/model/        label, object, media and printer types
pkg/raster/       document -> 1-bit bitmap at 203 dpi
pkg/store/        persistence; sqlitestore implementation
pkg/api/          REST handlers
pkg/printer/      transports to the physical printer
pkg/cli/          command line interface
pkg/web/          embedded frontend
web/              Elm sources
deb/, etc/, systemd/  Debian packaging
```

## License

Apache License 2.0; see [LICENSE](LICENSE). The bundled fonts in
`pkg/raster/fonts/` are under their own licenses, included alongside them.
