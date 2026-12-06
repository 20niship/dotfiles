# dotfilesをホームディレクトリにリンクする

# current dir
DOTFILES_DIR=$(cd $(dirname $0); pwd)
PY=$(command -v python3 || command -v python)

for file in .zshrc .gitignore .tmux.conf .clang-format .bashrc .wezterm.lua
do
  rm -rf $HOME/$file
  ln -s $DOTFILES_DIR/$file $HOME/$file
done

mkdir -p ~/.config/nvim
rm -rf ~/.config/nvim/init.vim
ln -s $DOTFILES_DIR/init.vim ~/.config/nvim/init.vim

# herdr 設定ファイル
mkdir -p ~/.config/herdr
rm -f ~/.config/herdr/config.toml
ln -s $DOTFILES_DIR/herdr/config.toml ~/.config/herdr/config.toml
# 質問(許可/プラン承認)中は background agent 待ちより blocked(赤) を優先する検出ルール
mkdir -p ~/.config/herdr/agent-detection
rm -f ~/.config/herdr/agent-detection/claude.toml
ln -s $DOTFILES_DIR/herdr/agent-detection/claude.toml ~/.config/herdr/agent-detection/claude.toml

# herdr サーバーが起動中なら設定を自動反映する
if command -v herdr >/dev/null 2>&1 && herdr status server >/dev/null 2>&1; then
  herdr server reload-config >/dev/null 2>&1
fi

# herdr 再起動/PC再起動後に claude/codex のセッションを自動復元するため、公式integrationを入れる
if command -v herdr >/dev/null 2>&1; then
  herdr integration install claude >/dev/null 2>&1
  herdr integration install codex >/dev/null 2>&1
fi

# herdr の常駐スクリプトを登録する (macOS: LaunchAgent / Linux: systemd --user)
register_daemon() {
  local name=$1 script=$DOTFILES_DIR/herdr/$1.sh
  chmod +x "$script"
  if [ "$(uname)" = "Darwin" ]; then
    local plist=~/Library/LaunchAgents/dev.herdr.$name.plist
    mkdir -p ~/Library/LaunchAgents
    cat > "$plist" <<PLIST_EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>dev.herdr.$name</string>
  <key>ProgramArguments</key>
  <array>
    <string>/bin/bash</string>
    <string>$script</string>
  </array>
  <key>RunAtLoad</key>
  <true/>
  <key>KeepAlive</key>
  <true/>
  <key>StandardOutPath</key>
  <string>$HOME/.config/herdr/$name.log</string>
  <key>StandardErrorPath</key>
  <string>$HOME/.config/herdr/$name.log</string>
</dict>
</plist>
PLIST_EOF
    launchctl bootout gui/$(id -u) "$plist" >/dev/null 2>&1
    launchctl bootstrap gui/$(id -u) "$plist" >/dev/null 2>&1
  elif command -v systemctl >/dev/null 2>&1; then
    mkdir -p ~/.config/systemd/user
    cat > ~/.config/systemd/user/dev.herdr.$name.service <<UNIT_EOF
[Unit]
Description=herdr $name

[Service]
ExecStart=/bin/bash $script
Restart=always

[Install]
WantedBy=default.target
UNIT_EOF
    systemctl --user daemon-reload
    systemctl --user enable dev.herdr.$name.service >/dev/null 2>&1
    systemctl --user restart dev.herdr.$name.service
  else
    echo "launchd/systemd が無いため $name の常駐登録をスキップしました" >&2
  fi
}
register_daemon auto-rename-tabs
register_daemon ai-agent-monitoring
register_daemon sidebar-icons

# tmux plugin manager (tpm) を必要に応じてインストール
if [ ! -d ~/.tmux/plugins/tpm ]; then
  git clone https://github.com/tmux-plugins/tpm ~/.tmux/plugins/tpm
fi

