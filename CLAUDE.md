# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

This is a documentation site that provides comprehensive guides for development environment setup, cloud platforms, and AI-assisted development workflows. The site is built with [Zensical](https://zensical.org/), the successor of Material for MkDocs. Zensical reads `mkdocs.yml` directly. The theme uses the `classic` variant (the Material for MkDocs look) with Oregon State University colors from `docs/stylesheets/osu-colors.css`; the default `modern` variant breaks those colors (white header text on a light header). The site is automatically deployed to GitHub Pages at `https://dirkpetersen.github.io/dok`.

## Architecture

### Documentation Structure

The repository follows the standard MkDocs/Zensical structure with organized topic sections:

- `docs/` - All markdown documentation files organized by topic
  - `shell/` - Shell configuration (basic, SSH, Git, WSL)
  - `code-pasting/` - AI-assisted development workflow (Claude Code, GitHub, Markdown, Python)
  - `clouds/` - Cloud platform guides (AWS, Azure, GCP)
  - `nvidia/` - GPU and CUDA configuration
  - `software/` - Software reference dictionary
  - `tutorials/` - Step-by-step guides
- `scripts/` - Utility scripts referenced in documentation
  - `dev-station-install.sh` - One-stop installer for development workstation (shell-setup, claude-wrapper, nodejs, AWS CLI)
  - `claude-wrapper.sh` - Multi-backend wrapper for Claude Code (Bedrock / Azure AI Foundry / native claude.ai / local) with model switching
  - `shell-setup.sh` - Comprehensive shell and SSH setup automation
  - `aws-bedrock-user.sh` - Creates a least-privilege IAM user for Bedrock access; run in AWS CloudShell, outputs paste-ready credentials
  - `setup-wsl-claude-kanna.ps1` - Windows PowerShell bootstrap: installs WSL2 + Ubuntu, runs dev-station-install.sh, installs Bun + kanna-code
  - `nodejs-install-check.sh` - Node.js installation verification
  - `python-build-standalone-install.sh` - Python Build Standalone installer
  - `vim-wrapper.sh` - Simple vim editor wrapper with easy-edit mode (double-escape to save/quit)
- `.github/workflows/` - GitHub Actions automation
  - `deploy.yml` - Builds and deploys documentation to GitHub Pages
  - `issue-auto-fix.yml` - Triggered on new issues, runs Claude Code to analyze and fix problems
- `mkdocs.yml` - Site configuration with navigation structure

### Key Scripts

The scripts directory contains production-ready automation tools documented in the site:

1. **dev-station-install.sh**: One-stop installer that sets up a complete development workstation. Installs shell-setup.sh (light mode by default), claude-wrapper.sh, Node.js, and AWS CLI. Detects OS/architecture (x86_64/aarch64) for AWS CLI installation. Uses Python's zipfile as fallback when unzip is unavailable (no root required). Supports `--full` flag for interactive shell-setup.

2. **claude-wrapper.sh**: Wraps the Claude Code CLI across four backends and self-installs to `~/bin/claude`. Backend is auto-detected — native `claude /login` (claude.ai OAuth) if present, else a `[bedrock]` profile in `~/.aws/config`, else Foundry via `~/.azure/clauderc` — and can be forced per-run with `--aws` (Bedrock), `--az` (Azure AI Foundry), or `--local` (`LOCAL_ANTHROPIC_BASE_URL`). Model switching accepts `haiku`/`sonnet`/`opus`/`fable` (plus legacy `-1m` aliases) anywhere in the args; on cloud backends Sonnet/Opus/Fable resolve to the 1M-context `[1m]` variants (no `[1m]` on native claude.ai logins). Persistent settings via `claude default <model>` and `claude default yolo|noyolo`. Every commit touching this file must bump `WRAPPER_VERSION` (see below).

3. **shell-setup.sh**: Idempotent setup script that configures a complete development environment including PATH, SSH keys with passphrases, GPG keys for Git signing, keychain for SSH key management, Vim configuration, and vim-wrapper installation. Supports `--light` mode for minimal automated setup (PATH, convenience settings, Vim with edr command, Git default branch only), `--force` mode with backups, and `--revert` to undo all changes.

4. **vim-wrapper.sh**: Simple vim wrapper that starts in insert mode and provides a double-escape (within 500ms) interface to save/quit without needing `:wq` or colon commands. Only prompts to save if changes were made. Installed as `~/bin/vim-wrapper` with symlink `~/bin/edr` for easy access.

## Common Commands

### Local Development

```bash
# Install Zensical in a virtual environment (Python 3.11 or newer)
python -m venv .venv
source .venv/bin/activate  # On Windows: .venv\Scripts\activate
pip install zensical==0.1.5   # same version as .github/workflows/deploy.yml

# Serve documentation locally with live reload at http://localhost:8000
zensical serve

# Build static site to site/ directory; --strict stops on broken links (CI uses it)
zensical build --clean --strict
```

Note: The `.venv` directory is gitignored. Zensical is in beta, so the version is pinned. Change it here and in the deploy workflow at the same time.

### Testing Scripts

```bash
# Test claude-wrapper.sh installation
./scripts/claude-wrapper.sh --install

# Run shell setup (interactive mode)
./scripts/shell-setup.sh

# Light mode - minimal automated setup (no credentials)
./scripts/shell-setup.sh --light

# Force reconfiguration with backups
./scripts/shell-setup.sh --force

# Revert all changes made by shell-setup.sh
./scripts/shell-setup.sh --revert
```

### Deployment

GitHub Actions automatically deploys to GitHub Pages on every push to main:
1. Sets up Python 3.12
2. Installs the pinned Zensical version
3. Runs `zensical build --clean --strict`
4. Deploys `site/` directory to gh-pages branch using peaceiris/actions-gh-pages@v3

Zensical has no `gh-deploy` command. To deploy, push to main.

### Automated Issue Resolution Workflow

GitHub Actions automatically resolves issues by triggering Claude Code to analyze, fix, and create pull requests:

**Triggers**:
- Automatic: New GitHub issue created
- Manual: Workflow dispatch with issue number parameter

**Workflow Steps**:
1. Sets up Node.js runner (modern LTS version)
2. Installs Claude Code globally via npm: `npm i -g @anthropic-ai/claude-code`
3. Configures AWS credentials from GitHub Secrets
4. Creates feature branch based on issue ID: `fix/issue-{issue_number}`
5. Builds a prompt that includes a SECURITY NOTICE instructing Claude to treat issue content as untrusted data (prompt injection protection), then pipes it to `claude --permission-mode acceptEdits`
6. Commits any file changes and creates a PR linked to the issue
7. Optionally auto-merges PR if `ISSUE_AUTO_FIX_MERGE=yes` is set

**Security notes**:
- The job declares explicit `permissions` (`contents: write`, `issues: write`, `pull-requests: write`) instead of relying on defaults
- Issue content is written to a temp file via `printf` (not inline shell interpolation) to avoid shell injection
- Claude runs with `--permission-mode acceptEdits` (not `--dangerously-skip-permissions`) so it can only edit files, not run arbitrary commands

**Configuration**:
- AWS Bedrock credentials must be stored as GitHub repository secrets:
  - `BEDROCK_AWS_ACCESS_KEY_ID`
  - `BEDROCK_AWS_SECRET_ACCESS_KEY`
- Model selection via repository variable:
  - `CLAUDE_FIX_MODEL` - Set to `opus`, `sonnet`, or `haiku` (default: `opus`)
- Auto-merge feature via repository variable:
  - `ISSUE_AUTO_FIX_MERGE` - Set to `yes` to enable automatic PR merging
- PAT token for PR operations (falls back to GITHUB_TOKEN):
  - `PAT_TOKEN` - Personal access token with repo permissions

**Security**:
- AWS credentials used only in GitHub Actions runners
- Pull requests reviewed before merge (unless auto-merge enabled)
- All operations logged and traceable to issue source
- Uses dynamic repository references for portability across forks

## Documentation Philosophy

This documentation follows a "Code Pasting" philosophy - writing clear, comprehensive requirements in Markdown that AI assistants like Claude Code can use to generate high-quality code. Key principles:

1. **Clear Requirements**: Documentation serves as both user guide and AI specification
2. **Security-First**: SSH keys require passphrases, proper AWS IAM profiles, least-privilege patterns
3. **Idempotent Scripts**: All automation scripts can be run repeatedly without breaking existing configurations
4. **Practical Examples**: Real-world configurations with explanations, not generic templates

## Working with Documentation

### Adding New Pages

1. Create markdown file in appropriate `docs/` subdirectory
2. Update navigation in `mkdocs.yml` under the `nav:` section — section index pages use an empty string key (`'': section/index.md`)
3. Follow existing page structure with clear headers and code examples
4. Use the Markdown extensions configured in mkdocs.yml (Zensical supports all of them):
   - Admonitions for notes/warnings
   - Code highlighting with line numbers
   - Task lists
   - Table of contents with permalinks
   - `pymdownx.snippets`: embed file contents inline using `--8<-- "path/to/file"` syntax (base path is repo root; `check_paths: true` means missing files cause build errors)

### Modifying Scripts

The scripts in `scripts/` are referenced and explained in the documentation:

- **claude-wrapper.sh** is documented in `docs/code-pasting/claude-code/index.md`
- **shell-setup.sh** is documented throughout `docs/shell/` sections

When modifying scripts:
1. Maintain backward compatibility
2. Update corresponding documentation pages
3. Test both interactive and force modes
4. Ensure logging and revert functionality works

**claude-wrapper.sh versioning**: Every commit that modifies `scripts/claude-wrapper.sh` must increment the `WRAPPER_VERSION` constant (e.g. `1.13` → `1.14`). The version follows simple incremental numbering with no semantic versioning.

### Style Guidelines

- Use descriptive headers with clear hierarchy
- Include command examples with expected output
- Explain the "why" behind configurations, not just the "what"
- Link to official documentation for external tools
- Use admonitions for warnings, tips, and important notes
- Keep security considerations prominent
