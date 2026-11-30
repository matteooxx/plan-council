#!/bin/sh
# Checks that plan-council can actually run here, and which models answer.
#
# Usage: council-doctor.sh [--root DIR] [--no-model-check]
#   --root DIR        the context root whose config to check. Default: .
#   --no-model-check  skip the live model probe (it makes one tiny request
#                     per distinct Claude model and costs a little)
#
# The model probe exists because a pinned model that silently falls back to
# another is the failure model pinning is meant to prevent. It asks each
# model for one word with JSON output and prints every model ID the CLI
# reports having used, so you can see whether the one you asked for is there.
set -u

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd -P) || exit 1
PLUGIN_ROOT=$(dirname "$SCRIPT_DIR")
. "$SCRIPT_DIR/lib.sh"

usage() { sed -n '2,12p' "$SCRIPT_DIR/council-doctor.sh" | sed 's/^# \{0,1\}//'; }

ROOT="."
PROBE=1
while [ $# -gt 0 ]; do
  case "$1" in
    --root) [ $# -ge 2 ] || council_die "--root needs a directory"; ROOT=$2; shift 2 ;;
    --no-model-check) PROBE=0; shift ;;
    -h|--help) usage; exit 0 ;;
    *) council_die "unknown option: $1" ;;
  esac
done
ROOT=$(council_absdir "$ROOT") || council_die "context root not found: $ROOT"

PROBLEMS=0
ok()   { printf '  ok    %s\n' "$*"; }
bad()  { printf '  FAIL  %s\n' "$*"; PROBLEMS=$((PROBLEMS + 1)); }
note() { printf '  note  %s\n' "$*"; }

