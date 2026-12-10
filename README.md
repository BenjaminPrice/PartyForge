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

## License

MIT. See [LICENSE](LICENSE).
