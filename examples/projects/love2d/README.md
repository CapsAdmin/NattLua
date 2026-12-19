A [LÖVE](https://love2d.org) 11.5 example written in NattLua. `src/main.nlua` finds the way out of a maze and draws an arrow on each cell pointing along it.

From this folder:

* `luajit ../../../nattlua.lua check` type checks the game from `src/main.nlua`
* `luajit ../../../nattlua.lua build src/main.nlua dist/main.lua` builds the game into one Lua file without the types
* `love dist` runs it (on NixOS: `nix-shell -p love --run "love dist"`)
* `luajit ../../../nattlua.lua run build_api.nlua` clones or updates [love-api](https://github.com/love2d-community/love-api) into `love-api/` and generates the types of LÖVE in `src/love_api.nlua` from it

While the game runs, it reloads `dist/main.lua` when it changes, so building again updates the running game.