echo "Scripts"
for s in "$SCRIPT_DIR"/*.sh; do
  if command -v bash >/dev/null 2>&1; then
    bash -n "$s" 2>/dev/null && ok "bash -n $(basename "$s")" || bad "bash -n $(basename "$s")"
  else
    sh -n "$s" 2>/dev/null && ok "sh -n $(basename "$s")" || bad "sh -n $(basename "$s")"
  fi
done

echo "Which copy is running"
MYVER=$(tr -d '\r' < "$PLUGIN_ROOT/.claude-plugin/plugin.json" 2>/dev/null \
  | sed -n 's/.*"version"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n 1)
ok "this one: $PLUGIN_ROOT (version ${MYVER:-unknown})"
# Other copies matter because ${CLAUDE_PLUGIN_ROOT} does not resolve, so the
# commands fall back to a Glob under ~/.claude/plugins/ -- and that returns the
# installed version, the marketplace clone, AND every older release still in
# the cache. Measured 2026-11-14: three copies, one of them a previous release.
# An uninstall does not clear the cache, so the stale one outlives it.
HOMEDIR=${HOME:-${USERPROFILE:-}}
# Is the copy now running itself a deployed one, or a working checkout? The
# distinction decides whether a same-version mismatch is a broken delivery or
# simply work in progress.
RUNNING_DEPLOYED=0
case "$PLUGIN_ROOT/" in
  "${HOMEDIR:-/nonexistent}/.claude/plugins/"*) RUNNING_DEPLOYED=1 ;;
esac
if [ -n "$HOMEDIR" ] && [ -d "$HOMEDIR/.claude/plugins" ]; then
  COPYLIST=$(mktemp 2>/dev/null || mktemp -t plancouncil) || COPYLIST=""
  if [ -n "$COPYLIST" ]; then
    find "$HOMEDIR/.claude/plugins" -name 'council-doctor.sh' 2>/dev/null > "$COPYLIST"
    OTHERS=0
    while IFS= read -r other; do
      [ -n "$other" ] || continue
      odir=$(dirname "$(dirname "$other")")
      [ "$odir" = "$PLUGIN_ROOT" ] && continue
      over=$(tr -d '\r' < "$odir/.claude-plugin/plugin.json" 2>/dev/null \
        | sed -n 's/.*"version"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n 1)
      note "another copy: $odir (version ${over:-unknown})"
      OTHERS=$((OTHERS + 1))
      # The dangerous case the version rule cannot catch: two copies that
      # declare the SAME version and hold DIFFERENT code. Measured 2026-11-14:
      # a fix was merged without raising the version, so "claude plugin update"
      # answered "already at the latest version" and refreshed nothing, while
      # the marketplace clone did carry the fix. The installed copy and the
      # published one then differed under one version number, and "prefer the
      # installed version, else the highest" selects the stale one.
      if [ -n "$over" ] && [ "$over" = "${MYVER:-}" ]; then
        SAMEVER_DIFFERS=0
        for f in scripts/lib.sh scripts/council-doctor.sh; do
          if [ -f "$odir/$f" ] && [ -f "$PLUGIN_ROOT/$f" ]; then
            cmp -s "$odir/$f" "$PLUGIN_ROOT/$f" || SAMEVER_DIFFERS=1
          fi
        done
        if [ "$SAMEVER_DIFFERS" -eq 1 ]; then
          # Two cases, and only one is a fault. If THIS copy is itself deployed
          # under ~/.claude/plugins, then two deployed copies disagree under one
          # version number and nothing can tell them apart: a broken delivery.
          # If this copy is a working checkout, differing from the installed one
          # is just work in progress -- saying FAIL there would make the doctor
          # red on every edit and teach people to ignore it.
          if [ "$RUNNING_DEPLOYED" -eq 1 ]; then
            bad "that copy declares the same version as this one ($over) but its code"
            bad "DIFFERS. You cannot tell from the version which code you are running,"
            bad "and 'claude plugin update' compares versions, not content, so it will"
            bad "refuse to refresh. Fix it by raising the version and republishing, or"
            bad "by uninstalling and reinstalling the plugin."
          else
            note "this is a working checkout and its code differs from that copy,"
            note "which declares the same version ($over). Normal while you edit --"
            note "but raise the version before publishing, or 'claude plugin update'"
            note "will refuse to deliver the change."
          fi
        fi
      fi
    done < "$COPYLIST"
    rm -f "$COPYLIST"
    if [ "$OTHERS" -gt 0 ]; then
      note "$OTHERS other copy/copies here. A Glob for a script name under"
      note "~/.claude/plugins/ can return any of them, a previous release included,"
      note "and running the wrong one runs old code without saying so. The commands"
      note "prefer the installed version; if you resolve a script by hand, check which"
      note "version you picked. Old releases can be deleted from the plugin cache."
    else
      ok "no other copy of plan-council on this machine"
    fi
  fi
fi

echo "Config"
council_load_config "$ROOT" "$PLUGIN_ROOT"
ok "loaded $COUNCIL_CONFIG_USED"
if [ -f "$ROOT/.claude/plan-council.conf" ] || [ -n "${COUNCIL_CONFIG:-}" ]; then
  ok "the config is one you chose"
else
  note "this is the shipped DEFAULT, not a choice you made: it names Opus because"
  note "that is the broadest entitlement, not because it is your best model, and"
  note "its default planners are two Claude models: /council-setup offers Codex"
  note "when it is connected."
  note "Run /council-setup once, or council-detect.sh to see what this machine has."
fi
# The planning pre-flight, in a subshell because it exits on a refusal. Its
# stderr is kept: the reason for a refusal becomes the FAIL line, and a note
# it prints becomes a note line. Until 2026-11-23 it was discarded, and the
# FAIL line said only "run council-plan.sh to see why"; since the pre-flight
# also refuses a planner whose CLI is not installed, the reason is what tells
# that apart from a misspelt planner name. Still one ok or one FAIL line for
# the planners, so the count of problems is what it was.
if _cp_err=$( ( council_check_planners ) 2>&1 > /dev/null ); then
  ok "planners: $COUNCIL_PLANNERS"
  _cp_failed=0
else
  _cp_failed=1
fi
_cp_said=0
# A here-document, not a pipe, so that bad counts in this shell.
while IFS= read -r _cp_line; do
  case "$_cp_line" in
    "") ;;
    "plan-council: error: "*) bad "planners ($COUNCIL_PLANNERS): ${_cp_line#plan-council: error: }"; _cp_said=1 ;;
    "plan-council: note: "*) note "planners: ${_cp_line#plan-council: note: }" ;;
    *) note "planners: ${_cp_line#plan-council: }" ;;
  esac
done <<EOF
$_cp_err
EOF
if [ "$_cp_failed" -eq 1 ] && [ "$_cp_said" -eq 0 ]; then
  bad "planners: run council-plan.sh to see why ($COUNCIL_PLANNERS)"
fi
type arbiter >/dev/null 2>&1 && ok "arbiter function defined" || bad "no arbiter function"
[ -n "$COUNCIL_RISK_FLOOR" ] && ok "risk floor: $COUNCIL_RISK_FLOOR" || bad "COUNCIL_RISK_FLOOR is empty"
ok "effort: plan $COUNCIL_PLANNER_EFFORT, attack $COUNCIL_ATTACK_EFFORT, arbitrate $COUNCIL_ARBITER_EFFORT, assign $COUNCIL_ASSIGN_EFFORT"
# The seats, as the load left them. Under a mode that dealt them this is
# COUNCIL_DEALT, which council_refresh_dealt writes once the config has
# returned: the seats of planners claude and claude_alt as the deal saw them,
# and the arbiter, each with the value now in effect, tagged (kept) or
# (overridden) where the ladder did not supply it. The deal saw the planner
# list as it stood at the line that sources the plugin's config, or "claude
# claude_alt" if it was empty there, the default that config fills in before
# it deals: a COUNCIL_PLANNERS line below it can put a hand-pinned seat in play
# that is not listed here, or leave a listed seat out of play. With nothing
# dealt it is the seats of planners claude and claude_alt in COUNCIL_PLANNERS
# as it stands now, and the arbiter, read from the settings. Codex, and any
# other planner, is never listed. For a listed seat in play, the value is what
# a run loaded the same way records as model.<letter>=, and what a review
# loaded the same way records as model.arbiter=; both record it unquoted,
# where this line puts a value holding whitespace in single quotes. The date
# is COUNCIL_MODEL_LADDER_DATE as configured, and nothing checks it. The
# model probe below asks each seat's model, a dealt rung included, unless
# --no-model-check is given or claude is not on PATH. It asks no rung merely
# for being on the ladder, but it does ask any model that the config in use
# names after a literal --model, or that an agent pins, whether or not a seat
# took it.
if [ -n "${COUNCIL_DEALT:-}" ]; then
  if [ -n "${COUNCIL_MODEL_LADDER_DATE:-}" ]; then
    ok "seats dealt by mode ${COUNCIL_MODE_APPLIED:-?}:$COUNCIL_DEALT; ladder dated $COUNCIL_MODEL_LADDER_DATE"
  else
    note "seats dealt by mode ${COUNCIL_MODE_APPLIED:-?}:$COUNCIL_DEALT; the ladder has no date set, so its age is unknown"
  fi
else
  SEATS=""
  for p in $COUNCIL_PLANNERS; do
    case "$p" in
      claude)     council_record_value "$COUNCIL_MODEL_CLAUDE"; SEATS="$SEATS COUNCIL_MODEL_CLAUDE=$_rv" ;;
      claude_alt) council_record_value "$COUNCIL_MODEL_CLAUDE_ALT"; SEATS="$SEATS COUNCIL_MODEL_CLAUDE_ALT=$_rv" ;;
    esac
  done
  council_record_value "$COUNCIL_MODEL_ARBITER"
  SEATS="$SEATS COUNCIL_MODEL_ARBITER=$_rv"
  if [ -n "${COUNCIL_MODEL_LADDER:-}" ]; then
    note "seats, none dealt:$SEATS; a ladder is set, but no mode dealt it, so it changed no seat"
  else
    ok "seats, none dealt:$SEATS; no ladder"
  fi
fi
if [ -n "$COUNCIL_BUDGET_USD" ]; then
  ok "budget cap: \$$COUNCIL_BUDGET_USD per child run"
else
  note "no budget cap set (COUNCIL_BUDGET_USD empty); a run spends what the models spend"
fi

echo "Blindness rule"
FNS="arbiter"
for p in $COUNCIL_PLANNERS; do FNS="$FNS planner_$p"; done
# Three requirements, each reported on its own line. A text check of the
# config: it reads each function's definition, not the process it starts.
# One call, and every result below is read from it: a second call would reset
# the lists the lines below report.
council_check_deny_used "$FNS" 2>/dev/null
# A function whose definition was not found was checked for nothing, so the
# ok lines below must not speak for it.
SCOPE="every claude planner and the arbiter"
if [ -n "${COUNCIL_CHECK_UNKNOWN-}" ]; then
  bad "could not tell which definition runs, or could not read it, for:$COUNCIL_CHECK_UNKNOWN,"
  bad "so none of the three requirements below was checked for it. In $COUNCIL_CONFIG_USED:"
  # A here-document, not a pipe, so that bad counts in this shell.
  while IFS= read -r _line; do bad "$_line"; done <<EOF
$(council_unknown_reasons)
EOF
  SCOPE="every claude function whose definition was read"
fi
# An arbiter whose definition was read and holds no claude was checked for
# none of the three, and review and assignment refuse it, so the ok lines
# below must not speak for it either. After the branch above, so that they
# still leave out a planner that was not read: such an arbiter is never
# unknown as well, so what that branch listed is planners.
if council_arbiter_unjudged; then
  bad "the arbiter's definition was read and the word claude is not in it, so none of the"
  bad "three requirements below was checked for it. The check does not follow a function it"
  bad "calls, so it cannot tell one that reaches claude that way from one that drives another"
  bad "CLI. Review and assignment refuse it, with no option to skip. Write the claude command"
  bad "line in arbiter itself, with all three, as config/council.conf does."
  if [ -n "${COUNCIL_CHECK_UNKNOWN-}" ]; then
    SCOPE="every claude planner whose definition was read"
  else
    SCOPE="every claude planner"
  fi
fi
# A definition above the line that sources the plugin's config, which
# defines the function again, never runs. The plugin's runs, and the lines
# below speak for that one.
if [ -n "${COUNCIL_CHECK_SHADOWED-}" ]; then
  for _sd in $COUNCIL_CHECK_SHADOWED; do
    _sd_rest=${_sd#*:}
    bad "${_sd%%:*} is defined at line ${_sd_rest%%:*} of $COUNCIL_CONFIG_USED and defined again by"
    bad "the plugin's config/council.conf, sourced at line ${_sd_rest#*:}, so the first never runs."
  done
  bad "Every phase refuses this. Move each such definition below that line, or delete it."
fi
if [ -z "${COUNCIL_CHECK_NODENY-}" ]; then
  ok "$SCOPE passes \$COUNCIL_DENY to its CLI"
else
  bad "these drop \$COUNCIL_DENY:$COUNCIL_CHECK_NODENY. It is the rule that keeps a"
  bad "seat out of the run directory, which says who wrote which plan. Add \"\$COUNCIL_DENY\""
  bad "and \"\$COUNCIL_DENY2\" to its --disallowedTools, as config/council.conf does."
fi
if [ -z "${COUNCIL_CHECK_NOFLAGS-}" ]; then
  ok "$SCOPE calls \$(council_seat_flags)"
else
  bad "these do not call \$(council_seat_flags) unquoted:$COUNCIL_CHECK_NOFLAGS. Without"
  bad "it a session loads the host's settings, hooks and connector tools; quoted, the"
  bad "CLI refuses the call. Put \$(council_seat_flags), unquoted, on its claude command line."
fi
if [ -z "${COUNCIL_CHECK_NOBASH-}" ]; then
  ok "$SCOPE names Bash in its --disallowedTools"
else
  bad "these do not name Bash in their --disallowedTools:$COUNCIL_CHECK_NOBASH."
  bad "Add Bash there, as config/council.conf does."
fi
note "the three lines above are a text check of the config, not of the process."
# Planners only: an arbiter in that list was reported above, as a FAIL.
_unc=""
for _u in ${COUNCIL_DENY_UNCOVERED-}; do
  [ "$_u" = arbiter ] || _unc="$_unc $_u"
done
if [ -n "$_unc" ]; then
  note "the text check found no claude in the definition of:$_unc"
  note "such a planner is not refused, and none of the three requirements was checked for it."
  note "If it drives another CLI, the deny rule, a Claude Code permission rule, cannot reach"
  note "it; if it reaches claude through another function, the check did not follow it there"
  note "and does not know what that function passes. With a planner driving another CLI,"
  note "nothing the plugin enforces keeps it out of the run directory during the attack"
  note "phase, and no prompt asks it to stay out: its side of the blind cross-attack rests"
  note "on its own conduct."
fi
note "a Codex seat is not held to what a Claude seat is held to. Measured 2026-11-19, a measurement and not a property of Codex in general: under --sandbox read-only a Codex seat was refused a write, at the OS level and beside an inside control that succeeded, but read an absolute path outside the context root; a Claude seat could do neither. No deny rule reaches a Codex seat, and codex exec --help offers nothing that restricts reads."
note "Run council-detect.sh to see, route by route and tool by tool, what the rule"
note "does and does not stop where it does apply: it probes five spellings of the"
note "run directory, and reads outside the root and a write, each beside a control"
note "that must be reached, and it can come back untested, which is not a pass."
note "The rule is matched against the text of a path, not the path it resolves to"
note "(measured 2026-11-18)."
case "$(uname -s 2>/dev/null)" in
  MINGW*|MSYS*|CYGWIN*)
    command -v cygpath >/dev/null 2>&1 \
      && ok "cygpath present: deny rules can be written in the form the CLI honours" \
      || bad "cygpath missing: a deny rule may be written as an MSYS path, which the CLI ignores silently"
    note "PowerShell has no 'sh' on PATH. From there, run these scripts as:"
    note "  & \"C:\\Program Files\\Git\\bin\\sh.exe\" \"scripts/council-plan.sh\" <brief> --root <dir>"
    note "'bash' on Windows is usually WSL, which mangles Windows paths silently."
    ;;
esac

echo "Tools"
# _COUNCIL_KNOWN_CLIS in lib.sh: the list the planners line above checks
# definitions against. A tool that is not installed is a FAIL when a seat of
# this configuration drives it: a function in FNS, the arbiter and every
# planner, whose definition in effect names the tool, read as
# council_check_clis reads it (council_body_in_effect, council_seat_clis), not
# from the planner's name: planner_claude_alt drives claude. The arbiter
# counts, because review refuses a missing CLI it drives. The FAIL does not
# depend on used, a grep of the config's own text, which finds nothing in a
# config that only sources the plugin's; used only picks the note when no
# seat drives the tool.
for tool in $_COUNCIL_KNOWN_CLIS; do
  if grep -v '^[[:space:]]*#' "$COUNCIL_CONFIG_USED" | grep -q "$tool "; then
    used=1
  else
    used=0
  fi
  if command -v "$tool" >/dev/null 2>&1; then
    _tl_v=$("$tool" --version < /dev/null 2>/dev/null | head -n 1 | tr -d '\r')
    ok "$tool: $_tl_v"
    # The version the seat flags and the list of a seat's tools were last
    # measured on is held in lib.sh (_council_cli_measured). Another one is
    # a note, never a FAIL: nothing refuses a CLI that may work, and each run
    # records the version it ran in council.txt as cli.<phase>=.
    if [ "$tool" = claude ]; then
      case "$_tl_v" in
        "$_council_cli_measured"|"$_council_cli_measured "*) ;;
        *) note "claude ${_tl_v:-(no version printed)} is not $_council_cli_measured, the version the seat flags and the list of a seat's tools were last measured on; nothing refuses it, and council.txt records the version each phase ran" ;;
      esac
    fi
    continue
  fi
  _tl_drivers=""
  for _tl_fn in $FNS; do
    type "$_tl_fn" >/dev/null 2>&1 || continue
    if council_seat_clis "$(council_body_in_effect "$_tl_fn")" | grep -qx "$tool"; then
      _tl_drivers="$_tl_drivers $_tl_fn"
    fi
  done
  if [ -n "$_tl_drivers" ]; then
    case "$tool" in
      codex) bad "$tool is not installed, and the definition of each of these seats names it:$_tl_drivers (see the no-Codex setup in the README)" ;;
      *) bad "$tool is not installed, and the definition of each of these seats names it:$_tl_drivers" ;;
    esac
  elif [ "$used" -eq 1 ]; then
    note "$tool is not installed (no seat of this configuration names it in its definition)"
  else
    note "$tool is not installed"
  fi
done
for t in git awk sed mktemp cmp od sort; do
  command -v "$t" >/dev/null 2>&1 && ok "$t" || bad "$t is missing"
done

echo "Agents (models pinned in frontmatter)"
for f in "$PLUGIN_ROOT"/agents/*.md; do
  m=$(tr -d '\r' < "$f" | sed -n 's/^model:[[:space:]]*//p' | head -n 1)
  [ -n "$m" ] && ok "$(basename "$f" .md): $m" || bad "$(basename "$f" .md) pins no model"
