#!/usr/bin/env bash
# 使い方: rebalance.sh <そのタブのペイン 1 つ>  縦 1 列(常に最後のペインを down 分割した連鎖)を等高にする
# 上の分割 j から順に、比率を 1/(残りのペイン数) に合わせる。
# resize の向きは「その方向に境界線が動く」: 分割 j を上に広げたいとき→ペイン j を down、狭めたいとき→ペイン j+1 を up。amount は分割の rect に対する比。
set -euo pipefail
first="$1"
n=$(herdr pane layout --pane "$first" | jq '.result.layout.panes|length')
for ((j=0;j<n-1;j++)); do
  for t in 1 2; do
    read -r pj pk d < <(herdr pane layout --pane "$first" | jq -r --argjson j "$j" --argjson n "$n" '.result.layout as $l
      | ($l.panes|sort_by(.rect.y)) as $ps | $ps[$j] as $q
      | ($l.splits[]|select(.rect.y==$q.rect.y and .rect.height>$q.rect.height)) as $s
      | "\($q.pane_id) \($ps[$j+1].pane_id) \(1/($n-$j) - $s.ratio)"' | head -1)
    a=$(awk -v d="$d" 'BEGIN{printf "%.6f",(d<0?-d:d)}')
    awk -v a="$a" 'BEGIN{exit !(a>=0.01)}' || break
    if awk -v d="$d" 'BEGIN{exit !(d>0)}'; then herdr pane resize --pane "$pj" --direction down --amount "$a" >/dev/null
    else herdr pane resize --pane "$pk" --direction up --amount "$a" >/dev/null; fi
  done
done
