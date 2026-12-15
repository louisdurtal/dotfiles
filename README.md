# dotfiles

Minimal, airgap-friendly remote host dotfiles managed with [chezmoi](https://www.chezmoi.io/).

## Design Principles
- **Zero runtime plugin managers:** Zsh (`~/.local/share/zsh-plugins/`) and Vim (`~/.vim/pack/vendor/start/`) plugins are pinned in `plugins.lock` and vendored directly into the repo via `./scripts/update-plugins.sh`.
- **Airgap-ready:** GitHub Actions builds standalone `dotfiles-linux-{amd64,arm64}-<short-sha>.tgz` releases bundling `chezmoi`, `starship`, `uv`, `fq`, `dasel`, all vendored plugins, and a standalone `install-offline.sh`.
- **Monochrome & fast:** Vi-mode Zsh (`zsh-vi-mode` + `zsh-history-substring-search` + `zsh-autopair`), 2-line Starship prompt with transient output compaction, minimal non-GUI Vim (`syntax off`, Doom-style `<Space>` bindings, guarded `.editorconfig`), `tmux`, PostgreSQL/MySQL/SQLite CLI defaults, and POSIX backup helpers (`bcp`, `bmv`, `brv`).

## Quick Start

### Online Host (with `chezmoi` installed)
```sh
chezmoi init --apply https://github.com/louisdurtal/dotfiles.git
```

### Airgapped / Offline Host (from Release Tarball)
```sh
tar -xzf dotfiles-linux-amd64-<sha>.tgz
cd dotfiles-linux-amd64-<sha>
./install-offline.sh
```

## Maintainer Workflow

```sh
# 1. Populate or bump vendored Zsh + Vim plugins (updates plugins.lock)
./scripts/update-plugins.sh            # fetch pinned commits (or resolve UNPINNED)
./scripts/update-plugins.sh --refresh  # advance all plugins to latest tracked ref

# 2. Run local checks (syntax, shellcheck, bcp/bmv/brv tests)
./scripts/test-dotfiles.sh

# 3. Build an offline release bundle locally
./scripts/build-offline-bundle.sh linux amd64
```
