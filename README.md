# WSP Tracker (`wsptracker`)

A lightweight, passive **Ashita v4** addon for Final Fantasy XI (HorizonXI) that tracks **Weapon Skill Points (WSP)** toward unlocking latent trial weapons (such as Destroyers, Senjuinrikio, Heart Snatcher, and Martial weapons).

## Features
- **Automatic Skillchain & Miss Detection:** Parses incoming `0x028` action packets to award **+1 WSP** for solo/opening Weapon Skills, **+2 WSP** for closing Level 1 skillchains, **+3 WSP** for closing Level 2 skillchains, and **+5 WSP** for closing Level 3 skillchains, while ignoring missed/evaded/parried Weapon Skills (**0 WSP**).
- **Easy Prey+ & EXP Verification:** Monitors `/check` (`0x029`) and kill EXP/Limit Point packets (`0x02D`) so `Too Weak` (`0 EXP`) monsters never inflate your point total.
- **Multi-Weapon Profiles:** Tracks separate point totals and goals for multiple weapons simultaneously via an alphabetically sorted HUD dropdown.
- **Automatic Weapon Detection:** Monitors your equipped **Main Hand** (and **Ranged** slot fallback) to automatically load matching weapon profiles and pause tracking (`[UNEQUIPPED]`) when using non-trial gear.
- **One-Click Weapon Registration:** Displays a `+ Track <Weapon Name>` bar on the HUD whenever an untracked weapon is equipped.
- **Goal Completion Alert:** Turns the progress bar green, displays `[COMPLETE!]`, and prints a chat alert when you reach your target WSP.
- **Resizable ImGui Window:** Drag any window corner to resize the HUD, with quick `-1`, `+1`, `+2`, `+3`, `+5`, and `Pause/Resume` buttons.
- **Zero Automation:** Purely passive UI counter—no packet injection, input automation, or memory modification.

## Installation
1. Create a folder named `wsptracker` inside your `HorizonXI/Game/addons/` directory.
2. Place `wsptracker.lua` inside `HorizonXI/Game/addons/wsptracker/`.
3. Load the addon in-game with `/addon load wsptracker` (or add `/addon load wsptracker` under the `# Custom user plugins and addons` section at the bottom of `HorizonXI/Game/scripts/default.txt`).

## Slash Commands
| Command | Description |
| :--- | :--- |
| `/wsp` | Toggle the WSP Tracker HUD window on or off. |
| `/wsp help` | Print all available commands in your chat log. |
| `/wsp pause` | Pause or resume automatic packet tracking. |
| `/wsp auto` | Toggle automatic Main Hand / Ranged weapon profile switching. |
| `/wsp expcheck` | Toggle Easy Prey+ / EXP verification (enabled by default). |
| `/wsp minexp <number>` | Set the minimum EXP/Limit Points required on kill to count WSP (default: `1`). |
| `/wsp commit` | Manually confirm any pending WSP if a target despawned without sending an EXP packet. |
| `/wsp log` | Toggle chat log confirmations whenever points are awarded, pending, or discarded. |
| `/wsp switch "<Name>" [goal]` | Switch to an existing weapon profile or create a new one (default goal: `500`). |
| `/wsp goal <number>` | Update the WSP goal for the currently active weapon. |
| `/wsp set <number>` | Set the exact current point total for the active weapon. |
| `/wsp add <number>` | Add or subtract points (e.g., `/wsp add -1`). |
| `/wsp reset` | Reset the active weapon's point count back to `0`. |
| `/wsp delete "<Name>"` | Delete an inactive saved weapon profile. |
| `/wsp list` | List all saved weapon profiles and point totals in chat. |

## How Easy Prey+ / EXP Verification Works
In Final Fantasy XI, servers do not reveal an enemy's level before combat unless you `/check` it or defeat it:
- **If you `/check` (`Ctrl+C`) the monster:** `Too Weak` targets are immediately rejected (`0 WSP`), while `Easy Prey` or higher targets award WSP the instant your Weapon Skill lands.
- **If you do not `/check` first:** Earned points display as `(+X pending)` on the HUD until the monster dies and grants EXP/Limit Points (`>= min_exp`), at which point they are permanently added and saved.

## License
Released under the [MIT License](LICENSE).
