#!/bin/bash
# claude-wrapper.sh
# Wrapper script for Claude Code with AWS Bedrock integration
# Provides easy model switching and proper permission handling

SCRIPT_NAME="claude-wrapper.sh"
WRAPPER_VERSION="1.54"
INSTALL_DIR="$HOME/bin"
WRAPPER_PATH="$INSTALL_DIR/$SCRIPT_NAME"
SYMLINK_PATH="$INSTALL_DIR/claude"

# Colors for output
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
NC='\033[0m' # No Color

ENV_FILE="$HOME/.claude/claude-wrapper.env"

# Portable file checksum: md5sum on Linux, md5 on macOS/BSD. Prints the hash
# only, or nothing if neither tool is available (callers treat empty as "unknown").
_file_md5() {
  if command -v md5sum >/dev/null 2>&1; then
    md5sum "$1" 2>/dev/null | cut -d' ' -f1
  elif command -v md5 >/dev/null 2>&1; then
    md5 -q "$1" 2>/dev/null
  fi
}

# Download the latest wrapper from GitHub and replace the installed copy.
# Prints the result on success or replace-failure; stays silent on download
# failure so callers can print a context-appropriate message. Returns 0 on
# success (including already up to date), 1 on any failure.
_self_update() {
  local temp_wrapper md5_before md5_after new_ver
  md5_before=$(_file_md5 "$WRAPPER_PATH")
  temp_wrapper=$(mktemp)
  if ! curl -fsSL --connect-timeout 5 -o "$temp_wrapper" "https://raw.githubusercontent.com/dirkpetersen/dok/main/scripts/claude-wrapper.sh?$(date +%s)"; then
    rm -f "$temp_wrapper"
    return 1
  fi
  md5_after=$(_file_md5 "$temp_wrapper")
  new_ver=$(grep '^WRAPPER_VERSION=' "$temp_wrapper" 2>/dev/null | head -1 | cut -d'"' -f2)
  if mv "$temp_wrapper" "$WRAPPER_PATH" && chmod +x "$WRAPPER_PATH"; then
    if [[ "$md5_before" != "$md5_after" ]]; then
      echo -e "${GREEN}✓${NC} Wrapper updated successfully (now v${new_ver:-unknown})" >&2
    else
      echo -e "${GREEN}✓${NC} Wrapper already up to date (v${new_ver:-$WRAPPER_VERSION})" >&2
    fi
    return 0
  fi
  echo -e "${RED}✗ Failed to replace wrapper${NC}" >&2
  rm -f "$temp_wrapper"
  return 1
}

# Detect whether the user has logged in via `claude /login` (native claude.ai oauth).
# Returns 0 if a valid, non-expired token is found in ~/.claude/.credentials.json.
_is_claude_logged_in() {
  local creds="$HOME/.claude/.credentials.json"
  [[ -f "$creds" ]] || return 1
  local token expires_ms
  if command -v jq >/dev/null 2>&1; then
    token=$(jq -r '.claudeAiOauth.accessToken // empty' "$creds" 2>/dev/null)
    expires_ms=$(jq -r '.claudeAiOauth.expiresAt // 0' "$creds" 2>/dev/null)
    [[ -n "$token" ]] || return 1
    # Only enforce expiry when expiresAt is a plausible number; a missing or
    # malformed value means "can't tell", not "expired".
    if [[ "$expires_ms" =~ ^[0-9]+$ ]] && [[ "$expires_ms" != "0" ]]; then
      local now_ms=$(( $(date +%s) * 1000 ))
      if (( expires_ms <= now_ms )); then
        # The access token is short-lived and lapses several times a day; that
        # does NOT mean the user is logged out. Claude Code silently refreshes
        # it while the refresh token is valid, so treat the login as live when
        # a refresh token is present and has not itself expired. Without this
        # the wrapper silently fell through to Bedrock/Foundry every time the
        # access token aged out.
        local refresh refresh_exp_ms
        refresh=$(jq -r '.claudeAiOauth.refreshToken // empty' "$creds" 2>/dev/null)
        refresh_exp_ms=$(jq -r '.claudeAiOauth.refreshTokenExpiresAt // 0' "$creds" 2>/dev/null)
        [[ -n "$refresh" ]] || return 1
        if [[ "$refresh_exp_ms" =~ ^[0-9]+$ ]] && [[ "$refresh_exp_ms" != "0" ]]; then
          (( refresh_exp_ms > now_ms )) || return 1
        fi
      fi
    fi
  else
    # Fallback: grep for a non-empty accessToken value
    grep -q '"accessToken"[[:space:]]*:[[:space:]]*"[^"]' "$creds" 2>/dev/null || return 1
  fi
  return 0
}

# True when this user has ever signed in to claude.ai on this machine.
# `claude auth logout` deletes ~/.claude/.credentials.json and also clears
# Claude Code's own account residue in ~/.claude.json, so a logged-out user
# leaves no trace to key off. The wrapper therefore records its own sticky
# marker (WRAPPER_CLAUDEAI_SEEN) the first time it sees a native login, and
# that marker — not the presence of a credentials file — is what makes the
# re-login prompt keep appearing after a logout.
_has_used_claudeai_login() {
  [[ -f "$HOME/.claude/.credentials.json" ]] && return 0
  [[ "${WRAPPER_CLAUDEAI_SEEN:-0}" == "1" ]] && return 0
  return 1
}

# Remember that a claude.ai login was used here (written once, then left alone).
_record_claudeai_login() {
  [[ "${WRAPPER_CLAUDEAI_SEEN:-0}" == "1" ]] && return 0
  _set_wrapper_env WRAPPER_CLAUDEAI_SEEN "1"
  WRAPPER_CLAUDEAI_SEEN=1
}

# Interactively offer to re-authenticate when the claude.ai login is gone —
# either fully expired (access token and refresh token both stale) or logged
# out. Returns 0 if the user logs back in successfully, 1 if they decline or
# the login fails — callers fall back to Bedrock/Foundry on 1. Answering
# "never" records WRAPPER_CLAUDEAI_PROMPT=0 so the prompt stops for good.
_prompt_relogin() {
  echo -e "${YELLOW}You have signed in to claude.ai on this machine before, but there is no valid login now.${NC}" >&2
  read -rp "Log in to claude.ai again? (Y/n/never): " _relogin_confirm
  case "$_relogin_confirm" in
    ""|y|Y|yes|YES)
      echo -e "${YELLOW}Paste the code from the browser and press Enter. The code stays hidden while you paste it.${NC}" >&2
      "$REAL_CLAUDE" auth login
      if _is_claude_logged_in; then
        _record_claudeai_login
        return 0
      fi
      echo -e "${YELLOW}⚠ Still not logged in — continuing with the configured cloud backend.${NC}" >&2
      ;;
    never|NEVER|Never)
      _set_wrapper_env WRAPPER_CLAUDEAI_PROMPT "0"
      echo -e "${GREEN}✓${NC} Will not ask again. Re-enable with: claude default claudeai" >&2
      ;;
  esac
  return 1
}

# Write or update a single KEY="value" line in claude-wrapper.env.
# Values are double-quoted so the file can be safely `source`d even when a
# value contains spaces; any embedded double quotes are escaped.
_set_wrapper_env() {
  local key="$1" value="$2"
  mkdir -p "$HOME/.claude"
  if [[ ! -f "$ENV_FILE" ]]; then
    printf "# Claude wrapper settings\n" > "$ENV_FILE"
    chmod 600 "$ENV_FILE"
  fi
  local tmpf
  tmpf=$(mktemp)
  grep -v "^${key}=" "$ENV_FILE" > "$tmpf" 2>/dev/null || true
  printf '%s="%s"\n' "$key" "${value//\"/\\\"}" >> "$tmpf"
  mv "$tmpf" "$ENV_FILE"
}

