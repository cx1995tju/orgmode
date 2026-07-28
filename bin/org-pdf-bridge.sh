#!/usr/bin/env bash
#
# org-pdf-bridge.sh — Sioyek <-> nvim-orgmode bridge.
#
# Two subcommands:
#   note <pdf> <page> <selection>   add a PDF-note headline in nvim   (:OrgPdfCapture)
#   sync <pdf> <page>               jump nvim to the headline for page (:OrgPdfFollow)
#
# --- Sioyek config (~/.config/sioyek/prefs_user.config) ------------------
# Define two custom commands (sioyek 2.0 expands %{file_path}, %{page_number}
# which is zero-indexed, and %{selected_text}):
#   new_command _pdf_note /path/to/orgmode/bin/org-pdf-bridge.sh note "%{file_path}" "%{page_number}" "%{selected_text}"
#   new_command _pdf_sync /path/to/orgmode/bin/org-pdf-bridge.sh sync "%{file_path}" "%{page_number}"
#
# --- Sioyek keys (~/.config/sioyek/keys_user.config) ---------------------
# Add a note from the current selection:
#   _pdf_note <C-m>
# Auto-follow in nvim on every page turn (chained with ";"):
#   space            screen_down;_pdf_sync
#   <S-Space>        screen_up;_pdf_sync
#   <C-PageDown>     next_page;_pdf_sync
#   <C-PageUp>       previous_page;_pdf_sync
#
# --- nvim side -----------------------------------------------------------
# Start the reading nvim with a fixed listen pipe:
#   nvim --listen "${TMPDIR:-/tmp}/nvim-pdf-capture.sock"
# or in init.lua:
#   vim.fn.serverstart((os.getenv('TMPDIR') or '/tmp') .. '/nvim-pdf-capture.sock')
#
# Requires: jq  (brew install jq)
#
# --- Debugging -----------------------------------------------------------
# Every invocation is logged to $ORG_PDF_LOG (default ~/.cache/org-pdf-bridge.log).
# If a Sioyek key seems to do nothing:
#   - NO new log lines  -> Sioyek never ran the script. Check that keys_user.config
#     / prefs_user.config are loaded (restart Sioyek) and the script path is right.
#   - a line ending in "ERROR ..." -> the script ran but failed; the message says
#     why (usually jq/nvim not on Sioyek's GUI PATH, or nvim not listening).

# No `set -e`: we log every failure ourselves so a GUI-launched run never dies
# silently mid-script.
set -uo pipefail

# Sioyek launched from Finder/Launchpad inherits a minimal PATH (/usr/bin:/bin:...)
# that omits Homebrew, so jq and nvim would be missing. Prepend the standard
# Homebrew locations; the caller's PATH still takes precedence for earlier hits.
case ":${PATH}:" in
  *:/opt/homebrew/bin:*) ;;
  *) export PATH="/opt/homebrew/bin:/usr/local/bin:${PATH}" ;;
esac

LOG="${ORG_PDF_LOG:-$HOME/.cache/org-pdf-bridge.log}"
mkdir -p "$(dirname "$LOG")"
log() { printf '[%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" >> "$LOG"; }

MODE="${1:-}"
shift || true
PDF_PATH="${1:-}"
PAGE="${2:-}"
SELECTION="${3:-}"

# Sioyek wraps each %{...} expansion in double quotes to keep paths/selections
# with spaces as one argument, but passes the quote CHARACTERS through literally
# (the arg arrives as: "/path/foo.pdf" -> the value includes the surrounding ").
# Strip exactly one leading and one trailing " so the values reach nvim clean;
# any quotes that are part of the real text are preserved.
strip_quotes() {
  local s="$1"
  [[ "${s:0:1}" == '"' ]] && s="${s:1}"
  [[ "${s: -1}" == '"' ]] && s="${s:0:${#s}-1}"
  printf '%s' "$s"
}
PDF_PATH="$(strip_quotes "$PDF_PATH")"
PAGE="$(strip_quotes "$PAGE")"
SELECTION="$(strip_quotes "$SELECTION")"

# Sioyek's %{page_number} is zero-indexed (first page = 0) but its UI and the
# --page flag are 1-indexed. Normalise to 1-indexed at the sioyek boundary so
# :PAGE: and the capture headline show the page the user actually sees, and the
# nvim->sioyek jump passes the value straight through to --page.
if [[ "$PAGE" =~ ^[0-9]+$ ]]; then
  PAGE=$((PAGE + 1))
fi

NVIM_PIPE="${NVIM_PIPE:-${TMPDIR:-/tmp}/nvim-pdf-capture.sock}"
STATE_FILE="${ORG_PDF_STATE:-${TMPDIR:-/tmp}/org-pdf-capture.json}"

log "invoked mode='${MODE}' pdf='${PDF_PATH}' page='${PAGE}' sel_len=${#SELECTION} PATH=${PATH}"

case "$MODE" in
  note) NVIM_CMD='OrgPdfCapture' ;;
  sync) NVIM_CMD='OrgPdfFollow' ;;
  *)
    log "ERROR unknown mode '${MODE}' (expected: note|sync)"
    echo "org-pdf-bridge: unknown mode '$MODE' (expected: note|sync)" >&2
    exit 2
    ;;
esac

# jq keeps paths/selections with spaces, quotes or non-ASCII intact, and emits
# valid JSON (quoted keys — vim.json.decode rejects bare {pdf_path:...}).
if ! command -v jq >/dev/null 2>&1; then
  log "ERROR jq not found. Install: brew install jq"
  echo "org-pdf-bridge: jq not found on PATH. Install with: brew install jq" >&2
  exit 3
fi
jq -n \
  --arg p "$PDF_PATH" \
  --arg n "$PAGE" \
  --arg s "$SELECTION" \
  '{pdf_path:$p, page:$n, selection:$s}' > "$STATE_FILE"
log "wrote state=${STATE_FILE}"

NVIM_BIN="${NVIM_BIN:-$(command -v nvim || true)}"
if [[ -z "$NVIM_BIN" ]]; then
  log "ERROR nvim not found. Set NVIM_BIN or fix PATH."
  echo "org-pdf-bridge: nvim not found on PATH." >&2
  exit 4
fi

if [[ ! -S "$NVIM_PIPE" ]]; then
  log "ERROR no nvim server at ${NVIM_PIPE}. Start with: nvim --listen \"${NVIM_PIPE}\""
  echo "org-pdf-bridge: no nvim server at $NVIM_PIPE." >&2
  echo "  Start nvim with:  nvim --listen \"$NVIM_PIPE\"" >&2
  exit 1
fi

# Execute the Ex command on the server. `--remote-expr execute(...)` is
# mode-independent (unlike `--remote-send ':Cmd<CR>'`, which would dump the
# keystrokes into whatever buffer/mode is active — a hazard on page-sync while
# typing). NOTE: there is no `--remote-command` flag in nvim; it errors out.
OUT="$("$NVIM_BIN" --server "$NVIM_PIPE" --remote-expr "execute('${NVIM_CMD}')" 2>&1)"
RC=$?
if [[ $RC -eq 0 ]]; then
  log "sent ${NVIM_CMD} to ${NVIM_PIPE}"
else
  log "ERROR nvim --remote-expr failed rc=${RC}: ${OUT}"
fi

# Optional: bring nvim to the front on macOS so the capture/follow is visible.
#   export NVIM_FOCUS_CMD='osascript -e "tell application \"iTerm\" to activate"'
[[ -n "${NVIM_FOCUS_CMD:-}" ]] && eval "$NVIM_FOCUS_CMD" >/dev/null 2>&1 || true
