# Text helpers shared by the two digests: lib/monitor-digest.jq (one repo, a
# fresh PM start, #301) and lib/portfolio-digest.jq (a portfolio, #412). Loaded
# with `include "monitor-common";` and `jq -L lib/`, by lib/monitor-text.sh.

# How long ago <t> was, from <now>, both ISO-8601 UTC: `42s`, `5m`, `3h`, `2d`.
def age($t; $now):
  if $t == null then null
  else (($now | fromdateiso8601) - ($t | fromdateiso8601)) as $s
  | if $s < 60 then "\($s | floor)s"
    elif $s < 3600 then "\($s / 60 | floor)m"
    elif $s < 86400 then "\($s / 3600 | floor)h"
    else "\($s / 86400 | floor)d" end
  end;

# Lines are capped in number by the caller and in width here: a title or a
# summary sentence past <n> characters ends in an ellipsis.
def clip($n): if length > $n then .[0:$n - 1] + "…" else . end;
