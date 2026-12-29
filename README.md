# Print view

An [Omarchy](https://omarchy.org) bar widget for your 3D printer. The bar shows the progress, and a
click opens the print in 3D, spinning in the popup card. The part already printed is drawn solid in
your theme's accent colour, and the rest is drawn faintly above it.

- **Klipper (Moonraker):** the card draws the real toolpaths (the outer walls) from the G-code, up to
  the exact byte the printer has reached.
- **Creality K1 family on stock firmware:** through [spool](https://github.com/ronniepersson/spool),
  the card shows the model filled up to the current layer, or the printer's live camera: switch with
  the buttons above the picture.

It also shows the layer, the time left, the nozzle and bed temperatures, and errors. It follows the
theme and language, and stops the spinning when animations are off.

## Install

```sh
git clone https://github.com/ronniepersson/omarchy-print-view ~/.config/omarchy/plugins/ronnie.print-view
omarchy bar put ronnie.print-view --section right
```

Nothing else to install: the 3D view is drawn on a plain canvas, without Qt Quick 3D.

## Set up

Add the settings to the widget's entry in `~/.config/omarchy/shell.json`:

```json
{ "id": "ronnie.print-view", "moonrakerUrl": "http://voron.local" }
```

| Setting | |
|---|---|
| `moonrakerUrl` | Moonraker's address, e.g. `http://voron.local` or `http://192.168.1.60:7125` |
| `moonrakerApiKey` | If your Moonraker requires an API key |
| `view` | `camera` to open the card on the camera instead of the 3D view (spool only) |
| `spoolPath` | Where `spool` is installed, when not `~/.local/bin/spool` |

Without `moonrakerUrl`, the widget uses spool if it is installed. With neither, it does nothing in
the background, and the card tells you how to set it up.

## What it fetches

- **Moonraker:** the printer's status, every minute while idle, every 20 s while printing, and every
  5 s while the card is open. Each new job's metadata and G-code are fetched once. Files over 64 MB
  are not drawn.
- **spool:** the same intervals. spool talks to the printer on your local network. The camera streams
  only while the card is open and shows it.

G-code is parsed in a worker thread. The card is drawn at 15 frames a second while it is open (about 6 ms a
frame for a toolpath on an M3), and not at all while it is closed. Everything taken from the network is validated and size-limited,
and shown as plain text.

## Try it without a printer

```sh
tools/mock-moonraker.py some.gcode 300   # one print looping every 5 minutes on 127.0.0.1:7125
```

Then set `"moonrakerUrl": "http://127.0.0.1:7125"`.

## Develop

```sh
node tests/test.js                       # parsing, status mapping, mesh splitting
omarchy plugin validate .
omarchy agent look plugin . --set moonrakerUrl=http://127.0.0.1:7125
```

## License

MIT
