#!/usr/bin/env bash
# Codexに実装を委譲する薄いラッパー。
# 使い方: run.sh [--resume] <プロンプトファイル>   (プロンプトは "-" でstdin)
# 出力: Codexの最終メッセージ(要約)と git diff --stat のみ。詳細ログはClaudeに返さない。
set -euo pipefail

resume=0
if [ "${1:-}" = "--resume" ]; then resume=1; shift; fi
prompt_file="${1:?プロンプトファイルを指定}"

command -v codex >/dev/null || { echo "codex が見つかりません" >&2; exit 1; }
git rev-parse --git-dir >/dev/null 2>&1 || { echo "gitリポジトリ内で実行してください" >&2; exit 1; }

# 委譲前の状態を記録(Codexの変更だけをdiffで見分けるため)
if [ "$resume" = 0 ] && [ -n "$(git status --porcelain)" ]; then
  echo "警告: 作業ツリーがcleanではありません。Codexの変更と混ざります。" >&2
fi

out="$(mktemp -t codex-delegate.XXXXXX)"
log="$out.log"

if [ "$resume" = 1 ]; then
  codex exec resume --last -c 'sandbox_mode="workspace-write"' -o "$out" - <"$prompt_file" >"$log" 2>&1 || true
else
  codex exec -s workspace-write -o "$out" - <"$prompt_file" >"$log" 2>&1 || true
fi

echo "=== Codex最終メッセージ ==="
if [ -s "$out" ]; then /bin/cat "$out"; else echo "(出力なし。ログ: $log)"; fi
echo
echo "=== git diff --stat ==="
git status --short
git diff --stat
echo
echo "ログ: $log"
