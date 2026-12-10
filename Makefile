.PHONY: check lint format format-check test package clean

check: lint format-check test package

lint:
	luacheck .

format:
	stylua .

format-check:
	stylua --check .

test:
	busted

package:
	bash scripts/package.sh

clean:
	rm -rf dist