# Migrate legacy files into claude-wrapper.env, then delete them (idempotent)
_migrate_to_wrapper_env() {
  # claudelocalrc → LOCAL_* vars
  if [[ -f "$HOME/.claude/claudelocalrc" ]]; then
    while IFS= read -r _mline; do
      _mline="${_mline#export }"
      [[ "$_mline" =~ ^LOCAL_[A-Z_]+=.* ]] || continue
      local _mkey="${_mline%%=*}"
      local _mval="${_mline#*=}"
      _mval="${_mval#\"}" ; _mval="${_mval%\"}"
      grep -q "^${_mkey}=" "$ENV_FILE" 2>/dev/null || _set_wrapper_env "$_mkey" "$_mval"
    done < "$HOME/.claude/claudelocalrc"
    rm -f "$HOME/.claude/claudelocalrc"
  fi
  # wrapper-last-update → WRAPPER_LAST_UPDATE
  if [[ -f "$HOME/.claude/wrapper-last-update" ]]; then
    local _mts
    _mts=$(cat "$HOME/.claude/wrapper-last-update" 2>/dev/null || echo 0)
    grep -q "^WRAPPER_LAST_UPDATE=" "$ENV_FILE" 2>/dev/null || _set_wrapper_env "WRAPPER_LAST_UPDATE" "$_mts"
    rm -f "$HOME/.claude/wrapper-last-update"
  fi
  # yolo-mode flag file → WRAPPER_YOLO
  if [[ -f "$HOME/.claude/yolo-mode" ]]; then
    grep -q "^WRAPPER_YOLO=" "$ENV_FILE" 2>/dev/null || _set_wrapper_env "WRAPPER_YOLO" "1"
    rm -f "$HOME/.claude/yolo-mode"
  fi
}

