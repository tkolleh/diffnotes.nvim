test:
    nvim --headless -u tests/minimal_init.lua -c "PlenaryBustedDirectory tests/ {minimal_init = 'tests/minimal_init.lua'}"

test-file file:
    nvim --headless -u tests/minimal_init.lua -c "PlenaryBustedFile {{file}}"

live:
    DIFFBANDIT_DIR="${DIFFBANDIT_DIR:-$HOME/ws/diffbandit.nvim}" nvim --headless -u NONE -i NONE -l tests/live_workflow.lua

live-browser:
    DIFFBANDIT_DIR="${DIFFBANDIT_DIR:-$HOME/ws/diffbandit.nvim}" nvim --headless -u NONE -i NONE -l tests/live_browser.lua

restart:
    nvim --headless -u NONE -i NONE -l tests/restart_workflow.lua

revisions:
    DIFFBANDIT_DIR="${DIFFBANDIT_DIR:-$HOME/ws/diffbandit.nvim}" nvim --headless -u NONE -i NONE -l tests/live_revisions.lua
