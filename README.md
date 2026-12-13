# Konami System GX core for MiSTer

A MiSTer FPGA core for Konami's [System GX](https://en.wikipedia.org/wiki/Konami_System_GX)
arcade hardware (MAME's `konami/konamigx.cpp`), built with Quartus Prime 17.0.2 Lite for the
DE10-nano.

## Contents

- [History](#history)
- [Status](#status)
- [Games](#games)
  - [Type 1 board](#type-1-board)
  - [Type 2 board](#type-2-board)
  - [Type 3 and Type 4 boards](#type-3-and-type-4-boards)
  - [Out of scope](#out-of-scope)
- [Hardware](#hardware)
  - [Video timing](#video-timing)
  - [Keyboard](#keyboard)
  - [Save states](#save-states)
  - [High scores](#high-scores)
  - [Cheats](#cheats)
  - [CRT Adjust](#crt-adjust)
  - [Resource usage](#resource-usage)
  - [Floorplan](#floorplan)
- [Screenshots](#screenshots)
- [Installation](#installation)
- [AI Attestation](#ai-attestation)
- [Verification](#verification)
- [Acknowledgements](#acknowledgements)
- [Layout](#layout)
- [License](#license)

## History

* **Arcade-KonamiGX_20261212**, **Arcade-KonamiGXT1_20261212**, **Arcade-KonamiGXT34_20261212**
  * MiSTer framework (`sys/`) updated to the current template: `hps_io`'s analog triggers and
    optional force feedback, the triple-buffered `arcade_video` fix, registered analog audio pins
  * No core changes

* **Arcade-KonamiGXT1_20261128**
  * The K053936 ROM readback at `0xf00000` (MAME's `type1_roz_r1`), which Open Golf reads in play
  * Demoted Open Golf Championship and Golfing Greats 2 to `releases/_Unsupported` due to graphic issues which, whilst not unplayable, are not likely to be addressed soon:
    * Some sprites are offset
    * The water effect graphic and sounds are used when on the green
    * General scenery glitches

* **Arcade-KonamiGX_20261110**
  * Fix: ESC and video rendering for Salamander 2 finally closing ([#9](https://github.com/ppriest/Arcade-KonamiGX_MiSTer/issues/9))
  * Fix: Remove rom patch from Tokimeki
  * Fix: Suggestion to review 054539 soundchip emulation versus Furrtek notes. Should be improved audio and close ([#4](https://github.com/ppriest/Arcade-KonamiGX_MiSTer/issues/4)
  * All thanks to @niknakniknak

* **Arcade-KonamiGXT34_20261030**
  * Fix: CRT Adjust no longer breaks the left of the picture in the Type 3/4 games
    ([#10](https://github.com/ppriest/Arcade-KonamiGX_MiSTer/issues/10)): their 768-pixel line at
    12 MHz overran CRT Adjust's 512-pixel line buffer

* **Arcade-KonamiGX_20261028**
  * Fix: the games with the ESC chip (Konami 056734) update their sprites every frame, not every
    other frame: the sprite list is double-buffered and objscan (`d56000` bit 6) picks the half
    shown ([docs/MAME_KLUDGES.md](docs/MAME_KLUDGES.md))
  * The sprite copy waits for the ESC chip to finish the list when the game starts it late in the
    frame

* **Arcade-KonamiGX_20261013** / **Arcade-KonamiGXT1_20261013**
  * Golf promoted to working: Konami's Open Golf Championship and Golfing Greats 2
    * The lakes and their reflections show: a column's fill stops at its own ground row
  * Fix: Racin' Force: the sound board passes its power-on test on the first boot (32-bit divides
    take the time MAME gives them)
  * Fix: Sexy Parodius: intro sprites 16 pixels right
  * Fix: Salamander 2: the first stage's enemies are solid, and the large one goes behind the near
    clouds
  * Fix: Dragoon Might: the logo and TIME box are solid in the snow stage; the stages' highlight
    sprites (the castle's halo, the cage's spotlights) are drawn, where MAME hides them
    ([docs/MAME_KLUDGES.md](docs/MAME_KLUDGES.md))
  * Vblank interrupts re-arm only once the K053252 has acknowledged the last, as in
    mamedev/mame#16401

* **Arcade-KonamiGXT1_20261011** (new RBF)
  * **Beta**
  * The Type 1 board: Racin' Force (ver EAC, UAB), with its road and terrain (the 056540
    "PSAC4" and the K053936)
  * Needs the 64 MB SDRAM module
  * Open Golf Championship and Golfing Greats 2 in `releases/_Unsupported`: they load, but their
    terrain does not draw in time

* **Arcade-KonamiGXT34_20261011**
  * Analog output (CRT): Fix CRT output for a single display - before it was outputting both displays on alternate frames and the DIP had no effect.
    * New OSD option *Screen (CRT)*: First (default), Second, or Alternate (in theory could be split to support two displays)
    * HDMI behaves as before and ignores the DIP and has way more options...

* **Arcade-KonamiGX_20261010** / **Arcade-KonamiGXT34_20261010** (new RBF)
  * **Beta**
  * The Type 3 and Type 4 twin-monitor boards: Soccer Superstars, Run and Gun 2 / Slam Dunk 2,
    Versus Net Soccer, Rushing Heroes ([docs/TYPE34.md](docs/TYPE34.md))
  * Four players
  * OSD *Screen (HDMI)*: first monitor, second, both side by side, or both stacked on their side
    (*Stacked CCW*, *Stacked CW*) for a panel turned 90 degrees
  * Rushing Heroes needs the 128 MB SDRAM module
  * Salamander 2 sprite properties are fixed from a rebuild

* **Arcade-KonamiGX_20261005**
  * The ESC protection chip (Konami 056734) runs the games' own protection programs [docs/ESC.md](docs/ESC.md)
    * Sexy Parodius: the snow, rain, starfield and particle effects are drawn
  * Save states include the ESC chip. States saved by earlier releases do not load
  * OSD *Audio mix*: Stereo (default), 25%, 50% or Mono
  * CRT Adjust: V-Size removed (its RAM was needed for the ESC chip)

* **Arcade-KonamiGX_20261004**
  * OSD *Invert P1/P2*
  * Cheats: Added cheats, converted from Pugsy's MAME cheats, in every set. Note that MiSTer isn't as flexible, and so you may find issues (e.g. only enable them when in-game as I found it disabled some inputs in menus...)
  * High scores
  * Keyboard: MAME's default keys alongside the pads
  * Fix: Can save states when paused
  * Fix: EPROM saving in Dragoon Might's Gokujou Parodius's
  * Fix: Twin Bee: the bomb target marker is a circle again (mirrored sprites)
  * Fix: Fantastic Journey / Gokujou Parodius: flame fade
  * Fix: Fantastic Journey / Gokujou Parodius:* Sprite blend* (Effect bits) shows the dancer stage's background gradient

* **Arcade-KonamiGX_20261002**
  * Save states: four slots
    * States can be converted to and from MAME 0.289 for the same set (`scripts/gxss.py`)
  * Faster sprite list generation (ESC): Daisu-Kiss's title screen no longer runs at half speed
  * Sound DSP writes no longer stall it (for the reported audio droop; not yet confirmed)

* **Arcade-KonamiGX_20260928**
  * Sprites now keep up on busy lines due to various optimisations: Fixes Crazy Cross intro, Dragoon, Salamnder 2 later levels
  * EEPROM support
  * CRT Adjust

* **Arcade-KonamiGX_20260927**
  * **Beta**
  * Sprites still run out of line time on Dragoon Might's and Winning Spike's busiest lines
  * EEPROM is not saved.

## Status

**Status**: All listed games run and are playable with sound. The zoomed sprite rendering is arguably more accurate than MAME, using a single accumulator for pixels when crossing multiple tiles in a sprite, versus MAME's whole pixel granularity. Also, the 056734 (ESC) protection chip runs the games' own programs, where MAME substitutes C written per game ([docs/ESC.md](docs/ESC.md)).
Graphically, MAME has seen some great improvements in the past couple of weeks (targeted for MAME 0.290) thanks to R.Belmont, and that's reflected here too.

Known issues:
* **Dragoon Might's and Gokujou Parodius's power-on memory check can fail 4F and 4H**, the sound
  DSP's RAM: the sound CPU stops waiting for the DSP's RAM test before it finishes. Resetting the
  core from the OSD passes it.
* Sounds effects and parts of the music are too loud. Still working on it...

`docs/MAME_KLUDGES.md` lists what is taken from MAME as behaviour and what is known not to be right.
`docs/ROADMAP.md` is the plan and its progress; `docs/LESSONS_LEARNED.md` is what it cost.


## Games

Initial goal is the Type 2 boards of `konamigx.cpp`

### Type 1 board

Its own bitstream, `KonamiGXT1`, released as `Arcade-KonamiGXT1_<date>.rbf` (docs/TYPE1.md).

| Name | Year | SDRAM | Notes |
|-|-|-|-|
| Racin' Force | 1994 | 64 MB | Plays on the board; steering and gas through the ADC0834 |
| Konami's Open Golf Championship / Golfing Greats 2 | 1994 | 64 MB | **Unsupported** (`releases/_Unsupported`): loads and plays, but too broken to count as working: sprites offset, the wrong graphic when the ball is hit, water sounds continuously (`MACHINE_NOT_WORKING` in MAME). Open Golf: four players, coins 3 and 4 on P3 and P4. Golfing Greats 2: each player's swing on their own left stick pushed up, or Swing (button 4) at full |

The road and terrain are MAME's renderer (`type1_draw_terrain`, which MAME calls an
approximation), drawn into a DDR3 frame store over the frame after the game sets it up and shown
the frame after that: one frame later than MAME (docs/MAME_KLUDGES.md). This bitstream has no HDMI
rotation (its DDR3 port is the frame store's; no Type 1 set is vertical), and no link play (the
056230 LAN is RAM only, as in MAME).

Known issues:
* On alternate rows of golf's fairway the colours differ from MAME's.

### Type 2 board

Every Type 2 set in `konamigx.cpp` except the bootleg.

| Name | Year | Tiles | Sprites | Notes |
|-|-|-|-|-|
| Daisu-Kiss | 1996 | 5bpp | 5bpp | ESC (056734) |
| Crazy Cross / Taisen Puzzle-dama | 1994 | 5bpp | 5bpp | |
| Fantastic Journey / Gokujou Parodius | 1994 | 5bpp | 5bpp | Fantastic Journey's DMA at 0xdb0000 |
| Twin Bee Yahhoo! / Magical Twin Bee | 1995 | 5bpp | 5bpp | ESC (056734) |
| Sexy Parodius | 1996 | 5bpp | 5bpp | ESC (056734), with its weather effects; `UNEMULATED_PROTECTION` in MAME |
| Taisen Tokkae-dama | 1996 | 6bpp | 5bpp | |
| Tokimeki Memorial Taisen Puzzle-dama | 1995 | 6bpp | 5bpp | ESC (056734); runs without MAME's ROM patch |
| Dragoon Might | 1995 | 5bpp | 4bpp | 16 MB of sprites; six buttons; sprites can run out of line time |
| Winning Spike | 1997 | 8bpp | 8bpp | Type 4 Xilinx protection |
| Salamander 2 | 1996 | 6bpp | 6bpp | ESC (056734) |
| Lethal Enforcers II | 1994 | 8bpp | 8bpp | Light guns: stick, d-pad or mouse, button 2 reloads, crosshair option; UAA and JAA flip their own screen |

### Type 3 and Type 4 boards

Its own bitstream, `KonamiGXT34`, for the twin-monitor boards (docs/TYPE34.md).

| Name | Year | Board | SDRAM | Notes |
|-|-|-|-|-|
| Soccer Superstars | 1994 | Type 3 | 64 MB | 576 wide (12 MHz dots) |
| Run and Gun 2 / Slam Dunk 2 | 1996 | Type 4 | 64 MB | |
| Versus Net Soccer | 1996 | Type 4 | 64 MB | 576 wide |
| Rushing Heroes | 1996 | Type 4 | 128 MB | 82 MB: needs the 128 MB module |

The board draws the two monitors on alternate frames. On HDMI the OSD's *Screen (HDMI)* shows the
first monitor, the second, both side by side, or both turned 90 degrees and stacked for a panel
on its side (*Stacked CCW* for a panel turned clockwise, *Stacked CW* the other way). On the analog
output *Screen (CRT)* holds the first or second monitor's picture, as the cabinet's demux board did,
or passes the alternating frames as the board sends them (*Alternate*: one CRT flickers between
the two); it defaults to the first. With the game's DIP *Number of Screens* at 1 the analog output
holds the first monitor; HDMI follows *Screen (HDMI)* whatever the DIP says.

Graphics are as good, and as wrong, as MAME 0.289's, which marks every one of these sets
`MACHINE_IMPERFECT_GRAPHICS` (Versus Net Soccer also `MACHINE_IMPERFECT_SOUND`). The core follows
MAME on purpose (docs/MAME_KLUDGES.md), including:
* Soccer Superstars' team select: the background behind the flags is a garbled tilemap falling
  away from the camera, in MAME too;
* the Type 4 K053936 layer (court, field, pitch): drawn one row low, with every shadow fixed at a
  -80 darkening and the layer shown whatever the mixer's enable says, all MAME's
  `rushingheroes_hack`.

One place the core does not follow MAME: in Rushing Heroes and Versus Net Soccer the K053936's
map wraps, so the stadium crowd runs round the field. MAME draws it once and says in its source
that its wraparound is broken for these two games' crowds.

Known issues:
* **Rushing Heroes' busy scenes overrun the line time**: sprites and the K053936 layer share the
  SDRAM, and on crowded lines some are drawn late (the probe build counts them).
* **Soccer Superstars can fail 4F/4H on the first boot after loading**, the sound board's RAM
  check; resetting passes it.
* No hiscore, light guns or cheats in this bitstream (no set of it has the first two; the space
  went to the K053936).

### Out of scope

| MAME description | Why |
|-|-|
| Sexy Parodius (bootleg) | Two OKI6295s for sound, `MACHINE_NOT_WORKING` |

## Hardware

| Chip | Function | Status |
|-|-|-|
| 68EC020 @ 24 MHz | Main CPU | TG68K.C, on its own 24 MHz clock; a 16 KB ROM cache in front of the SDRAM |
| K053252 | CRTC, interrupts | jotego's, verified against MAME's timing |
| K054156 / K056832 | Four tilemap layers, 16 pages of VRAM | Written here (5, 6 and 8bpp), pixel-exact against MAME on captured frames |
| K053246 / K055673 | 256 sprites, zoom, shadows, 4 to 8bpp | jotego's K053246 with GX changes and a keyed line buffer; pixel-exact against MAME |
| K055555 | Priority mixer | Written here from MAME's `konamigx_mixer`, pixel-exact against MAME |
| K054338 | Alpha blending, shadows, background | Written here with the mixer |
| 056734 (ESC) | Protection microcontroller | Written here: runs the kernel and the game's program from the ROM, decrypted with each chip's key ([docs/ESC.md](docs/ESC.md)). Winning Spike's Type 4 protection and Fantastic Journey's DMA as MAME |
| 93C46 | Serial EEPROM | Written here from MAME's `eepromser`; loaded with the set's default image from the `.mra`; not yet saved to the `.nvm` file |
| K056800 | Sound mailbox | Written here from MAME's `k056800.cpp` |
| 68000 @ 8 MHz | Sound CPU | fx68k, cycle-accurate, running the game's sound program |
| K054539 ×2 | PCM, 8 channels each | Written here from MAME's `k054539.cpp`: 8-bit, 16-bit and DPCM samples, reverb in the chip's RAM |
| TMS57002 | Effects DSP | Written here against MAME's `tms57002.cpp`; its 256 KB of RAM in SDRAM |

### Video timing

The dot clock is 6 MHz (`wrport2 & 3` = 0 on every set so far), 384 dots per line and 264 lines
per frame, from the K053252's own registers:

* 6,000,000 / 384 = **15,625 Hz** line rate
* 15,625 / 264 = **59.19 Hz** frame rate

288 × 224 visible. MAME's `konamigx()` declares `set_raw(8000000, 512, ...)`, 60 Hz; the values
above are what the game programs into the CRTC.

### Keyboard

MAME's default keys, alongside the pads:

| | Player 1 | Player 2 |
|---|---|---|
| Move | arrows | R F D G |
| Buttons 1-6 | Left Ctrl, Left Alt, Space, Left Shift, Z, X | A, S, Q, W, E |
| Start | 1 | 2 |
| Coin | 5 | 6 |

F2 is the service (test) switch, 9 and 0 the service coins, P pause.

The OSD's *Invert P1/P2* (Type 2 boards only) swaps the two players' controls: pads, keys and sticks.

The OSD's *Audio mix* blends the two channels for a mono setup: Stereo (the default), 25%, 50%
or Mono.

### Save states

From Arcade-KonamiGX_20261002. Saving and restoring has been tried on the board with Daisu-Kiss. The OSD's *Save state slot*,
*Save state* and *Restore state* use four slots, which MiSTer keeps as files on the SD card. The
picture holds for about three frames while a state is written or read; the game itself does not
see a save.

From Arcade-KonamiGX_20261005 a state includes the ESC chip, and states from earlier releases do
not load.

States convert to and from MAME 0.289's (`.sta`, for the same set), so a moment can be taken in
MAME and looked at on the core, or the other way: `python scripts/gxss.py from-mame` and
`to-mame`. What MAME does not keep (the K053252's registers, the K054539 voices' fractions,
some timers' phases) starts afresh; MAME keeps no ESC state, so a converted state gets the chip
as the game leaves it after start-up. [docs/SAVESTATES.md](docs/SAVESTATES.md) has the design and
what has been checked.

### High scores

From Arcade-KonamiGX_20261004. The sets MAME's `hiscore.dat` covers -- Gokujou Parodius, Fantastic Journey,
Sexy Parodius, Twin Bee Yahhoo!, Dragoon Might (ver JAA), Salamander 2 (ver JAA) and Lethal
Enforcers II (ver EAA, UAA) -- keep their high-score tables (`hiscore.v`, from the MiSTer hiscore
project). The table is read from work RAM when the OSD opens and saved, with *Autosave Hiscores*
on, in the same `.nvm` file as the EEPROM, after it; it is written back once the game has set up
its own table after power-on.

### Cheats

From Arcade-KonamiGX_20261004. The OSD's *Cheats* lists the set's cheats from its `.mra`, converted from
[Pugsy's MAME cheats](https://www.mamecheat.co.uk/) (cheat0279) by `scripts/mame_cheats.py`;
every set has some. A cheat does not
write memory: the value is replaced as the main CPU reads it (wickerwaka's engine, from the
Irem M92 core), so switching it off leaves no trace. Up to 16 codes at once. MAME cheats that
need conditions or arithmetic are not converted. A cheat MAME applies once (the "... Now!"
cheats) is held while it is on here; turn it off once it has done its job. Cheats on during the
power-on tests can make them fail.

### Resource usage

The release builds on the DE10-nano's Cyclone V 5CSEBA6, speed grade 7, timing met on every
clock: `KonamiGX` at commit `ab28134`, default seed; `KonamiGXT34` at commit `dc02503`, seed 2;
`KonamiGXT1` at commit `bf5deb5`, seed 2:

| resource | `KonamiGX` | `KonamiGXT34` | `KonamiGXT1` | available |
| --- | --- | --- | --- | --- |
| Logic (ALMs) | 37,953 (91%) | 36,523 (87%) | 37,485 (89%) | 41,910 |
| Block memory bits | 4,163,821 (74%) | 4,342,521 (77%) | 4,250,667 (75%) | 5,662,720 |
| RAM blocks | 533 (96%) | 547 (99%) | 551 (100%) | 553 |
| DSP blocks | 69 (62%) | 55 (49%) | 59 (53%) | 112 |
| PLLs | 3 | 3 | 3 | 6 |

The RAM block count is the one to watch: the K054539s' and the DSP's RAMs are in SDRAM for that
reason, the palette's colour bytes are kept once (in the mixer), and CRT Adjust has no V-Size: its
line ring's 30 blocks were freed for the 056734 (ESC) protection chip's local memory.

### Floorplan

Where the logic sits on the Cyclone V, read from the compiled design with `scripts/floorplan.py` (blocks defined in `scripts/floorplan.json`). One cell per LAB, M10K or DSP site, coloured by the block owning most of it, brighter when fuller. The thin columns are M10K and DSP; the empty area at the top right is the HPS; grey is the MiSTer framework. LUT counts are combinational cells, two per ALM.

Revision `KonamiGX`, fitted 05 Oct 2026:

![Floorplan of KonamiGX](docs/floorplan/KonamiGX.png)

Revision `KonamiGXT34` (the Type 3/4 boards, `fb8e5b4`), fitted 06 Oct 2026:

![Floorplan of KonamiGXT34](docs/floorplan/KonamiGXT34.png)

Revision `KonamiGXT1` (the Type 1 board, `dd693b2`, the release), fitted 11 Oct 2026:

![Floorplan of KonamiGXT1](docs/floorplan/KonamiGXT1.png)

## Screenshots

### Daisu-Kiss (ver JAA)

![daiskiss 20260927_021353-screen](docs/screenshots/daiskiss/20260927_021353-screen.png)
![daiskiss 20260927_021407-screen](docs/screenshots/daiskiss/20260927_021407-screen.png)
![daiskiss 20260927_021425-screen](docs/screenshots/daiskiss/20260927_021425-screen.png)
![daiskiss 20260927_021428-screen](docs/screenshots/daiskiss/20260927_021428-screen.png)

### Crazy Cross (ver EAA)

![crzcross 20260927_021243-screen](docs/screenshots/crzcross/20260927_021243-screen.png)
![crzcross 20260927_021227-screen](docs/screenshots/crzcross/20260927_021227-screen.png)
![crzcross 20260927_021254-screen](docs/screenshots/crzcross/20260927_021254-screen.png)

### Fantastic Journey (ver EAA)

![fantjour 20260927_021034-screen](docs/screenshots/fantjour/20260927_021034-screen.png)
![fantjour 20260927_020950-screen](docs/screenshots/fantjour/20260927_020950-screen.png)
![fantjour 20260927_021124-screen](docs/screenshots/fantjour/20260927_021124-screen.png)

### Magical Twin Bee (ver EAA)

![mtwinbee 20260927_022116-screen](docs/screenshots/mtwinbee/20260927_022116-screen.png)
![mtwinbee 20260927_022122-screen](docs/screenshots/mtwinbee/20260927_022122-screen.png)

### Sexy Parodius (ver AAA)

![sexyparoa 20260927_020540-screen](docs/screenshots/sexyparoa/20260927_020540-screen.png)
![sexyparoa 20260927_020615-screen](docs/screenshots/sexyparoa/20260927_020615-screen.png)

### Taisen Tokkae-dama (ver JAA)

![tokkae 20260927_021856-screen](docs/screenshots/tokkae/20260927_021856-screen.png)
![tokkae 20260927_021904-screen](docs/screenshots/tokkae/20260927_021904-screen.png)

### Tokimeki Memorial Taisen Puzzle-dama (ver JAB)

![tkmmpzdm 20260927_022020-screen](docs/screenshots/tkmmpzdm/20260927_022020-screen.png)
![tkmmpzdm 20260927_022014-screen](docs/screenshots/tkmmpzdm/20260927_022014-screen.png)
![tkmmpzdm 20260927_022027-screen](docs/screenshots/tkmmpzdm/20260927_022027-screen.png)

### Dragoon Might (ver AAB)

![dragoona 20260927_021555-screen](docs/screenshots/dragoona/20260927_021555-screen.png)
![dragoona 20260927_021538-screen](docs/screenshots/dragoona/20260927_021538-screen.png)
![dragoona 20260927_021540-screen](docs/screenshots/dragoona/20260927_021540-screen.png)
![dragoona 20260927_021551-screen](docs/screenshots/dragoona/20260927_021551-screen.png)
![dragoona 20260927_021602-screen](docs/screenshots/dragoona/20260927_021602-screen.png)

### Salamander 2 (ver JAA)

![salmndr2 20260927_020836-screen](docs/screenshots/salmndr2/20260927_020836-screen.png)
![salmndr2 20260927_020821-screen](docs/screenshots/salmndr2/20260927_020821-screen.png)
![salmndr2 20260927_020824-screen](docs/screenshots/salmndr2/20260927_020824-screen.png)
![salmndr2 20260927_020840-screen](docs/screenshots/salmndr2/20260927_020840-screen.png)
![salmndr2 20260927_020918-screen](docs/screenshots/salmndr2/20260927_020918-screen.png)

### Lethal Enforcers II: Gun Fighters (ver EAA)

![le2 20260927_021708-screen](docs/screenshots/le2/20260927_021708-screen.png)
![le2 20260927_021650-screen](docs/screenshots/le2/20260927_021650-screen.png)
![le2 20260927_021654-screen](docs/screenshots/le2/20260927_021654-screen.png)
![le2 20260927_021739-screen](docs/screenshots/le2/20260927_021739-screen.png)

## Installation

The release: copy `releases/Arcade-KonamiGX*_<date>.rbf` to `_Arcade/cores` as `KonamiGX*.rbf`,
and the `.mra` files from `releases/` to `_Arcade` (clones in `_alternatives`), with the MAME
merged ROM sets and `konamigx.zip` (the BIOS, which every set needs) in `games/mame`.

## AI Attestation

This core is being developed with heavy use of a frontier coding assistant.

## Verification

Not PCB-validated. MAME is the accuracy reference, with its own acknowledged uncertainties
(`MACHINE_IMPERFECT_GRAPHICS` on every set) noted where they matter.

* The CPU is diffed against MAME's own trace: every write of the BIOS, the memory tests and the
  game's setup, 1.59 million of them, identical in order; the game's main program and interrupt
  handlers each in their own order until a sound reply differs.
* The video path is diffed against MAME's screenshots: a software model of `konamigx_v.cpp`
  reproduces six captured frames pixel for pixel, and the RTL reproduces the model; the whole
  board, from reset, reproduces the title screenshot 64,512 of 64,512 pixels.
* The SDRAM image is downloaded into the controller against a command-decoding chip model and
  every region read back through the port the board uses, against MAME's region images, on two
  simulators.
* Each `.mra` is generated from the driver's `ROM_START` and re-read with mra-tools-c's semantics
  against the expected stream; the DIP switches come from the driver's input ports.

## Acknowledgements

- **Sorgelig** and the **MiSTer-devel team** for the
  [Template_MiSTer](https://github.com/MiSTer-devel/Template_MiSTer) framework and the SDRAM
  controller (`sdram.sv`, via [Arcade-Jackal_MiSTer](https://github.com/MiSTer-devel/Arcade-Jackal_MiSTer),
  with the burst-4 reads from the author's Psikyo core).
- **Jose Tejada** ([jotego](https://github.com/jotego)) for the K053252, K053246/K055673, K054156/K056832
  and K054338 modules and the jtframe primitives from [jtcores](https://github.com/jotego/jtcores).
- The **MAMEdev team** — **R. Belmont, Acho A. Tang, Phil Stroffolino and Olivier Galibert** — for
  `konamigx.cpp`, `konamigx_v.cpp` and the K05xxxx device emulations that are this core's
  specification.
- **furrtek** for the [SiliconRE](https://github.com/furrtek/SiliconRE) notes on the K055555 and the
  K054539.
- **Tobias Gubener** ([TobiFlex](https://github.com/TobiFlex)) for
  [TG68K.C](https://github.com/TobiFlex/TG68K.C).

## Layout

Standard [Template_MiSTer](https://github.com/MiSTer-devel/Template_MiSTer) structure:

| path | contents |
| - | - |
| `sys` | MiSTer framework, vendored from the template |
| `rtl` | core source; vendored modules carry a `PROVENANCE.md` |
| `releases` | `.mra` files |
| `docs` | the roadmap, design notes, lessons |
| `sim` | ModelSim and Verilator testbenches |
| `scripts` | capture and verification tooling |
| `debug` | reference captures from MAME used as ground truth (gitignored) |
| `roms` | your own MAME sets (gitignored, never committed) |

## License

GPL v3 (see `LICENSE`). Imported components keep their own licences and are GPLv3-compatible:
TG68K.C (LGPLv3+), jotego's jtcores modules (GPL-3.0-or-later), the adapted SDR SDRAM controller
(Sorgelig, GPL-3.0-or-later), and the MiSTer framework in `sys/` (GPL-2.0-or-later). Every
modified vendored file states the change in its header, as GPLv3 §5(a) asks. `THIRD-PARTY.md` has
the detail.

Game ROMs contain copyrighted material and are not included. Obtaining them is your
responsibility.
