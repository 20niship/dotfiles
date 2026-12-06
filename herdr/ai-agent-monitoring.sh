#!/bin/bash
# claude / codex 監視の常駐スクリプト。やること:
#  1. blocked (許可待ち) のとき、yes/no 系の許可質問なら Enter (=既定の Yes) を送る
#  2. 画面に rate limit 表示が出ている停止中のセッションへ、1時間おきに「再開」と打ち込む
# 以下は 1. の説明:
# claude / codex が blocked (許可待ち) のとき、画面が yes/no 系の許可質問なら Enter (=既定の Yes) を送る常駐スクリプト
# プラン承認 (Ready to code? / Would you like to proceed?) と、Yes が既定でない質問は自動承認しない (blocked=赤のまま残る)
# blocked 判定は herdr/agent-detection/claude.toml (background agent 待ち中でも質問を blocked にする検出ルール) に依存
# 無効化: launchctl bootout gui/$(id -u) ~/Library/LaunchAgents/dev.herdr.ai-agent-monitoring.plist
# ponytail: 1秒ポーリング。events.subscribe は pane_id 必須で全ペイン購読できないため。

export PATH="$HOME/.local/bin:$PATH"

RESUME_INTERVAL=3600  # 同じペインへ「再開」を送る最短間隔(秒)
STATE_DIR=${TMPDIR:-/tmp}/ai-agent-monitoring.$(id -u)
mkdir -p "$STATE_DIR"

while true; do
  herdr agent list 2>/dev/null \
    | jq -r '.result.agents[]? | select(.agent_status=="blocked" and (.agent=="claude" or .agent=="codex")) | .pane_id' \
    | while IFS= read -r pane; do
        # 質問UIは画面下部。過去ログの誤検出を避けるため末尾のみ見る
        screen=$(herdr pane read "$pane" --source visible 2>/dev/null | grep -v '^\s*$' | tail -15)
        echo "$screen" | grep -qiE 'Ready to code|Would you like to proceed|keep planning' && continue
        # Yes が既定選択の質問のみ対象 (claude: "❯ 1. Yes" / codex: "Yes, proceed")
        if echo "$screen" | grep -qE '❯ *1\. *Yes|›.*Yes, (proceed|continue)'; then
          herdr agent send-keys "$pane" enter >/dev/null 2>&1
        fi
      done

  # rate limit 表示のある (作業していない) セッションへ 1時間おきに「再開」を送る
  now=$(date +%s)
  herdr agent list 2>/dev/null \
    | jq -r '.result.agents[]? | select(.agent_status!="working" and (.agent=="claude" or .agent=="codex")) | .pane_id' \
    | while IFS= read -r pane; do
        herdr pane read "$pane" --source visible 2>/dev/null | grep -v '^\s*$' | tail -15 \
          | grep -qiE "^[^[:alnum:]]*([0-9]+-hour limit reached|you.ve hit your .*limit|.*usage limit reached).*resets?" || continue
        stamp="$STATE_DIR/${pane//[^A-Za-z0-9]/_}"
        last=$(cat "$stamp" 2>/dev/null || echo 0)
        [ $((now - last)) -ge "$RESUME_INTERVAL" ] || continue
        echo "$now" > "$stamp"
        herdr agent prompt "$pane" "再開" >/dev/null 2>&1
      done
  sleep 1
done