# Function to verify PATH configuration
verify_path_configuration() {
  local home_bin="$HOME/bin"
  local home_local_bin="$HOME/.local/bin"
  local current_shell="${SHELL##*/}"
  local rc_file=""
  local path_cmd=""
  local source_cmd=""

  # Determine which rc file and syntax to use based on shell
  if [[ "$current_shell" == "zsh" ]]; then
    rc_file="~/.zshrc"
    path_cmd="export PATH=\$HOME/bin:\$HOME/.local/bin:\$PATH"
    source_cmd=". $rc_file"
  elif [[ "$current_shell" == "tcsh" || "$current_shell" == "csh" ]]; then
    rc_file="~/.tcshrc"
    path_cmd="setenv PATH \$HOME/bin:\$HOME/.local/bin:\$PATH"
    source_cmd="source $rc_file"
  else
    rc_file="~/.bashrc"
    path_cmd="export PATH=\$HOME/bin:\$HOME/.local/bin:\$PATH"
    source_cmd=". $rc_file"
  fi

  # ~/bin must be in PATH and come before ~/.local/bin, so `claude` finds this
  # wrapper before the real binary.
  local normalized_path=":$PATH:"
  local bin_pos="${normalized_path%%:$home_bin:*}"
  local local_bin_pos="${normalized_path%%:$home_local_bin:*}"
  if [[ "$normalized_path" == *":$home_bin:"* && "$normalized_path" == *":$home_local_bin:"* ]] \
     && (( ${#bin_pos} < ${#local_bin_pos} )); then
    return 0
  fi

  # Not set up: fix it instead of asking the user to paste the same line.
  local rc_path="${rc_file/#\~/$HOME}"
  if ! grep -qF "$path_cmd" "$rc_path" 2>/dev/null; then
    if ! printf '\n%s\n' "$path_cmd" >> "$rc_path"; then
      echo -e "${RED}✗ Error: $home_bin is not in PATH and $rc_file is not writable${NC}" >&2
      echo "Add this line to $rc_file, then run: $source_cmd" >&2
      echo "  $path_cmd" >&2
      return 1
    fi
    echo -e "${GREEN}✓${NC} Added $home_bin and $home_local_bin to PATH in $rc_file" >&2
  fi
  export PATH="$home_bin:$home_local_bin:$PATH"
  echo -e "${YELLOW}  Open a new terminal or run '$source_cmd' to use it in this shell.${NC}" >&2
  return 0
}

# Function to find the real claude binary (not in ~/bin)
find_claude_binary() {
  # Get all claude executables in PATH
  local claude_paths
  claude_paths=$(which -a claude 2>/dev/null || true)

  # Find first claude that is NOT in ~/bin
  local home_bin_expanded="$HOME/bin"
  local real_claude=""

  while IFS= read -r claude_path; do
    # Expand ~ in path for comparison
    local expanded_path="${claude_path/#\~/$HOME}"

    # Skip if it's in ~/bin (could be our symlink)
    if [[ "$expanded_path" != "$home_bin_expanded"* ]]; then
      real_claude="$expanded_path"
      break
    fi
  done <<< "$claude_paths"

  # If we found a real claude binary, return it
  if [[ -n "$real_claude" ]]; then
    echo "$real_claude"
    return 0
  fi

  # No Claude Code found outside ~/bin, try to install it
  echo -e "${YELLOW}Claude Code not found in PATH${NC}" >&2
  echo "" >&2
  echo "Installing Claude Code..." >&2
  echo "Running: curl -fsSL https://claude.ai/install.sh | bash" >&2
  echo "" >&2
  local _install_sh
  _install_sh=$(mktemp)
  if ! curl -fsSL -o "$_install_sh" https://claude.ai/install.sh; then
    echo -e "${RED}✗ Failed to download Claude Code installer (HTTP error)${NC}" >&2
    rm -f "$_install_sh"
    return 1
  fi
  if bash "$_install_sh" latest; then
    rm -f "$_install_sh"
    echo -e "${GREEN}✓${NC} Claude Code installed successfully" >&2
    echo "" >&2
    # Re-check PATH after installation
    claude_paths=$(which -a claude 2>/dev/null || true)

    # Try to find it again
    while IFS= read -r claude_path; do
      local expanded_path="${claude_path/#\~/$HOME}"
      if [[ "$expanded_path" != "$home_bin_expanded"* ]]; then
        echo "$expanded_path"
        return 0
      fi
    done <<< "$claude_paths"

    # Still not found after install
    echo -e "${RED}✗ Claude Code still not found in PATH after installation${NC}" >&2
    echo "Please reload your shell and try again:" >&2
    local current_shell="${SHELL##*/}"
    if [[ "$current_shell" == "zsh" ]]; then
      echo "  . ~/.zshrc" >&2
    elif [[ "$current_shell" == "tcsh" || "$current_shell" == "csh" ]]; then
      echo "  source ~/.tcshrc" >&2
    else
      echo "  . ~/.bashrc" >&2
    fi
    return 1
  else
    rm -f "$_install_sh"
    echo -e "${RED}✗ Failed to install Claude Code${NC}" >&2
    return 1
  fi
}

# Function to install the wrapper
install_wrapper() {
  echo -e "${YELLOW}Installing Claude Code wrapper...${NC}"

  # Find the real claude binary (this will auto-install if not found)
  # Declare first, then assign separately — combining `local x=$(...)` would
  # capture local's exit status (always 0) instead of find_claude_binary's.
  local real_claude
  real_claude=$(find_claude_binary)
  local find_result=$?

  if [[ $find_result -ne 0 ]] || [[ -z "$real_claude" ]]; then
    # Claude Code installation failed or not found
    echo -e "${RED}✗ Cannot install wrapper without Claude Code binary${NC}" >&2
    echo "" >&2
    echo "Please ensure Claude Code is installed and in your PATH." >&2
    echo "You may need to reload your shell:" >&2
    local current_shell="${SHELL##*/}"
    if [[ "$current_shell" == "zsh" ]]; then
      echo "  . ~/.zshrc" >&2
    elif [[ "$current_shell" == "tcsh" || "$current_shell" == "csh" ]]; then
      echo "  source ~/.tcshrc" >&2
    else
      echo "  . ~/.bashrc" >&2
    fi
    exit 1
  fi

  # Create ~/bin if it doesn't exist
  mkdir -p "$INSTALL_DIR"

  # Force remove old wrapper and symlink
  rm -f "$WRAPPER_PATH" "$SYMLINK_PATH"

  # Copy or download wrapper script to ~/bin
  # When script is piped (curl | bash), $0 will be "bash"
  # Always download from GitHub in this case to ensure latest version
  if [[ "$0" == "bash" ]] || [[ ! -f "$0" ]]; then
    echo -e "${YELLOW}Downloading wrapper script from GitHub...${NC}"
    if curl -fsSL -o "$WRAPPER_PATH" "https://raw.githubusercontent.com/dirkpetersen/dok/main/scripts/claude-wrapper.sh?$(date +%s)"; then
      echo -e "${GREEN}✓${NC} Downloaded wrapper script"
    else
      echo -e "${RED}✗ Failed to download wrapper script${NC}" >&2
      exit 1
    fi
    chmod +x "$WRAPPER_PATH"
    echo -e "${GREEN}✓${NC} Installed wrapper to ~/bin/$SCRIPT_NAME"
  else
    # Script is being run from a file, copy it
    echo -e "${YELLOW}Copying wrapper script...${NC}"
    if cp "$0" "$WRAPPER_PATH"; then
      echo -e "${GREEN}✓${NC} Copied wrapper script"
    else
      echo -e "${RED}✗ Failed to copy wrapper script${NC}" >&2
      exit 1
    fi
    chmod +x "$WRAPPER_PATH"
    echo -e "${GREEN}✓${NC} Installed wrapper to ~/bin/$SCRIPT_NAME"
  fi

  # Create fresh symlink
  ln -s "$SCRIPT_NAME" "$SYMLINK_PATH"
  echo -e "${GREEN}✓${NC} Created symlink ~/bin/claude"

  echo ""
  echo -e "${GREEN}=== Installation Complete! ===${NC}"
  echo ""
  echo "You can now run the claude wrapper from anywhere:"
  echo ""
  echo "  claude                # Launch with default model (sonnet unless changed)"
  echo "  claude sonnet         # Launch with Sonnet (balanced, 1M context)"
  echo "  claude sonnet-1m      # Alias for sonnet"
  echo "  claude opus           # Launch with Opus (most capable, 1M context)"
  echo "  claude opus-1m        # Alias for opus"
  echo "  claude fable          # Launch with Fable 5.2 (1M context)"
  echo "  claude -c opus        # Model name works anywhere in args"
  echo "  claude default opus   # Set persistent default model (haiku/sonnet/opus/fable/sonnet-1m/opus-1m)"
  echo "  claude default yolo   # Skip all permission prompts (WRAPPER_YOLO=1; runs with IS_SANDBOX=1)"
  echo "  claude default noyolo # Re-enable permission prompts (sets WRAPPER_YOLO=0)"
  echo "  claude default noclaudeai # Stop asking to re-login to claude.ai"
  echo "  claude --models       # Show default Anthropic models"
  echo "  claude update         # Update wrapper and Claude Code"
  echo "  claude --local        # Use local LLM (requires LOCAL_ANTHROPIC_BASE_URL)"
  echo "  claude --aws          # Force AWS Bedrock (overrides Foundry and native login)"
  echo "  claude --az           # Force Azure AI Foundry (overrides native login)"
  echo "  claude --claudeai     # Force claude.ai login (overrides Bedrock/Foundry)"
  echo ""

  exit 0
}

# Create default .claude.json if it doesn't exist (must happen before any claude execution)
if [[ ! -f "$HOME/.claude.json" ]]; then
  cat > "$HOME/.claude.json" <<'EOF'
{
  "numStartups": 1,
  "customApiKeyResponses": {
    "approved": [
      "sk-ant-dummy"
    ],
    "rejected": []
  }
}
EOF
fi

# Source ~/.azure/clauderc if it exists (loads Foundry and other Azure settings)
CLAUDERC_LOADED=0
if [[ -f "$HOME/.azure/clauderc" ]]; then
  CLAUDERC_LOADED=1
  # shellcheck source=/dev/null
  source "$HOME/.azure/clauderc"
fi

# Migrate any legacy files into claude-wrapper.env (deletes them on success)
_migrate_to_wrapper_env

# Load claude-wrapper.env — single source of truth for wrapper settings
ENV_FILE_LOADED=0
if [[ -f "$ENV_FILE" ]]; then
  ENV_FILE_LOADED=1
  # shellcheck source=/dev/null
  set -a; source "$ENV_FILE"; set +a
fi

# Verify PATH configuration first, before doing anything
if ! verify_path_configuration; then
  exit 1
fi

# Check if this is an installation run
if [[ "$1" == "--install" ]]; then
  install_wrapper
fi

# Check if wrapper is already installed
# If we're being run from the installed location, skip installation checks
CURRENT_SCRIPT_PATH="$(readlink -f "$0" 2>/dev/null || echo "")"
INSTALLED_WRAPPER_PATH="$(readlink -f "$WRAPPER_PATH" 2>/dev/null || echo "")"

if [[ -n "$CURRENT_SCRIPT_PATH" && "$CURRENT_SCRIPT_PATH" == "$INSTALLED_WRAPPER_PATH" ]]; then
  # We're running from the installed location - proceed to wrapper functionality
  :
elif [[ -L "$SYMLINK_PATH" && -f "$WRAPPER_PATH" ]]; then
  # Wrapper is installed but we're running from a different location (e.g., git repo)
  echo -e "${GREEN}✓${NC} Wrapper already installed. Reinstalling to ensure latest version..."
  install_wrapper
  exit 0
else
  # Script is not installed yet, auto-install or prompt
  echo -e "${YELLOW}Claude Code wrapper is not installed yet.${NC}"

  # Check if stdin is a terminal (interactive) or pipe (non-interactive)
  if [[ -t 0 ]]; then
    # Interactive mode - prompt user
    read -rp "Install to ~/bin/claude? (y/n): " install_confirm

    if [[ "$install_confirm" == "y" || "$install_confirm" == "Y" ]]; then
      install_wrapper
      # install_wrapper exits, so we won't reach here
    else
      echo "Installation cancelled. Run with --install to install later."
      exit 1
    fi
  else
    # Non-interactive mode (piped) - auto-install
    echo -e "${YELLOW}Running in non-interactive mode. Auto-installing...${NC}"
    install_wrapper
    # install_wrapper exits, so we won't reach here
  fi
fi

# ============================================================================
# WRAPPER FUNCTIONALITY
# ============================================================================

# Find the real claude binary once
REAL_CLAUDE=$(find_claude_binary)
if [[ $? -ne 0 ]]; then
  exit 1
fi

# Login commands go straight to Claude Code: they must work before any backend
# is configured, and they must sign in to claude.ai, not to Foundry or Bedrock.
case "$1" in
  /login|login|/logout|logout|auth|setup-token)
    _auth_args=("$@")
    case "$1" in
      # The full interface shows the pasted code masked ("*****ODE123");
      # `claude auth login` shows nothing while you paste, so use it only
      # when options such as --email or --sso are given (only it takes them).
      /login|login)   if (( $# > 1 )); then _auth_args=(auth login "${@:2}"); else _auth_args=(/login); fi ;;
      /logout|logout) _auth_args=(auth logout "${@:2}") ;;
    esac
    exec env -u ANTHROPIC_API_KEY -u ANTHROPIC_BASE_URL \
      CLAUDE_CODE_USE_FOUNDRY=0 CLAUDE_CODE_USE_BEDROCK=0 \
      "$REAL_CLAUDE" "${_auth_args[@]}"
    ;;
esac

# Management subcommands (claude mcp, claude plugin, ...) need no backend, so
# they go straight to Claude Code. "update", "upgrade" and "default" stay with
# the wrapper.
case "$1" in
  mcp|plugin|plugins|agents|attach|auto-mode|doctor|gateway|import|install|logs|purge|respawn|rm|stop|kill|ultrareview)
    exec "$REAL_CLAUDE" "$@"
    ;;
esac

# Check if --models flag is used
if [[ "$1" == "--models" ]]; then
  echo ""
  echo "Default Anthropic Models:"
  echo ""
  echo "  Haiku:  ${ANTHROPIC_DEFAULT_HAIKU_MODEL:-global.anthropic.claude-haiku-5-5}"
  echo "  Sonnet: ${ANTHROPIC_DEFAULT_SONNET_MODEL:-global.anthropic.claude-sonnet-5-5}"
  echo "  Opus:   ${ANTHROPIC_DEFAULT_OPUS_MODEL:-global.anthropic.claude-opus-5-5}"
  echo "  Fable:  ${ANTHROPIC_DEFAULT_FABLE_MODEL:-global.anthropic.claude-fable-5-2}"
  echo ""
  echo "Effective model the wrapper launches (Bedrock/Foundry/native — [1m] added):"
  echo "  Sonnet: ${ANTHROPIC_DEFAULT_SONNET_MODEL:-global.anthropic.claude-sonnet-5-5}[1m]  (1M context; no [1m] on claude.ai logins)"
  echo "  Opus:   ${ANTHROPIC_DEFAULT_OPUS_MODEL:-global.anthropic.claude-opus-5-5}[1m]  (1M context)"
  echo "  Fable:  ${ANTHROPIC_DEFAULT_FABLE_MODEL:-global.anthropic.claude-fable-5-2}[1m]  (1M context)"
  echo ""
  echo "  (the legacy -1m aliases — sonnet-1m/opus-1m — resolve to the same models)"
  echo ""
  echo "Persistent default (set with 'claude default <model>'):"
  echo "  ${WRAPPER_DEFAULT_MODEL:-sonnet}"
  echo ""

  # Show native login status
  if _is_claude_logged_in; then
    echo "Native Login (claude /login): active — Bedrock/Foundry vars will be unset"
    echo "  Override per-run with: claude --aws (Bedrock) or claude --az (Foundry)"
    echo ""
  else
    echo "Native Login (claude /login): not active (no valid claude.ai token)"
    echo "  Run 'claude /login', then use 'claude --claudeai' to force it."
    echo ""
  fi

  # Show Foundry configuration section
  if [[ "${CLAUDE_CODE_USE_FOUNDRY:-0}" == "1" && -n "$ANTHROPIC_FOUNDRY_BASE_URL" && -n "$ANTHROPIC_FOUNDRY_API_KEY" ]]; then
    echo "Foundry Configuration (active via CLAUDE_CODE_USE_FOUNDRY=1):"
    echo ""
    echo "  Base URL: $ANTHROPIC_FOUNDRY_BASE_URL"
    echo "  Haiku:    ${ANTHROPIC_DEFAULT_HAIKU_MODEL:-claude-haiku-5-5}"
    echo "  Sonnet:   ${ANTHROPIC_DEFAULT_SONNET_MODEL:-claude-sonnet-5-5}"
    echo "  Opus:     ${ANTHROPIC_DEFAULT_OPUS_MODEL:-claude-opus-5-5}"
    echo "  Fable:    ${ANTHROPIC_DEFAULT_FABLE_MODEL:-claude-fable-5-2}"
    echo ""
  elif [[ "${CLAUDE_CODE_USE_FOUNDRY:-0}" == "1" ]]; then
    echo "Foundry Configuration (CLAUDE_CODE_USE_FOUNDRY=1 set but incomplete):"
    echo ""
    [[ -z "$ANTHROPIC_FOUNDRY_BASE_URL" ]] && echo "  Missing: ANTHROPIC_FOUNDRY_BASE_URL"
    [[ -z "$ANTHROPIC_FOUNDRY_API_KEY" ]]  && echo "  Missing: ANTHROPIC_FOUNDRY_API_KEY"
    echo ""
  fi

  # Always show local LLM configuration section
  if [[ -n "$LOCAL_ANTHROPIC_BASE_URL" ]]; then
    echo "Local LLM Configuration (use 'claude --local'):"
    echo ""
    echo "  Base URL: $LOCAL_ANTHROPIC_BASE_URL"
    echo "  Haiku:    ${LOCAL_ANTHROPIC_DEFAULT_HAIKU_MODEL:-deepseek-flash}"
    echo "  Sonnet:   ${LOCAL_ANTHROPIC_DEFAULT_SONNET_MODEL:-deepseek-flash}"
    echo "  Opus:     ${LOCAL_ANTHROPIC_DEFAULT_OPUS_MODEL:-deepseek-flash}"
    echo "  Fable:    ${LOCAL_ANTHROPIC_DEFAULT_FABLE_MODEL:-deepseek-flash}"
    echo ""
  else
    echo "Local LLM Configuration (not configured):"
    echo ""
    echo "  Set LOCAL_ANTHROPIC_BASE_URL to activate local models"
    echo "  Example: export LOCAL_ANTHROPIC_BASE_URL=\"http://llm.example.com/v1\""
    echo ""
    echo "  Default models (deepseek-flash) can be overridden with:"
    echo "    LOCAL_ANTHROPIC_DEFAULT_HAIKU_MODEL"
    echo "    LOCAL_ANTHROPIC_DEFAULT_SONNET_MODEL"
    echo "    LOCAL_ANTHROPIC_DEFAULT_OPUS_MODEL"
    echo "    LOCAL_ANTHROPIC_DEFAULT_FABLE_MODEL"
    echo ""
  fi

  exit 0
fi

# Set persistent defaults (model, yolo)
if [[ "$1" == "default" ]]; then
  _valid_models="haiku sonnet opus fable sonnet-1m opus-1m"
  _chosen="${2:-}"
  if [[ -z "$_chosen" ]]; then
    echo -e "${YELLOW}Current default model: ${WRAPPER_DEFAULT_MODEL:-sonnet}${NC}" >&2
    echo -e "${YELLOW}Yolo mode (skip permissions): ${WRAPPER_YOLO:-0}${NC}" >&2
    echo -e "${YELLOW}claude.ai re-login prompt: ${WRAPPER_CLAUDEAI_PROMPT:-1}${NC}" >&2
    echo "" >&2
    echo "Usage: claude default <model|yolo|noyolo|claudeai|noclaudeai>" >&2
    echo "Valid models: $_valid_models" >&2
    exit 0
  fi
  case "$_chosen" in
    haiku|sonnet|opus|fable|sonnet-1m|opus-1m)
      _set_wrapper_env WRAPPER_DEFAULT_MODEL "$_chosen"
      echo -e "${GREEN}✓${NC} Default model set to '$_chosen' in ~/.claude/claude-wrapper.env" >&2
      exit 0
      ;;
    yolo)
      _set_wrapper_env WRAPPER_YOLO "1"
      echo -e "${GREEN}✓${NC} Yolo mode enabled (WRAPPER_YOLO=1) in ~/.claude/claude-wrapper.env" >&2
      exit 0
      ;;
    noyolo)
      _set_wrapper_env WRAPPER_YOLO "0"
      echo -e "${GREEN}✓${NC} Yolo mode disabled (WRAPPER_YOLO=0) in ~/.claude/claude-wrapper.env" >&2
      exit 0
      ;;
    claudeai)
      _set_wrapper_env WRAPPER_CLAUDEAI_PROMPT "1"
      echo -e "${GREEN}✓${NC} claude.ai re-login prompt enabled (WRAPPER_CLAUDEAI_PROMPT=1)" >&2
      exit 0
      ;;
    noclaudeai)
      _set_wrapper_env WRAPPER_CLAUDEAI_PROMPT "0"
      echo -e "${GREEN}✓${NC} claude.ai re-login prompt disabled (WRAPPER_CLAUDEAI_PROMPT=0)" >&2
      exit 0
      ;;
    *)
      echo -e "${RED}✗ Unknown option '$_chosen'${NC}" >&2
      echo "Valid models: $_valid_models" >&2
      echo "Other options: yolo, noyolo, claudeai, noclaudeai" >&2
      exit 1
      ;;
  esac
