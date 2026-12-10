# Claude Code

Documentation for Claude Code, an AI-powered development tool integrated into this workflow.

## Overview

Claude Code provides AI-assisted development capabilities for code generation, analysis, and problem-solving. This setup supports multiple inference backends: a **native claude.ai login** (`claude /login`), **AWS Bedrock**, **Microsoft Azure AI Foundry**, or a **local LLM** endpoint.

!!! warning "Prerequisites: Shell Environment Required"
    Claude Code depends on a properly configured shell environment with git and GitHub working correctly. Before installing Claude Code, ensure your shell is set up properly. If you need help with shell configuration, SSH keys, or Git setup, see our **[Shell Setup Guide](../../shell/index.md)** for automated configuration.

## Setup

### 1. Configure AWS Credentials and Region

Add your AWS credentials to `~/.aws/credentials`:

```ini
[bedrock]
aws_access_key_id = XXXXXXXXXXX
aws_secret_access_key = YYYYYYYYYYYYYYYYY
```

Add the Bedrock profile to `~/.aws/config`:

```ini
[profile bedrock]
region = us-west-2
```

**Where do I get these credentials?** You have two options:

- **From your sysadmin** — If you are in a managed environment (university, company), ask your AWS administrator to create a Bedrock-scoped IAM user for you and send you the access key and secret.
- **Create them yourself** — If you have access to the AWS Console, use the [Bedrock user setup script](../../clouds/aws/index.md#quick-start-create-a-bedrock-user-via-cloudshell) to create a `bedrock-<yourname>` IAM user in under a minute via AWS CloudShell. The script outputs a ready-to-paste credentials block.

See the [AWS Clouds section](../../clouds/aws/index.md) for full details on credential management, profile isolation, and IAM policy best practices.

### 2. Install Claude Code

Install Claude Code using the official binary installer:

```bash
curl -fsSL https://claude.ai/install.sh | bash -s latest
```

!!! note "Having issues?"
    If this installation doesn't work for some reason, see the [legacy npm-based installation](#alternative-npm-based-installation-legacy) at the end of this guide.

### 3. Install Claude Code Wrapper

Install the wrapper script that provides easy model switching and proper permission handling:

```bash
curl -fsSL "https://raw.githubusercontent.com/dirkpetersen/dok/main/scripts/claude-wrapper.sh?`date +%s`" | bash
```

This wrapper script will:
- Automatically find your Claude Code installation
- Install itself to `~/bin/claude-wrapper.sh`
- Create a symlink `~/bin/claude` pointing to the wrapper
- Auto-detect the active backend (Bedrock, Foundry, or local LLM)
- Enable easy model switching (haiku/sonnet/opus)
- Apply a safe tool allowlist by default; full permissions via `~/.claude/yolo-mode`

??? info "View script contents"
    ```bash linenums="1"
    --8<-- "scripts/claude-wrapper.sh"
    ```

### 4. Test Claude Code

Create a test project and launch Claude Code:

```bash
# Create a test directory
mkdir -p ~/test-project
cd ~/test-project
git init

# Launch Claude Code with the default Sonnet model
claude
```

!!! note "First Time Setup: Reload Shell if Needed"
    If `~/bin` was not already in your PATH before running the wrapper installation, you'll need to reload your shell first:

    ```bash
    . ~/.bashrc   # For Bash
    . ~/.zshrc    # For Zsh
    ```

    You can check if reload is needed by running: `echo $PATH | grep -q "$HOME/bin" && echo "Ready!" || echo "Please reload shell"`

When Claude Code launches for the first time, it will:
1. Ask for your SSH keychain passphrase (cached for 4 hours)
2. Initialize the Claude Code environment
3. Start the interactive session in the git repository

### 4. (Optional) Using a Local LLM with --local Flag

If you have a local LLM endpoint available, you can use the `--local` flag to bypass AWS Bedrock and connect to your local server.

Set the variables and run once — the wrapper will offer to save them to `~/.claude/claudelocalrc`:

```bash
export LOCAL_ANTHROPIC_BASE_URL="http://llm.dev-ai.university.edu/cc/v1"

# Optionally set model names (defaults to whatever the endpoint provides)
export LOCAL_ANTHROPIC_DEFAULT_HAIKU_MODEL="hc/glm-4.7"
export LOCAL_ANTHROPIC_DEFAULT_SONNET_MODEL="hc/glm-4.7"
export LOCAL_ANTHROPIC_DEFAULT_OPUS_MODEL="hc/glm-4.7"
export LOCAL_ANTHROPIC_DEFAULT_FABLE_MODEL="hc/glm-4.7"

claude --local
```

On first use the wrapper prompts:

```
Local LLM vars are set but ~/.claude/claudelocalrc does not exist.
Save these settings to ~/.claude/claudelocalrc for future sessions? (Y/n):
```

After saving, every subsequent launch sources `~/.claude/claudelocalrc` automatically and shows:

```
Reading ~/.claude/claudelocalrc, Local Model: hc/glm-4.7, URL: http://llm.dev-ai.university.edu/cc/v1
```

**Environment Variables:**

- `LOCAL_ANTHROPIC_BASE_URL` (required): URL to your local LLM endpoint
- `LOCAL_ANTHROPIC_DEFAULT_HAIKU_MODEL` (optional): Model name for fast inference
- `LOCAL_ANTHROPIC_DEFAULT_SONNET_MODEL` (optional): Model name for balanced inference
- `LOCAL_ANTHROPIC_DEFAULT_OPUS_MODEL` (optional): Model name for maximum capability

!!! note "Using --local without setting LOCAL_ANTHROPIC_BASE_URL"
    If you run `claude --local` without setting `LOCAL_ANTHROPIC_BASE_URL`, you'll see an error message with setup instructions.

### 5. (Optional) Using Microsoft Azure AI Foundry Instead of AWS Bedrock

If you have access to Azure AI Foundry, you can use it as a drop-in replacement for AWS Bedrock — no AWS credentials required.

Set the variables and run once — the wrapper will offer to save them to `~/.azure/clauderc`:

```bash
export CLAUDE_CODE_USE_FOUNDRY=1
export ANTHROPIC_FOUNDRY_BASE_URL="https://<your-endpoint>.services.ai.azure.com/..."
export ANTHROPIC_FOUNDRY_API_KEY="<your-foundry-api-key>"

claude
```

On first use the wrapper prompts:

```
Azure Foundry vars are set but ~/.azure/clauderc does not exist.
Save these settings to ~/.azure/clauderc for future sessions? (Y/n):
```

After saving, every subsequent launch sources `~/.azure/clauderc` automatically and shows:

```
Reading ~/.azure/clauderc, Foundry Model: claude-haiku-5-5, URL: https://<your-endpoint>.services.ai.azure.com/...
```

When `CLAUDE_CODE_USE_FOUNDRY=1` is active, model defaults switch to plain Anthropic model names (no Bedrock prefixes):

| Alias  | Default model       |
|--------|---------------------|
| haiku  | `claude-haiku-5-5`  |
| sonnet | `claude-sonnet-5-5` |
| opus   | `claude-opus-5-5`   |
| fable  | `claude-fable-5-2`  |

You can override any of these by adding them to `~/.azure/clauderc`:

```bash
export ANTHROPIC_DEFAULT_OPUS_MODEL="claude-opus-5-5"
export ANTHROPIC_DEFAULT_FABLE_MODEL="claude-fable-5-2"
export ANTHROPIC_DEFAULT_SONNET_MODEL="claude-sonnet-5-5"
```

!!! warning "Both Foundry variables must be set"
    If `CLAUDE_CODE_USE_FOUNDRY=1` (or `--az`) is active but either `ANTHROPIC_FOUNDRY_BASE_URL` or `ANTHROPIC_FOUNDRY_API_KEY` is missing, the wrapper exits immediately with an error listing exactly which variable needs to be set.

**Backend priority** (highest to lowest):

1. `--local` flag (always wins)
2. `ANTHROPIC_BASE_URL` already set in environment
3. Native claude.ai login (token in `~/.claude/.credentials.json` from `claude /login`)
4. Expired or logged-out native login → interactive re-login prompt (see below)
5. `CLAUDE_CODE_USE_FOUNDRY=1`
6. AWS Bedrock profile in `~/.aws/config`

Management subcommands go straight to Claude Code, with no backend needed: `claude mcp`, `claude plugin`, `claude doctor`, `claude agents` and the other built-in subcommands. Only `claude update` and `claude default` are handled by the wrapper.

The `--aws`, `--az`, and `--claudeai` flags are *forcing overrides*: they take priority over native login and over each other (only one may be used per run). Use them to pick a specific backend per run — for example to switch between a personal claude.ai account and a work Azure/AWS account:

- `claude --aws` — force AWS Bedrock even when logged in or when Foundry is configured.
- `claude --az` — force Azure AI Foundry even when logged in. Requires `ANTHROPIC_FOUNDRY_BASE_URL` and `ANTHROPIC_FOUNDRY_API_KEY` (normally loaded from `~/.azure/clauderc`).
- `claude --claudeai` (alias `--native`) — force the claude.ai login even when Foundry or a Bedrock profile is configured. Errors out if no valid login is found.

None of these three flags can be combined with each other or with `--local`.

**Expired or logged-out claude.ai login**: the claude.ai access token is short-lived and lapses several times a day — the wrapper treats that as still logged in and lets Claude Code silently refresh it behind the scenes, as long as the longer-lived refresh token is still valid.

The wrapper only steps in when there is no usable login at all — the refresh token is stale too, or you ran `claude auth logout`. If you have signed in to claude.ai on this machine before and the session is interactive, it asks:

```
You have signed in to claude.ai on this machine before, but there is no valid login now.
Log in to claude.ai again? (Y/n/never):
```

- **Y** (or Enter) runs `claude auth login` and uses the claude.ai login if it succeeds.
- **n** skips just this run; you are asked again next time.
- **never** records `WRAPPER_CLAUDEAI_PROMPT=0` and stops asking for good. Re-enable with `claude default claudeai` (or disable later with `claude default noclaudeai`).

Non-interactive runs (CI, pipes — no tty) never prompt and fall through to Foundry/Bedrock silently.

Because `claude auth logout` deletes `~/.claude/.credentials.json` *and* clears Claude Code's own account residue, a logged-out user leaves nothing on disk to key off. The wrapper therefore writes its own sticky marker `WRAPPER_CLAUDEAI_SEEN=1` to `~/.claude/claude-wrapper.env` the first time it sees a native login — that marker is what keeps the prompt appearing after a logout, so you are never silently switched to a work Foundry/Bedrock account. Users who have never used claude.ai here are never prompted.

### 6. (Optional) Using Claude Code Natively on Windows via PowerShell

If you are running Claude Code directly on Windows (not inside WSL), configure the required environment variables in your PowerShell profile so they are set automatically in every session.

First, check whether the profile file exists — on a fresh Windows install it often does not:

```powershell
Test-Path $PROFILE.CurrentUserAllHosts
```

If it returns `False`, create it (run PowerShell **as Administrator** once):

```powershell
New-Item -Path $PROFILE.CurrentUserAllHosts -ItemType File -Force
```

Then open it in an editor:

```powershell
notepad $PROFILE.CurrentUserAllHosts
```

#### Managing both backends in one profile

The recommended approach is to keep both backend configurations in your profile and comment out whichever one is not active. To switch backends, swap which block is commented out and reload the profile.

```powershell
# My PowerShell-only environment variables
# ─────────────────────────────────────────
# Switch backends by commenting/uncommenting the relevant block,
# then reload with: . $PROFILE.CurrentUserAllHosts

# ── Option A: AWS Bedrock ──────────────────────────────────────
# $env:CLAUDE_CODE_USE_BEDROCK               = 1
# $env:CLAUDE_CODE_USE_FOUNDRY               = 0
# $env:AWS_REGION                            = "us-west-2"
# $env:AWS_PROFILE                           = "bedrock"
# $env:ANTHROPIC_SMALL_FAST_MODEL_AWS_REGION = $env:AWS_REGION
# $env:ANTHROPIC_DEFAULT_OPUS_MODEL          = "global.anthropic.claude-opus-5-5"
# $env:ANTHROPIC_DEFAULT_FABLE_MODEL         = "global.anthropic.claude-fable-5-2"
# $env:ANTHROPIC_DEFAULT_SONNET_MODEL        = "global.anthropic.claude-sonnet-5-5"

# ── Option B: Azure AI Foundry ────────────────────────────────
$env:CLAUDE_CODE_USE_FOUNDRY        = 1
$env:CLAUDE_CODE_USE_BEDROCK        = 0
$env:ANTHROPIC_FOUNDRY_BASE_URL     = "https://xxxxxxxxxxxx.azure-api.net/anthropic"
$env:ANTHROPIC_FOUNDRY_API_KEY      = "xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx"
$env:ANTHROPIC_DEFAULT_OPUS_MODEL   = "claude-opus-5-5"
$env:ANTHROPIC_DEFAULT_FABLE_MODEL  = "claude-fable-5-2"
$env:ANTHROPIC_DEFAULT_SONNET_MODEL = "claude-sonnet-5-5"
```

**AWS Bedrock notes**: credentials must also be present in `~\.aws\credentials` under a `[bedrock]` profile (see step 1). The PowerShell variables handle region and model selection; the credentials file handles authentication.

**Azure AI Foundry notes**: replace the URL and API key with the values from your Azure AI Foundry deployment. No `~\.aws\credentials` file is needed.

#### Switching backends

```powershell
# 1. Open the profile
notepad $PROFILE.CurrentUserAllHosts

# 2. Comment out the active block, uncomment the other

# 3. Reload without restarting the terminal
. $PROFILE.CurrentUserAllHosts
```

#### Installing Claude Code on Windows

Install Claude Code via npm (requires Node.js):

```powershell
npm install -g @anthropic-ai/claude-code
```

Then run it from any directory that contains a git repo:

```powershell
cd C:\Users\you\gh\myproject
claude
```

!!! note "WSL users"
    If you are running Claude Code inside WSL, use the Linux-based setup in steps 1–5 above. The PowerShell profile approach is only needed when running `claude` natively from a Windows terminal. For a one-command WSL appliance setup, see the [WSL Coding Appliance](../../shell/wsl/index.md#wsl-coding-appliance-kanna-code) guide.

## Important: Git Repository Requirement

**Claude Code must always be initialized inside a git repository.** This is a requirement for the tool to function properly.

### Setting Up a Git Repository

You have two options:

#### Option 1: Create a Local Repository

```bash
mkdir my-project
cd my-project
git init
```

Then run Claude Code inside this directory:

```bash
claude
```

#### Option 2: Create a Repository on GitHub

1. Visit [github.com/new](https://github.com/new) to create a new repository
2. Clone it to your local machine using SSH:

```bash
git clone git@github.com:YOUR_USERNAME/my-project.git
cd my-project
```

!!! note "SSH vs HTTPS"
    This example uses SSH for secure authentication. SSH requires setting up an SSH key pair. See the [SSH setup guide](../../shell/ssh/index.md) for detailed instructions on generating and configuring SSH keys for GitHub.

3. Run Claude Code:

```bash
claude
```

## Model Comparison

Understanding the differences between the three available models helps you choose the right tool for each task:

| Aspect | Haiku | Sonnet | Opus |
|--------|-------|--------|------|
| **Speed** | ⚡ Fast | ⚡⚡ Medium | 🐌 Slow |
| **Cost** | 💰 $1.00/MTok | 💰💰 $3.00/MTok | 💰💰💰 $5.00/MTok |
| **Performance** | Excellent | Very Good | Superior |
| **Complex Tasks** | ⭐⭐⭐ Medium | ⭐⭐⭐⭐ High | ⭐⭐⭐⭐⭐ Excellent |
| **Coding Skills** | ⭐⭐⭐⭐ High | ⭐⭐⭐⭐⭐ Excellent | ⭐⭐⭐⭐⭐ Excellent |

### 1M Context Window by Backend

The wrapper automatically appends the `[1m]` suffix (1M-token context window) to the model ID where it is available. Which models get it depends on the active backend:

| Backend | Sonnet | Opus | Fable |
|---------|--------|------|-------|
| **AWS Bedrock** | `[1m]` | `[1m]` | `[1m]` |
| **Azure AI Foundry** (`--az` / `CLAUDE_CODE_USE_FOUNDRY=1`) | `[1m]` | `[1m]` | `[1m]` |
| **Native claude.ai login** (`claude /login`) | — (not included in plan) | `[1m]` | `[1m]` |
| **Local LLM / custom `ANTHROPIC_BASE_URL`** | — | — | — |

Notes:

- The suffix is baked into the exported `ANTHROPIC_DEFAULT_SONNET_MODEL`, `ANTHROPIC_DEFAULT_OPUS_MODEL`, and `ANTHROPIC_DEFAULT_FABLE_MODEL` variables, so models selected inside Claude Code (e.g. via `/model`) also resolve to the 1M variants.
- If you export one of these variables yourself with a `[1m]` suffix already present, the wrapper will not add it twice.
- Haiku never uses `[1m]`.
- The legacy aliases `sonnet-1m` and `opus-1m` are still accepted and resolve to the same models as `sonnet` and `opus`.
- Sonnet on a native claude.ai login stays on the standard 200k window because the 1M context is not included in claude.ai plans.

## Usage

### Default (Sonnet - Balanced)

Run Claude Code with the default Sonnet model for most development work. Use `claude default <model>` to change the default:

```bash
claude /path/to/project
```

**Best for:**
- Complex feature development
- Detailed code analysis
- Medium-complexity problems
- Good balance of speed and capability

### Haiku (Fast)

Run with the fast Haiku model for quick fixes and simple tasks:

```bash
claude haiku /path/to/project
```

**Best for:**
- Quick bug fixes
- Simple code generation
- Refactoring small sections
- Cost-conscious tasks

### Opus (Most Capable)

Run with the most capable Opus model for challenging problems:

```bash
claude opus /path/to/project
```

**Best for:**
- Difficult architectural decisions
- Complex problem-solving
- Full-project analysis
- Maximum capability required

### Debugging Wrapper Configuration (--wdebug)

Use `--wdebug` to inspect all environment variables set by the wrapper and the exact command that will be passed to Claude Code, before committing to running it:

```bash
claude --wdebug
claude --wdebug sonnet
claude --wdebug opus --resume
```

The flag can appear anywhere in the argument list. It prints a summary to stderr, then prompts:

```
=== claude-wrapper debug ===

Environment variables set by wrapper:
  ANTHROPIC_MODEL=global.anthropic.claude-sonnet-5-5[1m]
  ANTHROPIC_DEFAULT_HAIKU_MODEL=global.anthropic.claude-haiku-5-5
  ANTHROPIC_DEFAULT_SONNET_MODEL=global.anthropic.claude-sonnet-5-5[1m]
  ANTHROPIC_DEFAULT_OPUS_MODEL=global.anthropic.claude-opus-5-5[1m]
  ANTHROPIC_DEFAULT_FABLE_MODEL=global.anthropic.claude-fable-5-2[1m]
  ANTHROPIC_SMALL_FAST_MODEL=global.anthropic.claude-haiku-5-5
  CLAUDE_CODE_USE_BEDROCK=1
  AWS_DEFAULT_REGION=us-west-2
  AWS_PROFILE=bedrock

Command: /home/user/.local/bin/claude --model global.anthropic.claude-sonnet-5-5[1m] --allowedTools <list> --disallowedTools <list>

Execute Claude Code now? (y/n):
```

Answering `y` launches Claude Code; anything else exits without running it. This is especially useful when troubleshooting model selection, local LLM routing, or Bedrock credential issues.

## Configuration Notes

- **Inference Backend**: native claude.ai login (`claude /login`), AWS Bedrock, Azure AI Foundry (`CLAUDE_CODE_USE_FOUNDRY=1`), or local LLM (`--local`). Force a specific cloud backend per run with `--aws` (Bedrock) or `--az` (Foundry).
- **Permissions**: By default the wrapper uses `--allowedTools` / `--disallowedTools` to allow a broad but safe set of commands. To grant full unrestricted permissions:
  ```bash
  claude default yolo     # enables --dangerously-skip-permissions (with IS_SANDBOX=1 and the rm-prompt opt-outs)
  claude default noyolo   # reverts to allowedTools mode
  ```
- **Model Selection**: Easy switching between Haiku (fast), Sonnet (balanced), Opus (capable), and Fable (most capable); see the [1M context matrix](#1m-context-window-by-backend) for which variants each backend uses
- **Debug Mode**: Use `--wdebug` to inspect environment variables and the final command before execution

## Secure Setup: Sandboxed Claude Code with Bubblewrap

For maximum security when working with sensitive projects, you can run Claude Code in an isolated sandbox using bubblewrap (bwrap). This approach protects your AWS credentials and SSH keys by:

- Limiting AWS credentials to only the Bedrock profile (not your entire credentials file)
- Making SSH keys available read-only for authentication without exposing private keys
- Creating temporary in-memory filesystems for sensitive data that are wiped when the session ends

### Prerequisites

Install bubblewrap on your system:

```bash
# Ubuntu/Debian
sudo apt-get install bubblewrap

# macOS (via Homebrew)
brew install bubblewrap

# Fedora/RHEL
sudo dnf install bubblewrap
```

### Setup Steps

**1. Extract Bedrock credentials to a separate file:**

```bash
grep -F -A 2 '[bedrock]' ~/.aws/credentials > ~/.aws/credentials.bedrock
```

This creates a minimal credentials file containing only your Bedrock profile.

**2. Run Claude Code in sandbox:**

```bash
bwrap \
  --bind / / \
  --tmpfs ~/.ssh \
  --bind ~/.ssh/known_hosts ~/.ssh/known_hosts \
  --bind ~/.ssh/config ~/.ssh/config \
  --tmpfs ~/.aws \
  --bind ~/.aws/credentials.bedrock ~/.aws/credentials \
  --bind ~/.aws/config ~/.aws/config \
  --dev /dev \
  --proc /proc \
  claude
```

### How It Works

- `--bind / /` - Bind the entire filesystem as read-only
- `--tmpfs ~/.ssh` - Create an in-memory temporary filesystem for SSH (sensitive keys stay in agent memory)
- `--bind ~/.ssh/known_hosts` - Mount only the known hosts file (no private keys)
- `--bind ~/.aws/credentials.bedrock ~/.aws/credentials` - Mount only Bedrock credentials, not your full credentials file
- `--tmpfs ~/.aws` - Create in-memory temporary filesystem for AWS config
- `--dev /dev --proc /proc` - Provide necessary system interfaces

### Security Benefits

✅ **Limited AWS Credentials** - Claude Code only sees the Bedrock profile, not other AWS account credentials
✅ **SSH Key Protection** - Private keys remain in ssh-agent; Claude Code only accesses known hosts
✅ **Temporary Storage** - Sensitive files exist only in RAM and are wiped when the sandbox exits
✅ **Filesystem Isolation** - Reduces risk of accidental credential leakage to untrusted projects

!!! note "Convenience vs Security Trade-off"
    This sandbox approach provides maximum security but requires more setup. For routine development with trusted projects, the standard setup is sufficient. Use sandboxing for sensitive work or unfamiliar codebases.

## Tips and Best Practices

- Use **Haiku** for quick fixes and simple tasks
- Use **Sonnet** for complex development and analysis
- Use **Opus** for challenging problems requiring maximum capability
- Ensure the correct backend is configured: AWS Bedrock (`~/.aws/config`), Foundry (`~/.azure/clauderc`), or local LLM (`~/.claude/claudelocalrc`)
- The wrapper auto-detects the active backend and applies the right model IDs and API settings
- Use `--wdebug` to troubleshoot configuration issues — it shows every env var set by the wrapper and the exact command before running
- Use `touch ~/.claude/yolo-mode` to enable full permissions; remove it to return to the safe allowedTools default

## Alternative: npm-based Installation (Legacy)

If the binary installer doesn't work or you prefer npm, follow these steps:

### Check and Install npm

Before installing Claude Code via npm, verify that npm is available and properly configured.

**Copy and paste this command into your terminal:**

```bash
curl -fsSL "https://raw.githubusercontent.com/dirkpetersen/dok/main/scripts/nodejs-install-check.sh?`date +%s`" | bash
```

??? info "View script contents"
    ```bash linenums="1"
    --8<-- "scripts/nodejs-install-check.sh"
    ```

This script will:

- Check if npm is installed
- Attempt to load nodejs module (for HPC systems)
- Install nvm and Node.js 24 if needed
- Configure npm to install global packages in your home directory
- Set up the correct PATH configuration

### Install Claude Code via npm

Once npm is set up, install Claude Code globally:

```bash
npm i -g @anthropic-ai/claude-code
```

!!! note "Legacy Method"
    This is a fallback if the primary binary installation doesn't work for you.

## Next: Complete Project Development Workflow

Ready to develop a full project with Claude Code? Follow the **[Claude Code Tutorial](tutorial.md)** for the complete step-by-step workflow using the recommended Haiku → Sonnet → Opus escalation strategy.
