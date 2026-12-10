# PartyForge

A Dungeon Finder and Party Finder addon for WoW Forever. It is in early development and has no user-facing features yet.

## Installation

Copy the `PartyForge` folder into `World of Warcraft/_forever_/Interface/AddOns/`.

## Development

Tooling is pinned with Nix (flakes enabled):

```sh
nix develop
make check
```

`make check` runs luacheck, a StyLua format check, the busted test suite (Lua 5.1), and builds `dist/PartyForge-<version>.zip`. The archive contains only the files listed in `PartyForge.toc` plus the license, and the build fails if anything else ends up in it.

Individual targets: `make lint`, `make format`, `make format-check`, `make test`, `make package`.

## Diagnostics addon

`PartyForge_Diagnostics` is a separate development addon that records what the game client exposes to addons. It is never included in the release archive. Install it next to `PartyForge` and use:

| Command | Effect |
|---|---|
| `/pfdiag inventory` | Records the client build, which group finder, chat and party APIs exist, and chat lockdown state |
| `/pfdiag native on` / `off` | While on, each search you run in the game's group browser records, per result, whether each field was readable, empty or hidden, plus activity IDs, group size, listing age and assigned role counts |
| `/pfdiag native snapshot` | Records the same information for the group browser's current results immediately, for example a few seconds after a search once player names have loaded |
| `/pfdiag status` | Shows the number of stored entries |
| `/pfdiag clear` | Deletes stored entries |

Nothing runs until you type a command, and the addon never searches, invites or sends messages itself. Player names, GUIDs, realms, chat and locations are not recorded; for listing titles and notes only their length is kept. Up to 200 entries are kept in `WTF/Account/<account>/SavedVariables/PartyForge_Diagnostics.lua`, written when you log out or `/reload`.

## License

MIT. See [LICENSE](LICENSE).