fi

# Check if update/upgrade is requested
if [[ "$1" == "update" || "$1" == "upgrade" ]]; then
  echo -e "${YELLOW}Updating claude-wrapper...${NC}" >&2
  if ! _self_update; then
    echo -e "${RED}✗ Failed to download wrapper${NC}" >&2
  fi
  echo "" >&2

  # Now update Claude Code itself
  echo -e "${YELLOW}Updating Claude Code...${NC}" >&2
  _set_wrapper_env WRAPPER_LAST_UPDATE "$(date +%s)"
  exec "$REAL_CLAUDE" update
fi

# Auto-update if it has been more than 7 days since last update. The
# timestamp is only advanced on success so a failed attempt (e.g. offline)
# is retried on the next run instead of being deferred another 7 days.
_now=$(date +%s)
_last="${WRAPPER_LAST_UPDATE:-0}"
if (( _now - _last > 604800 )); then
  echo -e "${YELLOW}Auto-updating claude-wrapper (last update was >7 days ago)...${NC}" >&2
  if _self_update; then
    _set_wrapper_env WRAPPER_LAST_UPDATE "$(date +%s)"
  else
    echo -e "${YELLOW}⚠ Auto-update skipped (no network?) — will retry next run${NC}" >&2
  fi
fi

# Pre-scan args for backend-forcing flags (--aws / --az) and strip them early.
# --local presence is tracked too so conflicting combinations can be rejected.
# --aws forces AWS Bedrock, --az forces Azure AI Foundry — each overrides native
# claude.ai login (useful for switching between a personal and a work account).
# --claudeai (alias --native) forces the claude.ai login, overriding a Foundry
# or Bedrock configuration that would otherwise win.
FORCE_AWS=0
FORCE_AZ=0
FORCE_NATIVE=0
_has_local=0
_prescan_args=()
for _parg in "$@"; do
  case "$_parg" in
    --aws) FORCE_AWS=1 ;;
    --az)  FORCE_AZ=1 ;;
    --claudeai|--native) FORCE_NATIVE=1 ;;
    --local) _has_local=1; _prescan_args+=("$_parg") ;;
    *) _prescan_args+=("$_parg") ;;
  esac
done
set -- "${_prescan_args[@]}"

# Conflict: --aws and --az are mutually exclusive (both force a cloud backend)
if [[ "$FORCE_AWS" == "1" && "$FORCE_AZ" == "1" ]]; then
  echo -e "${RED}✗ Error: --aws and --az cannot be used together${NC}" >&2
  echo "" >&2
  echo "  --aws  forces AWS Bedrock" >&2
  echo "  --az   forces Azure AI Foundry" >&2
  echo "" >&2
  exit 1
fi

