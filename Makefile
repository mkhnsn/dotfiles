.PHONY: test
.PHONY: help

# Dotfiles Makefile

help:
	@echo "Available targets:"
	@echo "  make test                 Render scripts, shellcheck them, run tests (bash 3.2 via Docker if present)"
	@echo ""

test:
	@tests/render.sh
	@shellcheck -s bash tests/.build/mac-setup tests/.build/mac-setup-server dot_local/bin/executable_mac-defaults dot_local/bin/executable_3dx-sync dot_local/bin/executable_trigger dot_local/bin/executable_keep-awake dot_local/bin/executable_claude-plugins-update dot_local/bin/executable_tssh dot_local/bin/executable_clip
	@shellcheck -S warning -s bash tests/*.sh install.sh
	@shellcheck -s sh tests/.build/ha-mcp dot_local/bin/executable_gh
	@/bin/bash tests/mac-setup.test.sh
	@/bin/bash tests/chezmoiignore.test.sh
	@/bin/bash tests/role-scripts.test.sh
	@/bin/bash tests/chezmoiremove.test.sh
	@/bin/bash tests/doppler-secrets.test.sh
	@/bin/bash tests/authorized-keys.test.sh
	@/bin/bash tests/ssh-config.test.sh
	@/bin/bash tests/away-from-desk.test.sh
	@/bin/bash tests/ha-mcp.test.sh
	@/bin/bash tests/modify-settings.test.sh
	@/bin/bash tests/op-service-token.test.sh
	@/bin/bash tests/claude-sync.test.sh
	@/bin/bash tests/claude-plugins-update.test.sh
	@/bin/bash tests/3dx-sync.test.sh
	@/bin/bash tests/shell-path.test.sh
	@/bin/bash tests/tssh.test.sh
	@/bin/bash tests/clip.test.sh
	@python3 -I tests/claude_memory_test.py
	@python3 -I tests/app_prefs_test.py
	@python3 -I tests/shortcut_check_test.py
	@python3 -I tests/brew_why_test.py
	@python3 -I tests/brewfile_check.py
	@python3 -I tests/btt_preset_test.py
	@python3 -I tests/trigger_check_test.py
	@python3 -I tests/hints_test.py
	@python3 -I tests/pulse_test.py
	@python3 -I tests/sheets_test.py
	@python3 -I tests/layout_test.py
	@python3 -I tests/claude_gh_test.py
	@python3 -I tests/no_pycache_test.py
	@python3 -I tests/streamdeck_library_test.py
	@python3 -I tests/streamdeck_apply_test.py
	@if command -v docker >/dev/null 2>&1; then COPYFILE_DISABLE=1 tar -c --exclude=.git . | docker run --rm -i -w /w bash:3.2 bash -c 'mkdir -p /w && tar -x -C /w && bash tests/mac-setup.test.sh'; fi
