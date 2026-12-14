# Ballistic Missile Program

A Factorio 2.1 mod (Space Age): build a missile program from the wreckage of the last one. Recover derelict
missiles, fly them, tear them down and learn to build your own, from barrage rockets and short-range missiles up to
MIRV-tipped ICBMs. Early missiles fail often, and every launch teaches you something. The enemy can see you coming:
radars hear launches, and flak, point defense and interceptor batteries shoot down what comes in.

- **Mod portal:** [Ballistic Missile Program](https://mods.factorio.com/mod/ballistic-missile-program) and its
  [explosion graphics](https://mods.factorio.com/mod/ballistic-missile-program-fx)
- **Downloads:** [GitHub releases](https://github.com/Weroxin/ballistic-missile-program/releases)
- **Discord:** [discord.gg/X6cdTcU25R](https://discord.gg/X6cdTcU25R)
- **Support the mod:** [Buy me a coffee](https://buymeacoffee.com/bmpfactorio)

## Trailer

https://github.com/user-attachments/assets/418af1e9-6bc6-415e-94d8-cceddc5235fe

## The two mods

| Folder | Mod | What it is |
|---|---|---|
| [`ballistic-missile-program/`](ballistic-missile-program) | [Ballistic Missile Program](https://mods.factorio.com/mod/ballistic-missile-program) | The mod: all code, buildings, missiles, sounds |
| [`ballistic-missile-program-fx/`](ballistic-missile-program-fx) | [Ballistic Missile Program: explosion graphics](https://mods.factorio.com/mod/ballistic-missile-program-fx) | The explosion sheets, kept separate because together the two are over the mod portal's size limit. It does nothing by itself. |

The main mod requires the explosion graphics mod. Each folder is exactly what ships to players.

## Installing

- **In game:** open Mods, search for *Ballistic Missile Program* and install it (or get it from the
  [mod portal](https://mods.factorio.com/mod/ballistic-missile-program)). The explosion graphics mod comes with it
  automatically.
- **By hand:** copy both folders into your Factorio `mods` folder (on Windows `%APPDATA%\Factorio\mods`).

Requires Factorio 2.1.20 or newer and the Space Age expansion.

## Features

- Launch pads, heavy pads and an ICBM silo, plus five rocket and missile trucks that deploy, fire and stow.
- 15 rounds, from barrage rockets to the Horizon ICBM.
- Warheads you fill in a warhead plant: high explosive from 250 kg to 5 t, incendiary and fragmentation clusters,
  kinetic penetrators, and a MIRV bus.
- Reliability you research from flight telemetry. Failures teach you more than successes.
- Early-warning radars, launch and incoming alerts with an air raid siren, launch sites triangulated from your radars'
  spread (a circle that shrinks to an exact lock), and counter-battery strikes on the launchers they mark.
- Air defense: flak, point defense and five interceptor batteries, each with its kill chance per threat.
- Circuit network: launchers report ready rounds and fire on a wired order (strike count and target X/Y),
  early-warning radars send incoming rounds, time to impact and the launch sites they fix (X/Y and error), air defense
  reports engagements and kills.
- Range layers in the shortcut bar: radar coverage, launcher reach, telemetry and air-defense coverage on the map.
- Blast walls and doors, cook-off of warhead stores, and insensitive munitions research.
- In-game tips and tricks with live simulations.

## License

[PolyForm Noncommercial 1.0.0](LICENSE): use, change and share the code and assets for any non-commercial purpose.
Selling them, or using them in anything commercial, is not allowed. Factorio's own assets, which the mod references
from the game, are not part of this repository.