# Conflict: --claudeai cannot be combined with any backend-forcing flag
if [[ "$FORCE_NATIVE" == "1" ]] && [[ "$FORCE_AWS" == "1" || "$FORCE_AZ" == "1" || "$_has_local" == "1" ]]; then
  _other="--aws"
  [[ "$FORCE_AZ" == "1" ]] && _other="--az"
  [[ "$_has_local" == "1" ]] && _other="--local"
  echo -e "${RED}✗ Error: --claudeai and $_other cannot be used together${NC}" >&2
  echo "" >&2
  echo "  --claudeai  forces the claude.ai login" >&2
  echo "  $_other     forces another backend" >&2
  echo "" >&2
  exit 1
fi

# Conflict: --local cannot be combined with --aws or --az
if [[ "$_has_local" == "1" ]] && [[ "$FORCE_AWS" == "1" || "$FORCE_AZ" == "1" ]]; then
  _other="--aws"; [[ "$FORCE_AZ" == "1" ]] && _other="--az"
  echo -e "${RED}✗ Error: --local and $_other cannot be used together${NC}" >&2
  echo "" >&2
  echo "  --local  routes to a local LLM endpoint" >&2
  echo "  --aws    forces AWS Bedrock" >&2
  echo "  --az     forces Azure AI Foundry" >&2
  echo "" >&2
  exit 1
fi

# Check if --local flag is used
if [[ "$1" == "--local" ]]; then
  shift  # Remove --local from arguments

  # Check if LOCAL_ANTHROPIC_BASE_URL is set
  if [[ -z "$LOCAL_ANTHROPIC_BASE_URL" ]]; then
    echo -e "${RED}✗ Error: --local flag used but LOCAL_ANTHROPIC_BASE_URL is not set${NC}" >&2
    echo "" >&2
    echo "To use --local, set the LOCAL_ANTHROPIC_BASE_URL environment variable:" >&2
    echo "  export LOCAL_ANTHROPIC_BASE_URL=\"http://llm.dev-ai.university.edu/cc/v1\"" >&2
    echo "" >&2
    echo "Optionally, also set local model names:" >&2
    echo "  export LOCAL_ANTHROPIC_DEFAULT_HAIKU_MODEL=\"deepseek-flash\"" >&2
    echo "  export LOCAL_ANTHROPIC_DEFAULT_SONNET_MODEL=\"deepseek-flash\"" >&2
    echo "  export LOCAL_ANTHROPIC_DEFAULT_OPUS_MODEL=\"deepseek-flash\"" >&2
    echo "  export LOCAL_ANTHROPIC_DEFAULT_FABLE_MODEL=\"deepseek-flash\"" >&2
    exit 1
  fi

  # Set ANTHROPIC_BASE_URL from LOCAL_ANTHROPIC_BASE_URL
  export ANTHROPIC_BASE_URL="$LOCAL_ANTHROPIC_BASE_URL"
  export ANTHROPIC_API_KEY="sk-ant-dummy"

  # Apply local model names, defaulting to deepseek-flash so the runtime models
  # match what 'claude --models' advertises (otherwise the later Model
  # Configuration block would fill in Bedrock-prefixed IDs for a local endpoint).
  export ANTHROPIC_DEFAULT_HAIKU_MODEL="${LOCAL_ANTHROPIC_DEFAULT_HAIKU_MODEL:-deepseek-flash}"
  export ANTHROPIC_DEFAULT_SONNET_MODEL="${LOCAL_ANTHROPIC_DEFAULT_SONNET_MODEL:-deepseek-flash}"
  export ANTHROPIC_DEFAULT_OPUS_MODEL="${LOCAL_ANTHROPIC_DEFAULT_OPUS_MODEL:-deepseek-flash}"
  export ANTHROPIC_DEFAULT_FABLE_MODEL="${LOCAL_ANTHROPIC_DEFAULT_FABLE_MODEL:-deepseek-flash}"
  USING_LOCAL=1
  # Local LLM endpoint — make sure neither cloud backend is active.
  export CLAUDE_CODE_USE_BEDROCK=0
  export CLAUDE_CODE_USE_FOUNDRY=0

  # Offer to persist settings to claude-wrapper.env
  if { [[ ! -f "$ENV_FILE" ]] || ! grep -q "^LOCAL_ANTHROPIC_BASE_URL=" "$ENV_FILE" 2>/dev/null; } && [[ -t 0 ]]; then
    echo "" >&2
    echo -e "${YELLOW}Local LLM vars are set but not yet saved to ~/.claude/claude-wrapper.env.${NC}" >&2
    read -rp "Save these settings for future sessions? (Y/n): " _save_local
    if [[ -z "$_save_local" || "$_save_local" == "y" || "$_save_local" == "Y" ]]; then
      mkdir -p "$HOME/.claude"
      # Write to claude-wrapper.env (primary)
      _set_wrapper_env LOCAL_ANTHROPIC_BASE_URL "$LOCAL_ANTHROPIC_BASE_URL"
      [[ -n "$LOCAL_ANTHROPIC_DEFAULT_HAIKU_MODEL" ]]  && _set_wrapper_env LOCAL_ANTHROPIC_DEFAULT_HAIKU_MODEL  "$LOCAL_ANTHROPIC_DEFAULT_HAIKU_MODEL"
      [[ -n "$LOCAL_ANTHROPIC_DEFAULT_SONNET_MODEL" ]] && _set_wrapper_env LOCAL_ANTHROPIC_DEFAULT_SONNET_MODEL "$LOCAL_ANTHROPIC_DEFAULT_SONNET_MODEL"
      [[ -n "$LOCAL_ANTHROPIC_DEFAULT_OPUS_MODEL" ]]   && _set_wrapper_env LOCAL_ANTHROPIC_DEFAULT_OPUS_MODEL   "$LOCAL_ANTHROPIC_DEFAULT_OPUS_MODEL"
      [[ -n "$LOCAL_ANTHROPIC_DEFAULT_FABLE_MODEL" ]]  && _set_wrapper_env LOCAL_ANTHROPIC_DEFAULT_FABLE_MODEL  "$LOCAL_ANTHROPIC_DEFAULT_FABLE_MODEL"
      echo -e "${GREEN}✓${NC} Saved to ~/.claude/claude-wrapper.env" >&2
    fi
    echo "" >&2
  fi

# Check if ANTHROPIC_BASE_URL is already set (for local LLM usage without --local flag)
elif [[ "${FORCE_NATIVE:-0}" != "1" ]] && [[ -n "$ANTHROPIC_BASE_URL" ]]; then
  # Custom endpoint — neither cloud backend should be active.
  export CLAUDE_CODE_USE_BEDROCK=0
  export CLAUDE_CODE_USE_FOUNDRY=0
  # Set ANTHROPIC_API_KEY to dummy value if not set or invalid
  if [[ -z "$ANTHROPIC_API_KEY" ]] || [[ ! "$ANTHROPIC_API_KEY" =~ ^sk-ant- ]]; then
    export ANTHROPIC_API_KEY="sk-ant-dummy"
  fi

# Native claude.ai login — oauth token found in ~/.claude/.credentials.json
# (skipped when --aws or --az forces a cloud backend; forced by --claudeai)
elif [[ "${FORCE_NATIVE:-0}" == "1" ]] || { [[ "${FORCE_AWS:-0}" != "1" && "${FORCE_AZ:-0}" != "1" ]] && _is_claude_logged_in; }; then
  if [[ "${FORCE_NATIVE:-0}" == "1" ]] && ! _is_claude_logged_in; then
    echo -e "${RED}✗ Error: --claudeai used but no valid claude.ai login was found${NC}" >&2
    echo "" >&2
    echo "Log in first:" >&2
    echo "  claude /login" >&2
    echo "" >&2
    exit 1
  fi
  # Clear all cloud-backend vars so Claude Code uses its own oauth token
  unset ANTHROPIC_API_KEY
  unset ANTHROPIC_BASE_URL
  export CLAUDE_CODE_USE_BEDROCK=0
  export CLAUDE_CODE_USE_FOUNDRY=0
  USING_NATIVE=1
  # Remember this so the re-login prompt still fires after `claude auth logout`
  # wipes the credentials file.
  _record_claudeai_login
  # The wrapper can only clear environment variables — if ANTHROPIC_API_KEY is
  # baked into ~/.claude/settings.json (env block or apiKeyHelper), Claude Code
  # re-adds it itself and warns about mixed auth. Point the user at the file.
  if [[ -f "$HOME/.claude/settings.json" ]] && grep -Eq '"ANTHROPIC_API_KEY"|"apiKeyHelper"' "$HOME/.claude/settings.json" 2>/dev/null; then
    echo -e "${YELLOW}⚠ ~/.claude/settings.json sets ANTHROPIC_API_KEY (or apiKeyHelper).${NC}" >&2
    echo -e "${YELLOW}  Remove it from that file to stop the 'Both claude.ai and ANTHROPIC_API_KEY set' warning.${NC}" >&2
  fi