done

if [ "$PROBE" -eq 1 ] && command -v claude >/dev/null 2>&1; then
  echo "Model probe (asked for -> reported in usage)"
  # The configured models come from the resolved settings, not from grepping
  # the file: the functions now name a variable, so the ID is only known after
  # the config has been loaded.
  MODELS=$( {
    printf '%s\n' "$COUNCIL_MODEL_CLAUDE" "$COUNCIL_MODEL_CLAUDE_ALT" "$COUNCIL_MODEL_ARBITER"
    grep -v '^[[:space:]]*#' "$COUNCIL_CONFIG_USED" | sed -n 's/.*--model[[:space:]]\{1,\}\([A-Za-z0-9._-]*\).*/\1/p'
    for f in "$PLUGIN_ROOT"/agents/*.md; do
      tr -d '\r' < "$f" | sed -n 's/^model:[[:space:]]*//p' | head -n 1
    done
  } | grep -v '^$' | grep -v '^\$' | sort -u )
  # Only the call is council_probe_call, shared with council-plan.sh's identity
  # gate. Everything else here is this command's own and is not shared: it
  # reads stdout and stderr together and ignores the exit status, takes any
  # quoted "claude-..." string as reported, and accepts a reported ID that only
  # starts with the one asked for (a dated suffix, but also claude-x-10 for
  # claude-x-1). The gate does none of these.
  for m in $MODELS; do
    json=$(council_probe_call "$m" 2>&1)
    reported=$(printf '%s' "$json" | grep -o '"claude-[A-Za-z0-9._-]*"' | tr -d '"' | sort -u | tr '\n' ' ')
    case " $reported" in
      *" $m"*) ok "$m -> $reported" ;;
      *)
        if [ -z "$reported" ]; then
          bad "$m -> no model ID found in the JSON output. First 200 chars: $(printf '%s' "$json" | tr '\n' ' ' | cut -c1-200)"
        else
          bad "$m -> $reported (the requested ID is not among them: check for a fallback or an alias)"
        fi ;;
    esac
  done
  note "A line can list IDs other than the one asked for. They may be calls the CLI"
  note "makes on its own, or a model that answered instead, and this check cannot"
  note "tell the two apart: an ok line does not show that the ID asked for answered."
  note "To check by hand: printf 'ok' | claude -p --model <id> --output-format json"
fi

echo
if [ "$PROBLEMS" -eq 0 ]; then
  echo "plan-council: all checks passed"
else
  echo "plan-council: $PROBLEMS problem(s) found"
  exit 1
fi
