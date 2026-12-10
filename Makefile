LUA_DIRS = PartyForge PartyForge_Diagnostics scripts tests

.PHONY: check lint format format-check test package clean

check: lint format-check test package

lint:
	luacheck $(LUA_DIRS)

format:
	stylua $(LUA_DIRS)

format-check:
	stylua --check $(LUA_DIRS)

test:
	busted

package:
	bash scripts/package.sh

clean:
	rm -rf dist