# This user has signed in to claude.ai here before but has no valid login now
# (expired, or logged out) — offer to log back in rather than silently falling
# back to Bedrock/Foundry. Skipped when a backend is forced, non-interactively
# (no tty), when claude.ai was never used here, or after answering "never".
elif [[ "${FORCE_AWS:-0}" != "1" && "${FORCE_AZ:-0}" != "1" ]] \
     && [[ "${WRAPPER_CLAUDEAI_PROMPT:-1}" != "0" ]] \
     && _has_used_claudeai_login && [[ -t 0 ]] \
     && _prompt_relogin; then
  unset ANTHROPIC_API_KEY
  unset ANTHROPIC_BASE_URL
  export CLAUDE_CODE_USE_BEDROCK=0
  export CLAUDE_CODE_USE_FOUNDRY=0
  USING_NATIVE=1

# Foundry Configuration - use Azure AI Foundry if CLAUDE_CODE_USE_FOUNDRY=1 or --az
# forces it (skipped when --aws). --az overrides native claude.ai login.
elif [[ "${FORCE_AWS:-0}" != "1" ]] && [[ "${FORCE_AZ:-0}" == "1" || "${CLAUDE_CODE_USE_FOUNDRY:-0}" == "1" ]]; then
  if [[ -z "$ANTHROPIC_FOUNDRY_BASE_URL" || -z "$ANTHROPIC_FOUNDRY_API_KEY" ]]; then
    if [[ "${FORCE_AZ:-0}" == "1" ]]; then
      echo -e "${RED}✗ Error: --az flag used but Azure Foundry variables are not set${NC}" >&2
    else
      echo -e "${RED}✗ Error: CLAUDE_CODE_USE_FOUNDRY=1 but required variables are not set${NC}" >&2
    fi
    echo "" >&2
    echo "Both of these must be set in your ~/.profile (or ~/.bashrc / ~/.zshrc):" >&2
    echo "" >&2
    echo "  export ANTHROPIC_FOUNDRY_BASE_URL=\"https://<your-endpoint>.openai.azure.com/...\"" >&2
    echo "  export ANTHROPIC_FOUNDRY_API_KEY=\"<your-foundry-api-key>\"" >&2
    echo "" >&2
    [[ -z "$ANTHROPIC_FOUNDRY_BASE_URL" ]] && echo "  Missing: ANTHROPIC_FOUNDRY_BASE_URL" >&2
    [[ -z "$ANTHROPIC_FOUNDRY_API_KEY" ]]  && echo "  Missing: ANTHROPIC_FOUNDRY_API_KEY" >&2
    echo "" >&2
    exit 1
  fi
  export ANTHROPIC_BASE_URL="$ANTHROPIC_FOUNDRY_BASE_URL"
  # Foundry authenticates via ANTHROPIC_FOUNDRY_API_KEY. The dummy
  # ANTHROPIC_API_KEY only exists to skip the first-run API-key approval
  # prompt; when a native claude.ai login is present, leave the key unset so
  # Claude Code does not warn about mixed auth (claude.ai + ANTHROPIC_API_KEY).
  if _is_claude_logged_in; then
    unset ANTHROPIC_API_KEY
  else
    export ANTHROPIC_API_KEY="sk-ant-dummy"
  fi
  # Foundry endpoint — Bedrock must not be active.
  export CLAUDE_CODE_USE_BEDROCK=0
  USING_FOUNDRY=1

  # Offer to persist settings to ~/.azure/clauderc if it doesn't exist yet
  if [[ ! -f "$HOME/.azure/clauderc" ]] && [[ -t 0 ]]; then
    echo "" >&2
    echo -e "${YELLOW}Azure Foundry vars are set but ~/.azure/clauderc does not exist.${NC}" >&2
    read -rp "Save these settings to ~/.azure/clauderc for future sessions? (Y/n): " _save_confirm
    if [[ -z "$_save_confirm" || "$_save_confirm" == "y" || "$_save_confirm" == "Y" ]]; then
      mkdir -p "$HOME/.azure"
      cat > "$HOME/.azure/clauderc" <<EOF
export CLAUDE_CODE_USE_FOUNDRY=1
export ANTHROPIC_FOUNDRY_BASE_URL="$ANTHROPIC_FOUNDRY_BASE_URL"
export ANTHROPIC_FOUNDRY_API_KEY="$ANTHROPIC_FOUNDRY_API_KEY"
EOF
      chmod 600 "$HOME/.azure/clauderc"
      echo -e "${GREEN}✓${NC} Saved to ~/.azure/clauderc" >&2
    fi
    echo "" >&2
  fi

# Default: AWS Bedrock Configuration - enable if a 'bedrock' profile exists, or --aws forces it.
# Match the section header precisely ([profile bedrock] or [bedrock]) rather than
# a bare substring, so unrelated text (comments, regions, other profiles) does not
# accidentally trigger Bedrock mode.
elif [[ "${FORCE_AWS:-0}" == "1" ]] || grep -Eq '^\[(profile[[:space:]]+)?bedrock\]' "$HOME/.aws/config" 2>/dev/null; then
  if [[ "${FORCE_AWS:-0}" == "1" ]] && ! grep -Eq '^\[(profile[[:space:]]+)?bedrock\]' "$HOME/.aws/config" 2>/dev/null; then
    echo -e "${RED}✗ Error: --aws flag used but no [bedrock] profile found in ~/.aws/config${NC}" >&2
    echo "" >&2
    echo "Set up AWS Bedrock credentials:" >&2
    echo "  aws configure --profile bedrock" >&2
    echo "" >&2
    exit 1
  fi
  export CLAUDE_CODE_USE_BEDROCK=1
  export CLAUDE_CODE_USE_FOUNDRY=0
  export AWS_DEFAULT_REGION=us-west-2
  export AWS_PROFILE=bedrock
  # Bedrock authenticates via the AWS profile — a leftover ANTHROPIC_API_KEY
  # from the shell only triggers Claude Code's mixed-auth warning when a
  # native claude.ai login also exists, and is never used here.
  unset ANTHROPIC_API_KEY

# No valid configuration found
else
  echo -e "${RED}✗ Error: No valid configuration found${NC}" >&2
  echo "" >&2
  echo "Options to fix this:" >&2
  echo "" >&2
  echo "1. Log in with your Claude.ai account:" >&2
  echo "   claude /login" >&2
  echo "" >&2
  echo "2. Use Azure AI Foundry — paste these exports into your shell (or add to ~/.bashrc):" >&2
  echo "   export CLAUDE_CODE_USE_FOUNDRY=1" >&2
  echo "   export ANTHROPIC_FOUNDRY_BASE_URL=https://xxxxxxxxxxxxx.azure-api.net/anthropic" >&2
  echo "   export ANTHROPIC_FOUNDRY_API_KEY=xxxxxxxxxxxxxxxxxx" >&2
  echo "" >&2
  echo "3. Configure AWS Bedrock — get AWS creds and run:" >&2
  echo "   aws configure --profile bedrock" >&2
  echo "" >&2
  echo "4. Use --local flag with a local LLM endpoint:" >&2
  echo "   claude --local" >&2
  echo "" >&2
  echo "5. Bypass this wrapper and run Claude Code directly:" >&2
  echo "   ~/.local/bin/claude" >&2
  exit 1
fi

# Model Configuration — Foundry/native use plain model names; Bedrock uses prefixed IDs
if [[ "${USING_FOUNDRY:-0}" == "1" || "${USING_NATIVE:-0}" == "1" ]]; then
  export ANTHROPIC_DEFAULT_SONNET_MODEL="${ANTHROPIC_DEFAULT_SONNET_MODEL:-claude-sonnet-5-5}"
  export ANTHROPIC_DEFAULT_HAIKU_MODEL="${ANTHROPIC_DEFAULT_HAIKU_MODEL:-claude-haiku-5-5}"
  export ANTHROPIC_DEFAULT_OPUS_MODEL="${ANTHROPIC_DEFAULT_OPUS_MODEL:-claude-opus-5-5}"
  export ANTHROPIC_DEFAULT_FABLE_MODEL="${ANTHROPIC_DEFAULT_FABLE_MODEL:-claude-fable-5-2}"
