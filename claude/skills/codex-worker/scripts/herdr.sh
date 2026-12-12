#!/usr/bin/env bash
# herdr経由でCodexをsubagent的に起動・操作するヘルパー。
# 全worker共通の専用workspace「🤖 codex-workers」内に、親Claudeごとの専用タブを作り、workerはそのタブ内で分割して並べる。
#   herdr.sh spawn <name> <プロンプトファイル> [cwd]   worker起動+指示送信(即戻る)
#   herdr.sh send  <name> <テキスト>                   追加指示(ファイルパス指定推奨)
#   herdr.sh wait  <name> [timeout_ms]                 idle/done/blockedまでブロック(run_in_backgroundで使う)
#   herdr.sh status [name]                             状態一覧(JSON1行/worker)
#   herdr.sh read  <name> [lines]                      直近出力
#   herdr.sh close <name>                              ペインを閉じる(レビュー後)
set -euo pipefail
[ "${HERDR_ENV:-}" = 1 ] || { echo "herdr外です。scripts/run.sh を使ってください" >&2; exit 1; }
command -v jq >/dev/null || { echo "jq が必要" >&2; exit 1; }

state="${TMPDIR:-/tmp}/codex-herdr-${HERDR_PANE_ID//[^A-Za-z0-9]/_}.json"  # {tab, last, n}
agent() { echo "cx-$1"; }
WS_LABEL="🤖 codex-workers"  # 全worker共通のworkspace。通常作業のworkspaceと分けてサイドバーを見やすくする
# cwdがgit(worktree含む)なら、codex/claudeのtrustダイアログでworkerが止まらないよう事前登録する
trust_dir() {
  local d; d=$(cd "$1" && pwd -P) || return 0
  git -C "$d" rev-parse --git-dir >/dev/null 2>&1 || return 0
  local top main x t cc="$HOME/.claude.json" cx="$HOME/.codex/config.toml"
  top=$(git -C "$d" rev-parse --show-toplevel)
  main=$(cd "$d" && cd "$(git rev-parse --git-common-dir)/.." && pwd -P)  # worktreeの本体repo root(codexはここをtrust対象にする)
  mkdir -p "$(dirname "$cx")"; touch "$cx"
  for x in "$d" "$top" "$main"; do
    grep -qxF "[projects.\"$x\"]" "$cx" || printf '\n[projects."%s"]\ntrust_level = "trusted"\n' "$x" >>"$cx"
    if [ -f "$cc" ]; then
      t=$(mktemp) && jq --arg p "$x" '.projects[$p].hasTrustDialogAccepted=true' "$cc" >"$t" && /bin/cat "$t" >"$cc"
      /bin/rm -f "$t"
    fi
  done
}
cmd="${1:?subcommand}"; shift

case "$cmd" in
spawn)
  name="${1:?name}"; pf="$(cd "$(dirname "${2:?プロンプトファイル}")" && pwd)/$(basename "$2")"; cwd="${3:-$PWD}"
  [[ "$name" =~ ^[a-z][a-z0-9_-]{0,27}$ ]] || { echo "name は [a-z][a-z0-9_-]{0,27}" >&2; exit 1; }
  [ -f "$pf" ] || { echo "プロンプトなし: $pf" >&2; exit 1; }
  trust_dir "$cwd"
  label="🤖 codex:$name ← claude($HERDR_PANE_ID)"
  # 常に最後のペインを down 分割して縦 1 列にし、等高に揃える。ratio の下限が 0.1 なので 1 タブ 6 本まで、超えたら新しいタブ。
  tab=""; last=""; n=0
  if [ -f "$state" ]; then
    tab=$(jq -r .tab "$state"); last=$(jq -r .last "$state"); n=$(jq -r .n "$state")
    herdr tab get "$tab" >/dev/null 2>&1 && herdr pane get "$last" >/dev/null 2>&1 || { tab=""; n=0; }
    [ "$n" -ge 6 ] && { tab=""; n=0; }
  fi
  first=""
  if [ -z "$tab" ]; then
    # worker専用workspaceを共有し、サイドバーで通常作業と分離する(無ければ作成)
    ws=$(herdr workspace list | jq -r --arg l "$WS_LABEL" '.result.workspaces[]|select(.label==$l)|.workspace_id' | head -1)
    if [ -z "$ws" ]; then
      r=$(herdr workspace create --cwd "$cwd" --label "$WS_LABEL" --no-focus)
    else
      r=$(herdr tab create --workspace "$ws" --cwd "$cwd" --no-focus)
    fi
    tab=$(jq -r .result.tab.tab_id <<<"$r"); pane=$(jq -r .result.root_pane.pane_id <<<"$r"); n=0; first=$pane
    herdr tab rename "$tab" "codex ($HERDR_PANE_ID)" >/dev/null || true
  else
    pane=$(herdr pane split "$last" --direction down --cwd "$cwd" --no-focus | jq -r .result.pane.pane_id)
    first=$(jq -r '.first // empty' "$state")
  fi
  herdr pane rename "$pane" "$label" >/dev/null
  jq -n --arg tab "$tab" --arg last "$pane" --arg first "${first:-$pane}" --argjson n $((n+1)) '{tab:$tab,last:$last,first:$first,n:$n}' >"$state"
  "$(dirname "$0")/rebalance.sh" "${first:-$pane}" || true
  # シェル起動前はagent_pane_busyになるためリトライ。更新通知ダイアログがstartupをblockするので無効化
  for i in 1 2 3 4 5 6 7 8 9 10; do
    herdr agent start "$(agent "$name")" --kind codex --pane "$pane" -- \
      --dangerously-bypass-approvals-and-sandbox -c check_for_update_on_startup=false >/dev/null 2>&1 && break
    [ "$i" = 10 ] && { echo "agent start失敗 pane=$pane (herdr agent read cx-$name で確認)" >&2; exit 1; }
    sleep 1
  done
  herdr agent prompt "$(agent "$name")" "[$name] 次のファイルを読み、書かれた指示に厳密に従って作業せよ: $pf" >/dev/null
  echo "started $(agent "$name") pane=$pane tab=$tab"
  ;;
send)   herdr agent prompt "$(agent "${1:?name}")" "${2:?text}" >/dev/null && echo sent ;;
wait)   herdr agent wait "$(agent "${1:?name}")" --timeout "${2:-1800000}" | jq -c '.result.agent|{name,agent_status}' ;;
status)
  herdr agent list | jq -c --arg p "${1:+cx-$1}" '.result.agents[]|select(.name//""|startswith("cx-"))|select($p==""or.name==$p)|{name,pane_id,agent_status}'
  ;;
read)   herdr agent read "$(agent "${1:?name}")" --source recent-unwrapped --lines "${2:-80}" ;;
close)
  p=$(herdr agent get "$(agent "${1:?name}")" | jq -r '.result.agent.pane_id // .result.pane_id')
  herdr pane close "$p" >/dev/null && echo closed "$p"
  ;;
*) echo "unknown: $cmd" >&2; exit 1 ;;
esac