# Claude Code プラグイン (ponytail / caveman) をインストール
if command -v claude >/dev/null 2>&1; then
  claude plugin marketplace add DietrichGebert/ponytail
  claude plugin install ponytail@ponytail
  claude plugin marketplace add JuliusBrussee/caveman
  claude plugin install caveman@caveman
fi

# Claude Code ステータスラインセットアップ
mkdir -p ~/.claude
rm -f ~/.claude/statusline-command.sh
ln -s $DOTFILES_DIR/claude/statusline-command.sh ~/.claude/statusline-command.sh

# Claude Code 通知スクリプト
rm -f ~/.claude/notify.sh
ln -s $DOTFILES_DIR/claude/notify.sh ~/.claude/notify.sh
chmod +x $DOTFILES_DIR/claude/notify.sh

# Claude Code CLAUDE.md
rm -f ~/.claude/CLAUDE.md
ln -s $DOTFILES_DIR/claude/CLAUDE.md ~/.claude/CLAUDE.md

# Claude Code フックスクリプト
mkdir -p ~/.claude/hooks
for hook in $DOTFILES_DIR/claude/hooks/*
do
  hookname=$(basename $hook)
  rm -f ~/.claude/hooks/$hookname
  ln -s $hook ~/.claude/hooks/$hookname
  chmod +x $hook
done

# Claude Code スキル
mkdir -p ~/.claude/skills
for skill in $DOTFILES_DIR/claude/skills/*
do
  skillname=$(basename $skill)
  rm -rf ~/.claude/skills/$skillname
  ln -s $skill ~/.claude/skills/$skillname
done

# opencode 設定ファイル
mkdir -p ~/.config/opencode
/bin/rm -f ~/.config/opencode/opencode.json
ln -s $DOTFILES_DIR/opencode/opencode.json ~/.config/opencode/opencode.json

# opencode スキル (caveman)
mkdir -p ~/.config/opencode/skills
for skill in $DOTFILES_DIR/opencode/skills/*
do
  skillname=$(basename $skill)
  /bin/rm -rf ~/.config/opencode/skills/$skillname
  ln -s $skill ~/.config/opencode/skills/$skillname
done

# UsageBar (macOS メニューバーの使用率表示) をビルド・登録する
if [ "$(uname)" = "Darwin" ]; then
  bash $DOTFILES_DIR/usagebar/install.sh || echo "UsageBar のインストールに失敗しました" >&2
fi

# ステータスライン設定を settings.json にマージ
if ! [ -f ~/.claude/settings.json ]; then
  echo '{}' > ~/.claude/settings.json
fi

if [ -z "$PY" ]; then
  echo "python/python3が見つからないためsettings.jsonのマージをスキップしました" >&2
  exit 0
fi

"$PY" -c "
import json, sys

settings_path = '$HOME/.claude/settings.json'
hooks_path = '$DOTFILES_DIR/claude/hooks-notification.json'
perms_path = '$DOTFILES_DIR/claude/permissions.json'

with open(settings_path) as f:
    settings = json.load(f)

# statusLine 設定
settings['statusLine'] = {
    'type': 'command',
    'command': 'bash "$HOME/.claude/statusline-command.sh"'
}

# 通知フック設定をマージ (deep merge)
with open(hooks_path) as f:
    hooks = json.load(f)
for key, val in hooks.items():
    if key in settings and isinstance(settings[key], dict) and isinstance(val, dict):
        settings[key].update(val)
    else:
        settings[key] = val

# 権限設定をマージ (重複排除しながら allow リストをマージ)
with open(perms_path) as f:
    perms = json.load(f)
existing_allow = settings.get('permissions', {}).get('allow', [])
new_allow = perms.get('permissions', {}).get('allow', [])
merged = sorted(set(existing_allow + new_allow))
settings.setdefault('permissions', {})['allow'] = merged

with open(settings_path, 'w') as f:
    json.dump(settings, f, indent=2, ensure_ascii=False)
    f.write('\n')
"