else
  export ANTHROPIC_DEFAULT_HAIKU_MODEL="${ANTHROPIC_DEFAULT_HAIKU_MODEL:-global.anthropic.claude-haiku-5-5}"
  export ANTHROPIC_DEFAULT_SONNET_MODEL="${ANTHROPIC_DEFAULT_SONNET_MODEL:-global.anthropic.claude-sonnet-5-5}"
  export ANTHROPIC_DEFAULT_OPUS_MODEL="${ANTHROPIC_DEFAULT_OPUS_MODEL:-global.anthropic.claude-opus-5-5}"
  export ANTHROPIC_DEFAULT_FABLE_MODEL="${ANTHROPIC_DEFAULT_FABLE_MODEL:-global.anthropic.claude-fable-5-2}"
fi
export ANTHROPIC_SMALL_FAST_MODEL="${ANTHROPIC_DEFAULT_HAIKU_MODEL}"

# Sonnet, Opus and Fable always use the 1M-context [1m] variant on AWS
# Bedrock, Azure Foundry and native claude.ai logins — except Sonnet on
# native claude.ai logins, where the 1M context is not included in the plan.
# Local LLMs (--local) and custom ANTHROPIC_BASE_URL endpoints get no suffix.
# The suffix is baked into the exported ANTHROPIC_DEFAULT_*_MODEL vars so
# Claude Code's own model aliases resolve to the [1m] variants too
# (guarded so an already-suffixed user override is not suffixed twice).
if [[ "${USING_LOCAL:-0}" != "1" ]] && { [[ -z "$ANTHROPIC_BASE_URL" ]] || [[ "${USING_FOUNDRY:-0}" == "1" ]]; }; then
  if [[ "${USING_NATIVE:-0}" != "1" && "$ANTHROPIC_DEFAULT_SONNET_MODEL" != *'[1m]' ]]; then
    export ANTHROPIC_DEFAULT_SONNET_MODEL="${ANTHROPIC_DEFAULT_SONNET_MODEL}[1m]"
  fi
  [[ "$ANTHROPIC_DEFAULT_OPUS_MODEL"   != *'[1m]' ]] && export ANTHROPIC_DEFAULT_OPUS_MODEL="${ANTHROPIC_DEFAULT_OPUS_MODEL}[1m]"
  [[ "$ANTHROPIC_DEFAULT_FABLE_MODEL"  != *'[1m]' ]] && export ANTHROPIC_DEFAULT_FABLE_MODEL="${ANTHROPIC_DEFAULT_FABLE_MODEL}[1m]"
fi

# Default model — sonnet unless overridden by 'claude default <model>'
model_name="${WRAPPER_DEFAULT_MODEL:-sonnet}"
case "$model_name" in
  # The legacy -1m aliases resolve to the same models.
  fable)     mymodel="${ANTHROPIC_DEFAULT_FABLE_MODEL}" ;;
  opus-1m)   mymodel="${ANTHROPIC_DEFAULT_OPUS_MODEL}" ;;
  opus)      mymodel="${ANTHROPIC_DEFAULT_OPUS_MODEL}" ;;
  sonnet-1m) mymodel="${ANTHROPIC_DEFAULT_SONNET_MODEL}" ;;
  sonnet)    mymodel="${ANTHROPIC_DEFAULT_SONNET_MODEL}" ;;
  haiku)     mymodel="${ANTHROPIC_DEFAULT_HAIKU_MODEL}" ;;
  *)         mymodel="${ANTHROPIC_DEFAULT_SONNET_MODEL}" ; model_name="sonnet" ;;
esac

# Scan all arguments for model selection (allows e.g. "claude -c opus").
# Trade-off: a bare arg equal to a model keyword (opus/sonnet/haiku/-1m) is
# consumed as a model selector and not forwarded to Claude Code. This is
# intentional so the keyword works anywhere in the arg list.
# Flag-form "--model <value>" / "--model=<value>" (as passed by the Claude
# Code SDK / kanna) is also recognized here: both the flag and its value are
# consumed (never forwarded) since the wrapper injects its own single
# "--model $mymodel" at exec time below. This avoids leaving a dangling
# "--model" that would otherwise swallow the next unrelated argument.
#
# Resolve an explicit --model VALUE: map a known keyword to its full id, else
# pass the value through as an explicit model id. Sets mymodel/model_name.
_apply_model_value() {
  case "$1" in
    fable)               mymodel="${ANTHROPIC_DEFAULT_FABLE_MODEL}";  model_name="fable" ;;
    opus|opus-1m)        mymodel="${ANTHROPIC_DEFAULT_OPUS_MODEL}";   model_name="opus" ;;
    sonnet|sonnet-1m)    mymodel="${ANTHROPIC_DEFAULT_SONNET_MODEL}"; model_name="sonnet" ;;
    haiku)               mymodel="${ANTHROPIC_DEFAULT_HAIKU_MODEL}";  model_name="haiku" ;;
    "")                  : ;;  # empty value: leave defaults, don't blank the model
    *)                   mymodel="$1";                                model_name="$1" ;;
  esac
}

# In YOLO mode the exec below adds --dangerously-skip-permissions, which
# supersedes any --permission-prompt-tool the SDK passed; drop that flag (and
# its value) in that case to avoid a redundant/conflicting pair of options.
_yolo="${WRAPPER_YOLO:-0}"

wdebug=0
new_args=()
_expect_model_value=0
_drop_next=0
for arg in "$@"; do
  if [[ "$_expect_model_value" == "1" ]]; then
    _expect_model_value=0
    _apply_model_value "$arg"
    continue
  fi
  if [[ "$_drop_next" == "1" ]]; then
    _drop_next=0
    continue
  fi
  case "$arg" in
    --model)
      _expect_model_value=1
      ;;
    --model=*)
      _apply_model_value "${arg#--model=}"
      ;;
    --permission-prompt-tool)
      if [[ "$_yolo" == "1" ]]; then _drop_next=1; else new_args+=("$arg"); fi
      ;;
    --permission-prompt-tool=*)
      [[ "$_yolo" == "1" ]] || new_args+=("$arg")
      ;;
    fable)
      mymodel="${ANTHROPIC_DEFAULT_FABLE_MODEL}"
      model_name="fable"
      ;;
    opus-1m)
      mymodel="${ANTHROPIC_DEFAULT_OPUS_MODEL}"
      model_name="opus-1m"
      ;;
    opus)
      mymodel="${ANTHROPIC_DEFAULT_OPUS_MODEL}"
      model_name="opus"
      ;;
    sonnet-1m)
      mymodel="${ANTHROPIC_DEFAULT_SONNET_MODEL}"
      model_name="sonnet-1m"
      ;;
    sonnet)
      mymodel="${ANTHROPIC_DEFAULT_SONNET_MODEL}"
      model_name="sonnet"
      ;;
    haiku)
      mymodel="${ANTHROPIC_DEFAULT_HAIKU_MODEL}"
      model_name="haiku"
      ;;
    --wdebug)
      wdebug=1
      ;;
    *)
      new_args+=("$arg")
      ;;
  esac
done
set -- "${new_args[@]}"

export ANTHROPIC_MODEL="$mymodel"

# Show status message for native / Foundry / local / custom base URL / forced Bedrock
if [[ "${USING_NATIVE:-0}" == "1" ]]; then
  echo -e "${GREEN}Claude.ai (native login): $mymodel${NC}" >&2
elif [[ "${USING_FOUNDRY:-0}" == "1" ]]; then
  _msg="Foundry Model: $mymodel, URL: $ANTHROPIC_BASE_URL"
  [[ "${FORCE_AZ:-0}" == "1" ]] && _msg="(forced via --az) $_msg"
  [[ "$CLAUDERC_LOADED" == "1" ]] && _msg="Reading ~/.azure/clauderc, $_msg"
  echo -e "${GREEN}${_msg}${NC}" >&2
elif [[ "${USING_LOCAL:-0}" == "1" ]]; then
  _msg="Local Model: $mymodel, URL: $ANTHROPIC_BASE_URL"
  [[ "$ENV_FILE_LOADED" == "1" ]] && _msg="Reading ~/.claude/claude-wrapper.env, $_msg"
  echo -e "${GREEN}${_msg}${NC}" >&2
elif [[ -n "$ANTHROPIC_BASE_URL" ]]; then
  echo -e "${GREEN}Local Model: $mymodel, URL: $ANTHROPIC_BASE_URL${NC}" >&2
elif [[ "${FORCE_AWS:-0}" == "1" ]]; then
  echo -e "${GREEN}AWS Bedrock (forced via --aws): $mymodel${NC}" >&2
fi

# Show debug info if --wdebug was requested
if [[ "$wdebug" -eq 1 ]]; then
  echo -e "${YELLOW}=== claude-wrapper debug ===${NC}" >&2
  echo "" >&2
  echo "Environment variables set by wrapper:" >&2
  for var in ANTHROPIC_MODEL ANTHROPIC_BASE_URL ANTHROPIC_API_KEY \
             ANTHROPIC_DEFAULT_HAIKU_MODEL ANTHROPIC_DEFAULT_SONNET_MODEL \
             ANTHROPIC_DEFAULT_OPUS_MODEL ANTHROPIC_DEFAULT_FABLE_MODEL \
             ANTHROPIC_SMALL_FAST_MODEL \
             CLAUDE_CODE_USE_FOUNDRY ANTHROPIC_FOUNDRY_BASE_URL \
             CLAUDE_CODE_USE_BEDROCK AWS_DEFAULT_REGION AWS_PROFILE \
             USING_NATIVE; do
    if [[ -n "${!var+x}" ]]; then
      echo "  $var=${!var}" >&2
    fi
  done
  echo "" >&2
  if [[ "${WRAPPER_YOLO:-0}" == "1" ]]; then
    echo "Command: IS_SANDBOX=${IS_SANDBOX:-1} CLAUDE_CODE_DISABLE_INLINE_SHELL_RM_PROMPT=${CLAUDE_CODE_DISABLE_INLINE_SHELL_RM_PROMPT:-1} CLAUDE_CODE_DISABLE_SUBSTITUTION_RM_PROMPT=${CLAUDE_CODE_DISABLE_SUBSTITUTION_RM_PROMPT:-1} $REAL_CLAUDE --model $mymodel --dangerously-skip-permissions $*" >&2
  else
    echo "Command: $REAL_CLAUDE --model $mymodel --allowedTools <list> --disallowedTools <list> $*" >&2
  fi
  echo "" >&2
  # Debug mode never launches Claude Code on its own — prompt when
  # interactive, exit otherwise.
  if [[ -t 0 ]]; then
    read -rp "Execute Claude Code now? (y/n): " _wdebug_go
    if [[ "$_wdebug_go" != "y" && "$_wdebug_go" != "Y" ]]; then
      exit 0
    fi
  else
    exit 0
  fi
fi

# Block running Claude Code directly in the home directory
if [[ "$PWD" == "$HOME" ]]; then
  echo -e "${RED}✗ Error: Do not run Claude Code directly in your home directory${NC}" >&2
  echo "" >&2
  echo "Please create a project folder first, for example:" >&2
  echo "" >&2
  echo "  mkdir ~/myproject && cd ~/myproject && git init" >&2
  echo "" >&2
  exit 1
fi

# Check if current directory is inside a git repository
if ! git rev-parse --git-dir > /dev/null 2>&1; then
  echo -e "${YELLOW}⚠ Recommendation: Running Claude Code inside a git repository is highly recommended.${NC}" >&2
  echo "" >&2
  echo "To set one up, run one of these before starting Claude:" >&2
  echo "" >&2
  echo "  1. Clone an existing repository from GitHub:" >&2
  echo "     git clone https://github.com/username/repo-name && cd repo-name" >&2
  echo "" >&2
  echo "  2. Initialize a new local git repository:" >&2
  echo "     git init" >&2
  echo "" >&2
fi

# Allowed/disallowed tools for non-yolo mode
ALLOWED_TOOLS=(
  "Read" "Edit" "WebFetch" "Agent"
  "Bash(ls *)" "Bash(cat *)" "Bash(head *)" "Bash(tail *)" "Bash(less *)"
  "Bash(find *)" "Bash(tree *)" "Bash(file *)" "Bash(stat *)" "Bash(wc *)"
  "Bash(du *)" "Bash(df *)" "Bash(grep *)" "Bash(awk *)" "Bash(sed *)"
  "Bash(sort *)" "Bash(uniq *)" "Bash(cut *)" "Bash(tr *)" "Bash(diff *)"
  "Bash(jq *)" "Bash(yq *)" "Bash(xargs *)" "Bash(tee *)"
  "Bash(cp *)" "Bash(mv *)" "Bash(mkdir *)" "Bash(touch *)" "Bash(chmod *)"
  "Bash(chown *)" "Bash(ln *)" "Bash(tar *)" "Bash(zip *)" "Bash(unzip *)"
  "Bash(gzip *)" "Bash(gunzip *)"
  "Bash(curl *)" "Bash(wget *)" "Bash(ping *)" "Bash(dig *)"
  "Bash(nslookup *)" "Bash(host *)" "Bash(ss *)" "Bash(netstat *)"
  "Bash(ip *)" "Bash(ifconfig *)" "Bash(traceroute *)" "Bash(nmap *)"
  "Bash(ssh *)" "Bash(scp *)" "Bash(rsync *)"
  "Bash(ps *)" "Bash(top *)" "Bash(htop *)" "Bash(kill *)" "Bash(killall *)"
  "Bash(uptime *)" "Bash(free *)" "Bash(uname *)" "Bash(hostname *)"
  "Bash(whoami *)" "Bash(id *)" "Bash(w *)" "Bash(who *)" "Bash(lsof *)"
  "Bash(strace *)" "Bash(systemctl *)" "Bash(journalctl *)" "Bash(service *)"
  "Bash(apt *)" "Bash(apt-get *)" "Bash(yum *)" "Bash(dnf *)" "Bash(brew *)"
  "Bash(snap *)" "Bash(pip *)" "Bash(pip3 *)" "Bash(npm *)" "Bash(npx *)"
  "Bash(docker *)" "Bash(docker-compose *)" "Bash(kubectl *)" "Bash(helm *)"
  "Bash(terraform *)" "Bash(ansible *)"
  "Bash(aws *)" "Bash(az *)" "Bash(gcloud *)" "Bash(git *)" "Bash(gh *)"
  "Bash(appmo *)"
  "Bash(python *)" "Bash(python3 *)" "Bash(node *)"
  "Bash(bash *)" "Bash(sh *)" "Bash(env *)" "Bash(export *)"
  "Bash(echo *)" "Bash(printf *)" "Bash(date *)"
  "Bash(cron *)" "Bash(crontab *)"
  "Bash(mount *)" "Bash(umount *)" "Bash(fdisk *)" "Bash(lsblk *)" "Bash(blkid *)"
  "Bash(openssl *)" "Bash(ssh-keygen *)" "Bash(iptables *)" "Bash(ufw *)"
  "Bash(sudo *)"
  "Bash(* --version)" "Bash(* --help)" "Bash(* --help *)"
  "Bash(which *)" "Bash(type *)" "Bash(man *)"
)
DISALLOWED_TOOLS=(
  "Bash(rm -rf /)"
  "Bash(rm -rf /*)"
  "Bash(mkfs *)"
  "Bash(dd *)"
  # NOTE: the classic fork bomb ":(){ :|:& };:" cannot be expressed as a
  # permission rule. Claude Code parses rules as Tool(pattern), and the
  # nested parens in ":()" break that parse — the rule was silently split
  # on whitespace into three bogus rules, each warning "matches no known
  # tool" at every startup while denying nothing. Left out deliberately.
)

# Join each tool list into a single comma-separated argument. Passed as
# separate words, the variadic --allowedTools/--disallowedTools options would
# swallow any user positional (e.g. a prompt) that follows them.
_allowed_csv=$(IFS=,; printf '%s' "${ALLOWED_TOOLS[*]}")
_disallowed_csv=$(IFS=,; printf '%s' "${DISALLOWED_TOOLS[*]}")

# Execute Claude Code (skip permissions if WRAPPER_YOLO=1)
if [[ "${WRAPPER_YOLO:-0}" == "1" ]]; then
  # IS_SANDBOX=1 tells Claude Code it is running in a sandbox, so a permission
  # bypass really bypasses: without it, some commands (e.g. a `sh -c` script
  # that runs rm, including ones issued by subagents) still stop for a
  # "could not be checked — Do you want to proceed?" prompt. It only declares
  # a sandbox, it does not create one. A value already set by the user wins.
  export IS_SANDBOX="${IS_SANDBOX:-1}"
  # Also silence the dedicated rm prompts for `sh -c '... rm ...'` scripts and
  # for rm inside $(...) / `...` substitutions, which fire even under a bypass.
  export CLAUDE_CODE_DISABLE_INLINE_SHELL_RM_PROMPT="${CLAUDE_CODE_DISABLE_INLINE_SHELL_RM_PROMPT:-1}"
  export CLAUDE_CODE_DISABLE_SUBSTITUTION_RM_PROMPT="${CLAUDE_CODE_DISABLE_SUBSTITUTION_RM_PROMPT:-1}"
  exec "$REAL_CLAUDE" --model "$mymodel" --dangerously-skip-permissions "$@"
else
  exec "$REAL_CLAUDE" --model "$mymodel" \
    --allowedTools "$_allowed_csv" \
    --disallowedTools "$_disallowed_csv" \
    "$@"
fi
