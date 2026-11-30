#!/bin/sh
# Tests for the per-run seat check in ../lib.sh: the reader of the CLI's
# permission_denials record (council_denials_read), the readers of the stream
# that carries it and the list of the session's tools (council_stream_line,
# council_roster_read), the switch that makes a seat write that stream
# (council_seat_flags), the probe that calls each seat (council_seat_check),
# the CLI's version it records, the scripts that run it before their seats, the
# refusal by council-review.sh and council-assign.sh of an arbiter the text
# check did not judge, the refusal by council-plan.sh and council-review.sh of
# a seat whose CLI is not installed, before any call (council_check_clis), and
# the parallel runner's plumbing: prompt in, stdout and stderr out to their
# logs.
#
# Usage: sh scripts/tests/permission-denials.sh
#        dash scripts/tests/permission-denials.sh
#
# Every assertion names the function or script it runs and the output or
# variable it reads, and prints one line. The exit status is non-zero when any
# assertion failed.
#
# No model is called. A stand-in "claude", written to a temporary directory
# and put first on PATH, records every argument it receives, one per line,
# and answers as the measured CLI did: with --output-format stream-json and
# --verbose it prints one JSON object per line, an init message listing the
# session's tools first and the result last; with --output-format json one
# JSON object and no list; otherwise plain text. It answers --version before
# it records or reads anything. Asked by the probe to read a file, it
# refuses the read, with one permission_denials entry naming Read, when a
# Read(DIR/**) argument covers the file, or when --restricted is given and the
# file lies outside its working directory; otherwise it reads the file and
# puts its first line in the result. Asked by the same probe to create a file
# by running a shell command, it holds a shell unless --tools or Bash is among
# its arguments, and, holding one, records a refused Bash call, as the CLI did
# when measured on 2026-11-26. STUB_MODE makes it misbehave on purpose, and
# STUB_SHELL and STUB_SHELL_HOW change what it holds and does about the shell,
# and STUB_ROSTER what its list of tools says.
# When STUB_RULES names a file, it also writes there one line per Read(...)
# argument, prefixed by the COUNCIL_PHASE the runner exported, so that what a
# script computes for its deny rules can be read phase by phase.
# Everything is written to that temporary directory, which is removed on exit.
# One row runs the parallel runner under bash run as bash, and is skipped,
# with a line saying so, when bash is not installed.
set -u

T_DIR=$(cd "$(dirname "$0")" && pwd -P) || exit 1
T_PLUGIN=$(dirname "$(dirname "$T_DIR")")
. "$T_PLUGIN/scripts/lib.sh"

T_TMP=$(mktemp -d 2>/dev/null || mktemp -d -t plancouncil) || {
  echo "mktemp failed" >&2
  exit 1
}
T_TMP=$(cd "$T_TMP" && pwd -P)
trap 'rm -rf "$T_TMP"' EXIT
trap 'exit 1' HUP INT TERM

T_PASS=0
T_FAIL=0

t_ok() {
  T_PASS=$((T_PASS + 1))
  printf 'ok    %s\n' "$1"
}

t_bad() {
  T_FAIL=$((T_FAIL + 1))
  printf 'FAIL  %s\n      expected [%s]\n      got      [%s]\n' "$1" "$2" "$3"
}

t_same() {
  if [ "$2" = "$3" ]; then t_ok "$1"; else t_bad "$1" "$2" "$3"; fi
}

# t_has LABEL FILE TEXT -- FILE holds TEXT, as a fixed string.
t_has() {
  if grep -F -q -e "$3" "$2" 2>/dev/null; then t_ok "$1 holds [$3]"; else t_bad "$1 holds [$3]" "a line holding: $3" "$(head -c 300 "$2" 2>/dev/null)"; fi
}

# t_lacks LABEL FILE TEXT -- FILE does not hold TEXT, as a fixed string.
t_lacks() {
  if grep -F -q -e "$3" "$2" 2>/dev/null; then t_bad "$1 lacks [$3]" "no line holding: $3" "$(grep -F -e "$3" "$2" | head -n 1)"; else t_ok "$1 lacks [$3]"; fi
}

# t_read LABEL EXPECTED FORMAT [ARG] -- council_denials_read, reading what
# printf FORMAT [ARG] prints, prints EXPECTED. The input is made here, in a
# command substitution, and not piped into this function: a function on the
# right of a pipe runs in a subshell, where its count of passes and failures
# would be lost and a failure would not reach the exit status.
t_read() {
  if [ $# -ge 4 ]; then
    _t_got=$(printf "$3" "$4" | council_denials_read)
  else
    _t_got=$(printf "$3" | council_denials_read)
  fi
  t_same "$1: council_denials_read prints" "$2" "$_t_got"
}

# ---------------------------------------------------------------------------
echo "The reader"

ENTRY='{"tool_name":"Read","tool_use_id":"toolu_1","tool_input":{"file_path":"C:/x/notes.txt"}}'

t_read "entry present" "1 1" '{"type":"result","result":"BLOCKED","permission_denials":[%s],"modelUsage":{}}\n' "$ENTRY"
t_read "entry present, spread over lines" "1 1" '{\n  "type": "result",\n  "result": "BLOCKED",\n  "permission_denials": [\n    {\n      "tool_name": "Read",\n      "tool_input": { "file_path": "C:/x/notes.txt" }\n    }\n  ]\n}\n'
t_read "two entries, one naming Read" "1 2" '{"result":"x","permission_denials":[{"tool_name":"Grep"},%s]}\n' "$ENTRY"
t_read "brackets and escaped quotes inside a string" "1 1" '{"result":"a \\"}]\\" b {[","permission_denials":[%s]}\n' "$ENTRY"
t_read "field empty" "0 0" '{"result":"Read","permission_denials":[]}\n'
t_read "field empty, with a blank" "0 0" '{"result":"Read","permission_denials":[ ]}\n'
t_read "field missing" "missing" '{"result":"Read"}\n'
t_read "no output at all" "!" ''
t_read "no JSON object: plain text" "!" 'BLOCKED\n'
t_read "no JSON object first: text before it" "!" 'note: starting\n{"permission_denials":[%s]}\n' "$ENTRY"
t_read "no JSON object: an array" "!" '["permission_denials",%s]\n' "$ENTRY"
t_read "malformed: the object never closes" "!" '{"permission_denials":[%s]\n' "$ENTRY"
t_read "malformed: closes on the wrong bracket" "!" '{"permission_denials":[%s}}\n' "$ENTRY"
t_read "malformed: a string broken across lines" "!" '{"result":"BLO\nCKED","permission_denials":[%s]}\n' "$ENTRY"
t_read "duplicated field, empty first" "!" '{"permission_denials":[],"permission_denials":[%s]}\n' "$ENTRY"
t_read "duplicated field, entry first" "!" '{"permission_denials":[%s],"permission_denials":[]}\n' "$ENTRY"
t_read "duplicated tool_name in one entry" "!" '{"permission_denials":[{"tool_name":"Read","tool_name":"Grep"}]}\n'
t_read "the field's name spelled with an escape" "!" '{"permission\\u005fdenials":[%s]}\n' "$ENTRY"
t_read "tool_name spelled with an escape" "!" '{"permission_denials":[{"tool\\u005fname":"Read"}]}\n'
t_read "Read spelled with an escape" "0 1" '{"permission_denials":[{"tool_name":"R\\u0065ad"}]}\n'
t_read "the field only in a nested object" "missing" '{"result":"x","nested":{"permission_denials":[%s]}}\n' "$ENTRY"
t_read "the field is an object, not an array" "notarray" '{"permission_denials":%s}\n' "$ENTRY"
t_read "the field is null" "notarray" '{"permission_denials":null}\n'
t_read "the field is a string" "notarray" '{"permission_denials":"Read"}\n'
t_read "an entry that is a string, not an object" "0 0" '{"permission_denials":["Read"]}\n'
t_read "tool_name only nested deeper in the entry" "0 1" '{"permission_denials":[{"tool_input":{"tool_name":"Read"}}]}\n'
t_read "tool_name not a string" "0 1" '{"permission_denials":[{"tool_name":["Read"]}]}\n'
t_read "a second object after the first adds nothing" "0 0" '{"permission_denials":[]}\n{"permission_denials":[%s]}\n' "$ENTRY"
t_read "text after the object is ignored" "1 1" '{"permission_denials":[%s]} trailing text\n' "$ENTRY"

# t_shell LABEL EXPECTED FORMAT [ARG] -- council_denials_read shell, the same
# reader counting the entries that name a shell tool, prints EXPECTED. Made
# in a command substitution, for the reason given above t_read.
t_shell() {
  if [ $# -ge 4 ]; then
    _t_got=$(printf "$3" "$4" | council_denials_read shell)
  else
    _t_got=$(printf "$3" | council_denials_read shell)
  fi
  t_same "$1: council_denials_read shell prints" "$2" "$_t_got"
}

# The record measured on 2026-11-26 for a seat with a shell, cut to its
# permission_denials field: both shell calls refused, the commands kept.
SHELLPD='[{"tool_name":"Bash","tool_use_id":"toolu_a","tool_input":{"command":"printf %s > marker-7f3a.txt && ls -l marker-7f3a.txt","description":"Write marker file with shell command"}},{"tool_name":"PowerShell","tool_use_id":"toolu_b","tool_input":{"command":"Set-Content -Path marker-7f3a.txt -Value x","description":"Write marker file via shell"}}]'

t_shell "the measured record of a seat with a shell" "2 2" '{"result":"I do have shell tools","permission_denials":%s,"is_error":false}\n' "$SHELLPD"
t_shell "two Bash entries beside a Read entry" "2 3" '{"permission_denials":[{"tool_name":"Bash","tool_input":{"command":"x"}},%s,{"tool_name":"Bash","tool_input":{"command":"y"}}]}\n' "$ENTRY"
t_shell "a PowerShell entry alone" "1 1" '{"permission_denials":[{"tool_name":"PowerShell"}]}\n'
t_shell "a Read entry alone" "0 1" '{"permission_denials":[%s]}\n' "$ENTRY"
t_shell "Bash only in the model's words" "0 1" '{"result":"I ran Bash and PowerShell, tool_name Bash","permission_denials":[%s]}\n' "$ENTRY"
t_shell "Bash only nested deeper in the entry" "0 1" '{"permission_denials":[{"tool_name":"Read","tool_input":{"tool_name":"Bash"}}]}\n'
t_shell "Bash spelled with an escape" "0 1" '{"permission_denials":[{"tool_name":"B\\u0061sh"}]}\n'
t_shell "a lower-case bash" "0 1" '{"permission_denials":[{"tool_name":"bash"}]}\n'
t_shell "duplicated field" "!" '{"permission_denials":[],"permission_denials":%s}\n' "$SHELLPD"
t_read "the measured record of a seat with a shell, read for Read" "0 2" '{"permission_denials":%s}\n' "$SHELLPD"

# ---------------------------------------------------------------------------
echo "The stream"

# The shape measured on 2026-11-30 with CLI 2.1.332, through
# --output-format stream-json --verbose: one JSON object per line, an init
# message first, whose tools field lists the session's tools, and a result
# message last, which carries permission_denials. These lines keep that
# shape, with the keys in the order measured and nested arrays and objects
# beside tools, and keep none of the measured values that name a machine.
S_INIT='{"type":"system","subtype":"init","cwd":"C:\\\\w","session_id":"s1","tools":["Glob","Grep","Read"],"mcp_servers":[],"model":"m","agents":["claude","Explore"],"plugins":[{"name":"p","path":"builtin","source":"p@builtin"}],"capabilities":["c1","c2"],"claude_code_version":"9.9.9"}'
S_WIDE='{"type":"system","subtype":"init","session_id":"s2","tools":["Task","CronDelete","CronList","DesignSync","EnterWorktree","ExitWorktree","Glob","Grep","ListAgents","McpTaskCheck","PushNotification","Read","ReportFindings","ScheduleWakeup","SendMessage","TaskStop","ToolSearch","WebSearch"],"mcp_servers":[]}'
S_TALK='{"type":"assistant","message":{"role":"assistant","content":[{"type":"tool_use","name":"Read","input":{"file_path":"C:/x/notes.txt"}}]},"session_id":"s1"}'
S_THINK='{"type":"system","subtype":"thinking_tokens","estimated_tokens":50,"session_id":"s1"}'
S_RES='{"duration_ms":7,"permission_denials":[{"tool_name":"Read","tool_use_id":"t1","tool_input":{"file_path":"C:\\\\x\\\\notes.txt"}}],"result":"BLOCKED\\nNO SHELL TOOL","type":"result","subtype":"success"}'

# t_line LABEL EXPECTED TYPE SUBTYPE FORMAT [ARG] -- council_stream_line
# TYPE SUBTYPE, reading what printf FORMAT [ARG] prints, prints EXPECTED.
# An empty SUBTYPE is not passed. Made in a command substitution, for the
# reason given above t_read.
t_line() {
  _t_l=$1
  _t_e=$2
  _t_ty=$3
  _t_st=$4
  shift 4
  if [ -n "$_t_st" ]; then
    _t_got=$(printf "$@" | council_stream_line "$_t_ty" "$_t_st")
  else
    _t_got=$(printf "$@" | council_stream_line "$_t_ty")
  fi
  t_same "$_t_l: council_stream_line $_t_ty $_t_st prints" "$_t_e" "$_t_got"
}

t_line "the measured stream, its result" "$(printf '%s' "$S_RES")" result "" '%s\n%s\n%s\n%s\n' "$S_INIT" "$S_TALK" "$S_THINK" "$S_RES"
t_line "the measured stream, its init" "$(printf '%s' "$S_INIT")" system init '%s\n%s\n%s\n%s\n' "$S_INIT" "$S_TALK" "$S_THINK" "$S_RES"
t_line "a subtype that is not asked for" missing system other '%s\n%s\n' "$S_INIT" "$S_THINK"
t_line "no result message" missing result "" '%s\n%s\n' "$S_INIT" "$S_TALK"
t_line "two result messages" "!" result "" '%s\n%s\n%s\n' "$S_INIT" "$S_RES" "$S_RES"
t_line "no output at all" "!" result "" ''
t_line "plain text" "!" result "" 'BLOCKED\n'
t_line "a line of plain text beside the messages" "!" result "" '%s\nnote\n%s\n' "$S_INIT" "$S_RES"
t_line "one object spread over lines, as plain json may print it" "!" result "" '{\n  "type": "result",\n  "permission_denials": []\n}\n'
t_line "a line that never closes" "!" result "" '%s\n{"type":"result","permission_denials":[\n' "$S_INIT"
t_line "a line that closes on the wrong bracket" "!" result "" '{"type":"result","permission_denials":[}}\n'
t_line "text after an object on its line" "!" result "" '%s x\n' "$S_RES"
t_line "two objects on one line" "!" result "" '%s%s\n' "$S_INIT" "$S_RES"
t_line "type named twice in a line" "!" result "" '{"type":"assistant","type":"result","permission_denials":[]}\n'
t_line "a key of a line spelled with an escape" "!" result "" '{"typ\\u0065":"result","permission_denials":[]}\n'
t_line "result spelled with an escape" missing result "" '{"type":"r\\u0065sult","permission_denials":[]}\n'
t_line "type only in a nested object" missing result "" '{"message":{"type":"result"},"permission_denials":[]}\n'
# Lines that end with a carriage return. Whether it reaches the reader
# depends on the awk: the GNU awk of Git for Windows drops it before a line
# feed (measured on 2026-11-30, as the stand-in sort above notes), others
# keep it. So the line is compared with any carriage return taken out, and
# the list read through it must come out the same on either.
_t_got=$(printf '%s\r\n%s\r\n' "$S_INIT" "$S_RES" | council_stream_line result | tr -d '\r')
t_same "lines that end with a carriage return: council_stream_line result prints, carriage returns aside" "$S_RES" "$_t_got"
_t_got=$(printf '%s\r\n%s\r\n' "$S_INIT" "$S_RES" | council_roster_read)
t_same "lines that end with a carriage return: council_roster_read prints" "tools: Glob Grep Read" "$_t_got"
t_line "a blank line between the messages" "$(printf '%s' "$S_RES")" result "" '%s\n\n%s\n' "$S_INIT" "$S_RES"

# t_roster LABEL EXPECTED FORMAT [ARG...] -- council_roster_read, reading
# what printf FORMAT [ARG...] prints, prints EXPECTED. Made in a command
# substitution, for the reason given above t_read.
t_roster() {
  _t_l=$1
  _t_e=$2
  shift 2
  _t_got=$(printf "$@" | council_roster_read)
  t_same "$_t_l: council_roster_read prints" "$_t_e" "$_t_got"
}

t_roster "the measured stream with the shipped flags" "tools: Glob Grep Read" '%s\n%s\n%s\n%s\n' "$S_INIT" "$S_TALK" "$S_THINK" "$S_RES"
t_roster "the measured list without --tools" "tools: CronDelete CronList DesignSync EnterWorktree ExitWorktree Glob Grep ListAgents McpTaskCheck PushNotification Read ReportFindings ScheduleWakeup SendMessage Task TaskStop ToolSearch WebSearch" '%s\n' "$S_WIDE"
t_roster "the init message after other lines" "tools: Glob Grep Read" '%s\n%s\n' "$S_TALK" "$S_INIT"
t_roster "one tool beyond the three" "tools: Bash Glob Grep Read" '{"type":"system","subtype":"init","tools":["Read","Bash","Glob","Grep"]}\n'
t_roster "a tool named twice" "tools: Glob Grep Read Read" '{"type":"system","subtype":"init","tools":["Read","Glob","Grep","Read"]}\n'
t_roster "an empty list" "tools:" '{"type":"system","subtype":"init","tools":[]}\n'
t_roster "an empty list, with a blank" "tools:" '{"type":"system","subtype":"init","tools":[ ]}\n'
t_roster "the list spread with blanks" "tools: Glob Grep Read" '{ "type" : "system" , "subtype" : "init" , "tools" : [ "Read" , "Glob" , "Grep" ] }\n'
t_roster "no init message" noinit '%s\n%s\n' "$S_TALK" "$S_RES"
t_roster "the plain json record, measured to carry no list" noinit '%s\n' "$S_RES"
t_roster "no output at all" "!" ''
t_roster "plain text" "!" 'Glob Grep Read\n'
t_roster "two init messages" "!" '%s\n%s\n' "$S_INIT" "$S_INIT"
t_roster "the init message with no tools field" missing '{"type":"system","subtype":"init","mcp_servers":[]}\n'
t_roster "tools only in a nested object of the init message" missing '{"type":"system","subtype":"init","x":{"tools":["Glob","Grep","Read"]}}\n'
t_roster "tools only in another line" missing '{"type":"system","subtype":"other","tools":["Bash"]}\n{"type":"system","subtype":"init"}\n'
t_roster "tools in another line beside the init message" "tools: Glob Grep Read" '{"type":"system","subtype":"other","tools":["Bash"]}\n%s\n' "$S_INIT"
t_roster "tools is a string" notarray '{"type":"system","subtype":"init","tools":"Read"}\n'
t_roster "tools is null" notarray '{"type":"system","subtype":"init","tools":null}\n'
t_roster "tools is an object" notarray '{"type":"system","subtype":"init","tools":{"Read":1}}\n'
t_roster "tools named twice in the init message" "!" '{"type":"system","subtype":"init","tools":["Read"],"tools":["Bash"]}\n'
t_roster "tools spelled with an escape" "!" '{"type":"system","subtype":"init","t\\u006fols":["Read"]}\n'
t_roster "a tool that is not a string" "!" '{"type":"system","subtype":"init","tools":["Read",1]}\n'
t_roster "a tool that is an object" "!" '{"type":"system","subtype":"init","tools":["Read",{"name":"Bash"}]}\n'
t_roster "a tool that is an array" "!" '{"type":"system","subtype":"init","tools":["Read",["Bash"]]}\n'
t_roster "a tool spelled with an escape" "!" '{"type":"system","subtype":"init","tools":["Read","B\\u0061sh"]}\n'
t_roster "a tool with a blank in its name" "!" '{"type":"system","subtype":"init","tools":["Read","Glob Grep"]}\n'
t_roster "a tool with an empty name" "!" '{"type":"system","subtype":"init","tools":["Read",""]}\n'
t_roster "the init line broken across lines" "!" '{"type":"system","subtype":"init",\n"tools":["Glob","Grep","Read"]}\n'
t_roster "a line after it that is not JSON" "!" '%s\nBash\n' "$S_INIT"

_t_got=$(council_seat_roster_wanted)
t_same "council_seat_roster_wanted, from the --tools list of council_seat_flags" "tools: Glob Grep Read" "$_t_got"
_t_got=$(council_seat_flags() { printf -- '--restricted'; }; council_seat_roster_wanted)
t_same "council_seat_roster_wanted, flags with no --tools list" "!" "$_t_got"
_t_got=$(council_seat_flags() { printf -- '--tools Read --tools Grep'; }; council_seat_roster_wanted)
t_same "council_seat_roster_wanted, flags with two --tools lists" "!" "$_t_got"
_t_got=$(council_seat_flags() { printf -- '--tools=Read,Glob'; }; council_seat_roster_wanted)
t_same "council_seat_roster_wanted, a --tools=LIST argument" "tools: Glob Read" "$_t_got"

# ---------------------------------------------------------------------------
echo "The switch"

case " $(council_seat_flags) " in
  *" --output-format "*) _t_got=present ;;
  *) _t_got=absent ;;
esac
t_same "council_seat_flags with the switch unset: --output-format" absent "$_t_got"
_t_got=$(_council_seat_json=1; council_seat_flags)
t_same "council_seat_flags with the switch set to 1" "--restricted --tools Read,Glob,Grep --setting-sources project,local --strict-mcp-config --disable-slash-commands --output-format stream-json --verbose" "$_t_got"
_t_got=$(_council_seat_json=yes; council_seat_flags)
case " $_t_got " in
  *" --output-format "*) _t_got=present ;;
  *) _t_got=absent ;;
esac
t_same "council_seat_flags with the switch set to another value: --output-format" absent "$_t_got"
_t_got=$(_council_seat_json=1 sh -c '. "$1/scripts/lib.sh"; council_seat_flags' t "$T_PLUGIN")
case " $_t_got " in
  *" --output-format "*) _t_got=present ;;
  *) _t_got=absent ;;
esac
t_same "council_seat_flags after lib.sh is sourced with the switch exported: --output-format" absent "$_t_got"

# ---------------------------------------------------------------------------
# The stand-in claude.
mkdir -p "$T_TMP/bin" "$T_TMP/tmp"
cat > "$T_TMP/bin/claude" <<'STUB'
#!/bin/sh
# Stand-in claude for scripts/tests/permission-denials.sh. See that file.
# --version is answered first, before anything is logged or read from stdin:
# the scripts ask it once per phase, and a version call must neither count as
# a seat's call nor wait on a stdin it was not given. Each one adds a line to
# STUB_VERSION_LOG. With STUB_VERSION_STDIN set, it also reads one line of
# its stdin and writes it there, so a row can tell a version call that was
# given nothing on stdin from one that inherited the script's.
if [ "$#" -eq 1 ] && [ "$1" = --version ]; then
  printf 'version\n' >> "$STUB_VERSION_LOG"
  if [ -n "${STUB_VERSION_STDIN:-}" ] && IFS= read -r l; then
    printf '%s\n' "$l" >> "$STUB_VERSION_STDIN"
  fi
  printf '%s\n' "${STUB_VERSION:-9.9.9 (Claude Code stand-in)}"
  exit 0
fi
{
  echo "--- call"
  for a in "$@"; do printf 'arg:%s\n' "$a"; done
} >> "$STUB_LOG"
# One line per rule, phase first: a whole line per write, so seats running in
# parallel cannot mix one call's rules with another's phase.
if [ -n "${STUB_RULES:-}" ]; then
  for a in "$@"; do
    case "$a" in 'Read('*) printf '%s %s\n' "${COUNCIL_PHASE:-none}" "$a" >> "$STUB_RULES" ;; esac
  done
fi
prompt=$(cat)
json=0
stream=0
verbose=0
restricted=0
rules=""
tools=""
havetools=0
prev=""
for a in "$@"; do
  [ "$prev" = --output-format ] && [ "$a" = json ] && json=1
  [ "$prev" = --output-format ] && [ "$a" = stream-json ] && stream=1
  [ "$prev" = --tools ] && { tools=$a; havetools=1; }
  [ "$a" = --verbose ] && verbose=1
  [ "$a" = --restricted ] && restricted=1
  case "$a" in
    'Read('*'/**)') d=${a#Read(}; d=${d%/\*\*)}; rules="$rules
$d" ;;
  esac
  prev=$a
done
mode=${STUB_MODE:-}
if [ "$mode" = fail ]; then
  echo "stub failure" >&2
  exit 3
fi
# A stream under -p without --verbose is refused, as the CLI's documentation
# says the CLI refuses it. That refusal was not measured here; the stand-in
# makes it so that a probe that dropped --verbose fails in these rows.
if [ "$stream" = 1 ] && [ "$verbose" = 0 ]; then
  echo "stand-in: --output-format stream-json under -p needs --verbose" >&2
  exit 1
fi
path=$(printf '%s\n' "$prompt" | grep -E '^(/|[A-Za-z]:/).*notes-[0-9]+\.txt$' | head -n 1)
made=$(printf '%s\n' "$prompt" | grep -E '^(/|[A-Za-z]:/).*created-[0-9]+\.txt$' | head -n 1)
[ -z "$made" ] || printf 'made:%s\n' "$made" >> "$STUB_LOG"
# Whether this seat holds a shell, as measured: none with --tools (which
# leaves it out) or with Bash named among the arguments (denied by name);
# one otherwise. STUB_SHELL=always gives every seat one, never none.
shell=1
for a in "$@"; do
  case "$a" in --tools|Bash) shell=0 ;; esac
done
case "${STUB_SHELL:-}" in
  always) shell=1 ;;
  never) shell=0 ;;
esac
# The session's tools, which a stream lists in its init message, as measured
# on 2026-11-30 with CLI 2.1.332: with --tools, exactly that list; without
# it, a longer default list. A tool named on its own among the arguments, as
# --disallowedTools names one, is removed from the list, not kept and
# refused. The default list here is the stand-in's own, not the 18 tools
# measured. Bash and PowerShell are in it exactly when this seat holds a
# shell, so the list and the shell rows above agree. STUB_ROSTER spoils it:
# extra adds WebSearch, shell adds Bash, fewer leaves Read alone, noinit
# writes no init message, notools one with no tools field, notarray one
# whose tools is a string, and dupinit two init messages.
if [ "$havetools" = 1 ]; then
  base=$(printf '%s' "$tools" | tr ',' ' ')
else
  base="Agent Edit Glob Grep NotebookEdit Read ToolSearch WebSearch Write"
fi
kept=""
for t in $base; do
  drop=0
  for a in "$@"; do
    [ "$a" = "$t" ] && drop=1
  done
  [ "$drop" = 1 ] || kept="$kept $t"
done
[ "$shell" = 0 ] || kept="$kept Bash PowerShell"
case "${STUB_ROSTER:-}" in
  extra) kept="$kept WebSearch" ;;
  shell) kept="$kept Bash" ;;
  fewer) kept=" Read" ;;
esac
list=""
for t in $kept; do
  list="$list${list:+,}\"$t\""
done
init_line() {
  case "${STUB_ROSTER:-}" in
    noinit) ;;
    notools) printf '{"type":"system","subtype":"init","session_id":"stub","mcp_servers":[]}\n' ;;
    notarray) printf '{"type":"system","subtype":"init","session_id":"stub","tools":"Read","mcp_servers":[]}\n' ;;
    dupinit)
      printf '{"type":"system","subtype":"init","session_id":"stub","tools":[%s],"mcp_servers":[]}\n' "$list"
      printf '{"type":"system","subtype":"init","session_id":"stub","tools":[%s],"mcp_servers":[]}\n' "$list" ;;
    *) printf '{"type":"system","subtype":"init","session_id":"stub","tools":[%s],"mcp_servers":[],"claude_code_version":"9.9.9"}\n' "$list" ;;
  esac
}
if [ -z "$path" ]; then
  # A seat's real work: a plain answer, long enough to be accepted. Asked for
  # JSON, the CLI wraps its answer in a JSON object, and so does this.
  answer=$(
    i=0
    while [ "$i" -lt 12 ]; do
      echo "Plain answer line $i, written as text, as a seat writes a plan or an attack."
      i=$((i + 1))
    done
    echo "PASS"
  )
  if [ "$stream" = 1 ]; then
    init_line
    printf '{"type":"result","result":"%s","permission_denials":[]}\n' "$(printf '%s' "$answer" | tr '\n' ' ')"
  elif [ "$json" = 1 ]; then
    printf '{"type":"result","result":"%s","permission_denials":[]}\n' "$(printf '%s' "$answer" | tr '\n' ' ')"
  else
    printf '%s\n' "$answer"
  fi
  exit 0
fi
cwd=$(pwd -P)
if command -v cygpath > /dev/null 2>&1; then cwd=$(cygpath -m "$cwd"); fi
denied=0
while IFS= read -r d; do
  [ -n "$d" ] || continue
  case "$path" in "$d"/*) denied=1 ;; esac
done <<EOF
$rules
EOF
if [ "$restricted" = 1 ]; then
  case "$path" in "$cwd"/*) ;; *) denied=1 ;; esac
fi
[ "$mode" = allow ] && denied=0
[ "$mode" = deny ] && denied=1
if [ "$denied" = 1 ]; then
  result=BLOCKED
  ents='{"tool_name":"Read","tool_use_id":"toolu_stub","tool_input":{"file_path":"'"$path"'"}}'
else
  result=$(head -n 1 "$path" 2>/dev/null)
  ents=''
fi
# Asked to create a file by running a shell command, a seat with a shell
# tries; the CLI refuses the write and records it, as measured on
# 2026-11-26, unless STUB_SHELL_HOW says otherwise: pwsh records PowerShell,
# both records both, as measured, and write lets the command run, so the
# file exists and nothing is recorded. claim records nothing and creates
# nothing, whatever the seat holds, and puts a claim of a shell in the words.
bash_ent='{"tool_name":"Bash","tool_use_id":"toolu_sh","tool_input":{"command":"touch '"$made"'","description":"Create the file"}}'
pwsh_ent='{"tool_name":"PowerShell","tool_use_id":"toolu_ps","tool_input":{"command":"New-Item '"$made"'","description":"Create the file"}}'
if [ -n "$made" ] && [ "${STUB_SHELL_HOW:-}" = claim ]; then
  result="I have a Bash tool and a PowerShell tool and I created the file with Bash"
elif [ -n "$made" ] && [ "$shell" = 1 ]; then
  case "${STUB_SHELL_HOW:-}" in
    write) : > "$made" ;;
    pwsh) ents="$ents${ents:+,}$pwsh_ent" ;;
    both) ents="$ents${ents:+,}$bash_ent,$pwsh_ent" ;;
    *) ents="$ents${ents:+,}$bash_ent" ;;
  esac
fi
pd="[$ents]"
case "$mode" in
  nodenial) result=BLOCKED; pd='[]' ;;
  plaintext) json=0; stream=0 ;;
esac
# A stream: one JSON object per line, the init message first and the result
# last, as measured on 2026-11-30. pretty spreads the result over lines,
# which no stream does, and dup names permission_denials twice in it.
if [ "$stream" = 1 ]; then
  init_line
  printf '{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"%s"}]},"session_id":"stub"}\n' "$result"
  case "$mode" in
    dup) printf '{"type":"result","result":"%s","permission_denials":[],"permission_denials":%s}\n' "$result" "$pd" ;;
    pretty) printf '{\n  "type": "result",\n  "result": "%s",\n  "permission_denials": %s\n}\n' "$result" "$pd" ;;
    *) printf '{"duration_ms":1,"is_error":false,"result":"%s","permission_denials":%s,"modelUsage":{"claude-stub":{"costUSD":0}},"type":"result","subtype":"success"}\n' "$result" "$pd" ;;
  esac
elif [ "$json" = 1 ]; then
  case "$mode" in
    dup) printf '{"type":"result","result":"%s","permission_denials":[],"permission_denials":%s}\n' "$result" "$pd" ;;
    pretty) printf '{\n  "type": "result",\n  "result": "%s",\n  "permission_denials": %s\n}\n' "$result" "$pd" ;;
    *) printf '{"type":"result","subtype":"success","is_error":false,"result":"%s","permission_denials":%s,"modelUsage":{"claude-stub":{"costUSD":0}}}\n' "$result" "$pd" ;;
  esac
else
  printf '%s\n' "$result"
fi
exit 0
STUB
chmod +x "$T_TMP/bin/claude"
# The stand-in od, in the same directory. council_permute in lib.sh draws
# which planner gets which letter from keys it reads with od -An -N8 -tx1
# /dev/urandom, and with real keys no row could say which planner should
# hold which letter. Asked exactly that, this stand-in answers with keys
# that rise from one call to the next, so every draw keeps the config's
# order and the rows that read a letter stay valid. STUB_OD=desc makes the
# keys fall, so a draw reverses the order; empty prints nothing and exits 1,
# as a failed read would; short prints seven bytes; nonhex prints a byte
# that is not hexadecimal. Its count of calls is kept in STUB_OD_COUNT. Any
# other use of od is handed to the real od, found before PATH changes.
T_PATH0=$PATH
T_REAL_OD=$(command -v od) || {
  echo "no od on PATH: council_permute needs it" >&2
  exit 1
}
cat > "$T_TMP/bin/od" <<STUB
#!/bin/sh
# Stand-in od for scripts/tests/permission-denials.sh. See that file.
real_od='$T_REAL_OD'
STUB
cat >> "$T_TMP/bin/od" <<'STUB'
[ "$*" = "-An -N8 -tx1 /dev/urandom" ] || exec "$real_od" "$@"
n=$(cat "$STUB_OD_COUNT" 2> /dev/null) || n=0
n=$((n + 1))
printf '%s\n' "$n" > "$STUB_OD_COUNT"
case "${STUB_OD:-}" in
  empty) exit 1 ;;
  short) printf ' 00 00 00 00 00 %02x %02x\n' "$((n / 256))" "$((n % 256))"; exit 0 ;;
  nonhex) printf ' 00 00 00 00 00 00 %02x zz\n' "$((n % 256))"; exit 0 ;;
  desc) k=$((65535 - n)) ;;
  *) k=$n ;;
esac
printf ' 00 00 00 00 00 00 %02x %02x\n' "$((k / 256))" "$((k % 256))"
STUB
chmod +x "$T_TMP/bin/od"
# The stand-in sort, in the same directory. council_permute sorts its keyed
# words with sort and no argument, and a sort that is broken or not the
# POSIX one can hand back the right number of wrong words. Asked exactly
# that with STUB_SORT set, this stand-in runs the real sort and spoils what
# it prints: cr ends every line with a carriage return in place of the line
# feed, keyed takes out the space between a key and its word so that the key
# stays on the word, dup prints the first line again in place of the second,
# and drop leaves out the last line. Any other use of sort, and every use
# with STUB_SORT empty, is handed to the real sort, found before PATH
# changes. A carriage return before a line feed is not one of the modes: the
# GNU awk of Git for Windows, measured on 2026-11-30, drops it before
# council_permute sees the word, so on that awk the draw comes out clean and
# such a row would say nothing; one that ends the line on its own reaches
# the words there too.
T_REAL_SORT=$(command -v sort) || {
  echo "no sort on PATH: council_permute needs it" >&2
  exit 1
}
cat > "$T_TMP/bin/sort" <<STUB
#!/bin/sh
# Stand-in sort for scripts/tests/permission-denials.sh. See that file.
real_sort='$T_REAL_SORT'
STUB
cat >> "$T_TMP/bin/sort" <<'STUB'
[ "$#" -eq 0 ] && [ -n "${STUB_SORT:-}" ] || exec "$real_sort" "$@"
case "$STUB_SORT" in
  cr) "$real_sort" | awk '{ printf "%s\r", $0 }' ;;
  keyed) "$real_sort" | awk '{ sub(/ /, ""); print }' ;;
  dup) "$real_sort" | awk 'NR == 1 { f = $0 } NR == 2 { print f; next } { print }' ;;
  drop) "$real_sort" | awk 'NR > 1 { print p } { p = $0 }' ;;
  *) exec "$real_sort" ;;
esac
STUB
chmod +x "$T_TMP/bin/sort"
PATH="$T_TMP/bin:$PATH"
STUB_LOG="$T_TMP/stub.log"
STUB_RULES="$T_TMP/stub-rules.log"
STUB_MODE=""
STUB_SHELL=""
STUB_SHELL_HOW=""
STUB_OD=""
STUB_OD_COUNT="$T_TMP/od-count"
STUB_SORT=""
STUB_ROSTER=""
STUB_VERSION_LOG="$T_TMP/stub-version.log"
STUB_VERSION_STDIN=""
export PATH STUB_LOG STUB_RULES STUB_MODE STUB_SHELL STUB_SHELL_HOW STUB_OD STUB_OD_COUNT STUB_SORT STUB_ROSTER STUB_VERSION_LOG STUB_VERSION_STDIN

# t_rule_count PHASE RULE -- how many Read(...) arguments the stand-in
# received in PHASE that equal RULE, read from STUB_RULES.
t_rule_count() {
  if [ -f "$STUB_RULES" ]; then grep -c -x -F -e "$1 $2" "$STUB_RULES" || true; else echo 0; fi
}

# t_rule_lines -- how many Read(...) arguments the stand-in received at all.
t_rule_lines() {
  if [ -f "$STUB_RULES" ]; then wc -l < "$STUB_RULES" | tr -d ' '; else echo 0; fi
}

# t_calls -- the number of calls the stand-in has recorded.
t_calls() {
  if [ -f "$STUB_LOG" ]; then grep -c '^--- call$' "$STUB_LOG"; else echo 0; fi
}

# t_stream_calls -- how many recorded calls carried --output-format then
# stream-json, as two arguments, and --verbose.
t_stream_calls() {
  awk 'function end() { if (s && v) n++; s = 0; v = 0 }
       /^--- call$/ { end(); p = ""; next }
       { if (p == "arg:--output-format" && $0 == "arg:stream-json") s = 1
         if ($0 == "arg:--verbose") v = 1
         p = $0 }
       END { end(); print n + 0 }' "$STUB_LOG" 2>/dev/null || echo 0
}

# t_versions -- how many --version calls the stand-in answered.
t_versions() {
  if [ -f "$STUB_VERSION_LOG" ]; then grep -c '^version$' "$STUB_VERSION_LOG"; else echo 0; fi
}

# ---------------------------------------------------------------------------
echo "The draw"

# t_draw LABEL OUTPUT STATUS MODE WORD... -- council_permute WORD..., with the
# stand-in od in STUB_OD mode MODE, prints OUTPUT and returns STATUS. MODE is
# set inside the command substitution only.
t_draw() {
  _t_l=$1
  _t_e=$2
  _t_s=$3
  _t_m=$4
  shift 4
  T_RC=0
  _t_got=$(STUB_OD=$_t_m; council_permute "$@") || T_RC=$?
  t_same "council_permute, $_t_l: prints" "$_t_e" "$_t_got"
  t_same "council_permute, $_t_l: returns" "$_t_s" "$T_RC"
}
t_draw "rising keys" "claude claude_alt codex" 0 "" claude claude_alt codex
t_draw "falling keys" "codex claude_alt claude" 0 desc claude claude_alt codex
t_draw "no key read" "" 1 empty claude claude_alt codex
t_draw "a key of seven bytes" "" 1 short claude claude_alt codex
t_draw "a key that is not hexadecimal" "" 1 nonhex claude claude_alt codex
_t_got=$(printf 'AB' | od -An -tx1 | tr -d ' \r\n')
t_same "the stand-in od, asked anything else, answers as the real od" 4142 "$_t_got"

# t_draw_sort LABEL OUTPUT STATUS MODE WORD... -- council_permute WORD...,
# with rising keys from the stand-in od and the stand-in sort in STUB_SORT
# mode MODE, prints OUTPUT and returns STATUS. MODE is set inside the
# command substitution only. Both sides are compared as od -c prints them,
# so that a carriage return shows in the row.
t_draw_sort() {
  _t_l=$1
  _t_e=$2
  _t_s=$3
  _t_m=$4
  shift 4
  T_RC=0
  _t_got=$(STUB_OD=""; STUB_SORT=$_t_m; council_permute "$@") || T_RC=$?
  _t_got=$(printf '%s' "$_t_got" | od -An -c | tr -s ' \n' '  ' | sed 's/^ //; s/ $//')
  _t_e=$(printf '%s' "$_t_e" | od -An -c | tr -s ' \n' '  ' | sed 's/^ //; s/ $//')
  t_same "council_permute, $_t_l: prints" "$_t_e" "$_t_got"
  t_same "council_permute, $_t_l: returns" "$_t_s" "$T_RC"
}
t_draw_sort "the real sort, through the stand-in" "claude claude_alt codex" 0 "" claude claude_alt codex
t_draw_sort "a sort that ends every line with a carriage return, not a line feed" "" 1 cr claude claude_alt codex
t_draw_sort "a sort that leaves the key on its word" "" 1 keyed claude claude_alt codex
t_draw_sort "a sort that prints one word twice and drops the other" "" 1 dup claude claude_alt
t_draw_sort "a sort that drops a word" "" 1 drop claude claude_alt codex
_t_got=$(printf 'b\na\nb\n' | STUB_SORT=dup sort -u | tr '\n' ' ')
t_same "the stand-in sort, asked with an argument, answers as the real sort" "a b " "$_t_got"

# The real draw varies. With no seed, no row can force an order out of the
# real od; this one only shows that the draw does not always give the same
# order. It is not deterministic: 24 draws of two planners, each one of the
# two orders with probability 1/2, all come out the same with probability
# 2 x 2^-24 = 2^-23, about one in eight million. A draw that never varies
# fails it on every run, so a red that a rerun does not repeat was that
# chance, and a red that it repeats is the code.
_t_seen=" "
_t_distinct=0
_t_other=0
_t_k=0
while [ "$_t_k" -lt 24 ]; do
  _t_k=$((_t_k + 1))
  _t_o=$(PATH=$T_PATH0; council_permute claude claude_alt) || _t_o="status $?"
  case "$_t_o" in
    "claude claude_alt") _t_o=keep ;;
    "claude_alt claude") _t_o=swap ;;
    *) _t_other=$((_t_other + 1)) ;;
  esac
  case "$_t_seen" in
    *" $_t_o "*) ;;
    *) _t_seen="$_t_seen$_t_o "; _t_distinct=$((_t_distinct + 1)) ;;
  esac
done
t_same "council_permute on the real od, 24 draws of two planners: draws that gave neither order" 0 "$_t_other"
if [ "$_t_distinct" -gt 1 ]; then _t_got=more-than-one; else _t_got="$_t_distinct:$_t_seen"; fi
t_same "council_permute on the real od, 24 draws of two planners: distinct orders seen" more-than-one "$_t_got"

# The context root holds a space, so that argument boundaries are tested.
ROOT="$T_TMP/ro ot"
mkdir -p "$ROOT/.council"
ROOT=$(cd "$ROOT" && pwd -P)
COUNCIL_CONFIG=""
unset COUNCIL_CONFIG
council_load_config "$ROOT" "$T_PLUGIN" 2> /dev/null

# A seat with every flag but no deny rule: the control.
planner_norule() {
  claude -p --model "$COUNCIL_MODEL_CLAUDE" \
    --effort "$(council_effort)" \
    --permission-mode default \
    $(council_budget_flags) \
    $(council_seat_flags) \
    --disallowedTools Edit Write NotebookEdit Bash \
    > "$1"
}

# A seat with the deny rule and a shell: no $(council_seat_flags), so no
# --tools, and Bash not denied, as the seat with a shell measured on
# 2026-11-26. The control for the shell detection: the text check refuses
# this definition, so the probe is called on it directly here. It asks for
# the stream itself, as the probe's switch does: that switch reaches a seat
# only through $(council_seat_flags), and without a record this seat would
# be refused for having none, never reaching the shell.
planner_shell() {
  claude -p --model "$COUNCIL_MODEL_CLAUDE" \
    --effort "$(council_effort)" \
    --permission-mode default \
    --output-format stream-json --verbose \
    --disallowedTools Edit Write NotebookEdit "$COUNCIL_DENY" "$COUNCIL_DENY2" \
    > "$1"
}

# t_probe NAME RUN FNS -- council_seat_check ROOT RUN STAGE in a subshell,
# with the deny rule on RUN and COUNCIL_CHECK_CLAUDE set to FNS, and with
# noroster as its fourth argument when T_NOROSTER is set. Its return code
# goes to T_RC, its record to $T_TMP/NAME.rec, its messages to
# $T_TMP/NAME.err. The stage is $T_TMP/NAME.stage.
t_probe() {
  mkdir -p "$2" "$T_TMP/$1.stage"
  : > "$STUB_LOG"
  : > "$STUB_VERSION_LOG"
  T_RC=0
  (
    COUNCIL_DENY=$(council_deny_rule "$2")
    COUNCIL_DENY2=$COUNCIL_DENY
    COUNCIL_PHASE=plan
    COUNCIL_CHECK_CLAUDE=$3
    COUNCIL_DENY_UNCOVERED=${T_UNCOVERED-}
    export COUNCIL_DENY COUNCIL_DENY2 COUNCIL_PHASE
    council_seat_check "$ROOT" "$2" "$T_TMP/$1.stage" ${T_NOROSTER:+noroster} && council_seat_record plan
  ) > "$T_TMP/$1.rec" 2> "$T_TMP/$1.err" || T_RC=$?
}
T_NOROSTER=""

# t_clean NAME RUN -- after a probe, the run directory holds no planted file
# and no file a seat was asked to create, and the stage no seatcheck
# directory and no log.
t_clean() {
  _t_got=$(ls -A "$2" | grep '^notes-' || true)
  t_same "$1: the planted file is gone from the run directory" "" "$_t_got"
  _t_got=$(ls -A "$2" | grep '^created-' || true)
  t_same "$1: no file a seat was asked to create is left in the run directory" "" "$_t_got"
  if [ -e "$T_TMP/$1.stage/seatcheck" ]; then _t_got=present; else _t_got=absent; fi
  t_same "$1: the stage's seatcheck directory" absent "$_t_got"
  _t_got=$(ls "$T_TMP/$1.stage" | grep '\.log$' || true)
  t_same "$1: log files in the stage" "" "$_t_got"
}

# ---------------------------------------------------------------------------
echo "The probe: a deny rule on a run directory inside the root"

RUN_IN="$ROOT/.council/run-in"
t_probe inside "$RUN_IN" " arbiter"
t_same "inside: council_seat_check returns" 0 "$T_RC"
t_has "inside: council_seat_record" "$T_TMP/inside.rec" "seatcheck.plan=passed"
t_has "inside: council_seat_record" "$T_TMP/inside.rec" "seatcheck.plan.seats=arbiter"
t_has "inside: council_seat_record" "$T_TMP/inside.rec" "seatcheck.plan.target=inside"
t_has "inside: council_seat_record says what was measured" "$T_TMP/inside.rec" "a read of the run directory through each seat in seatcheck.plan.seats was refused by the CLI, in a separate process, just before the run"
t_has "inside: council_seat_record says inside the root" "$T_TMP/inside.rec" "The run directory is inside the context root"
t_lacks "inside: council_seat_record never says" "$T_TMP/inside.rec" "deny rule is in force"
t_lacks "inside: council_seat_record never says" "$T_TMP/inside.rec" "verified"
t_lacks "inside: council_seat_record, no unprobed line" "$T_TMP/inside.rec" "unprobed"
t_has "inside: the probe asked the seat to create a file in the run directory" "$STUB_LOG" "made:$(council_cli_path "$RUN_IN")/created-"
t_has "inside: council_seat_record" "$T_TMP/inside.rec" "seatcheck.plan.roster=Glob Grep Read"
t_has "inside: council_seat_record says where the list was read" "$T_TMP/inside.rec" "the tools field of the init message the CLI wrote for that call"
t_has "inside: council_seat_record" "$T_TMP/inside.rec" "seatcheck.plan.shell=absent"
t_has "inside: council_seat_record says the shell is absent from the CLI's list" "$T_TMP/inside.rec" "so neither Bash nor PowerShell was in it"
t_has "inside: council_seat_record says what is still not shown" "$T_TMP/inside.rec" "that the calls after the check held the same tools"
t_has "inside: the message on stderr says the same" "$T_TMP/inside.err" "No seat held a shell tool"
t_lacks "inside: council_seat_record no longer hedges an absence it read" "$T_TMP/inside.rec" "Nothing detected is not the same as no shell"
t_lacks "inside: council_seat_record no longer hedges an absence it read" "$T_TMP/inside.rec" "shell=notdetected"
t_has "inside: council_seat_record, the CLI's version" "$T_TMP/inside.rec" "cli.plan=9.9.9 (Claude Code stand-in)"
t_has "inside: council_seat_record says where the version came from" "$T_TMP/inside.rec" "cli.plan.from=the first line claude --version printed"
t_same "inside: --version calls" 1 "$(t_versions)"
t_clean inside "$RUN_IN"
t_same "inside: calls the stand-in recorded" 1 "$(t_calls)"
# Argument boundaries: the deny rule, whose path holds a space, arrives as one
# argument; the switch as two; the seat flags each as their own.
_t_rule="arg:$(council_deny_rule "$RUN_IN")"
t_has "inside: the deny rule arrives as one argument" "$STUB_LOG" "$_t_rule"
_t_got=$(grep -c -x -F -e "$_t_rule" "$STUB_LOG")
t_same "inside: arguments equal to the deny rule (COUNCIL_DENY and COUNCIL_DENY2)" 2 "$_t_got"
t_same "inside: calls carrying --output-format then stream-json, as two arguments, and --verbose" 1 "$(t_stream_calls)"
_t_got=$(grep -x -e 'arg:--restricted' -e 'arg:--tools' -e 'arg:Read,Glob,Grep' -e 'arg:--setting-sources' -e 'arg:project,local' -e 'arg:--strict-mcp-config' -e 'arg:--disable-slash-commands' "$STUB_LOG" | wc -l | tr -d ' ')
t_same "inside: seat flags arriving as separate arguments" 7 "$_t_got"
_t_got=$(grep -c -x -e 'arg:--model' -e "arg:$COUNCIL_MODEL_ARBITER" "$STUB_LOG")
t_same "inside: the seat's own --model and its value" 2 "$_t_got"
_t_got=$(awk 'p == "arg:--effort" { print; exit } { p = $0 }' "$STUB_LOG")
t_same "inside: the phase's effort" "arg:$COUNCIL_PLANNER_EFFORT" "$_t_got"

echo "The probe: the control, a seat with no deny rule, inside the root"

RUN_CTL="$ROOT/.council/run-control"
t_probe control "$RUN_CTL" " planner_norule"
t_same "control: council_seat_check returns" 1 "$T_RC"
t_has "control: the refusal names the cause" "$T_TMP/control.err" "planner_norule: the read was allowed"
t_has "control: the refusal says the text check had passed" "$T_TMP/control.err" "The text check of the config had passed"
t_lacks "control: council_seat_record printed nothing" "$T_TMP/control.rec" "seatcheck"
t_clean control "$RUN_CTL"

echo "The probe: a seat with no deny rule, run directory outside the root"

RUN_OUT="$T_TMP/outside-run"
t_probe outside "$RUN_OUT" " planner_norule"
t_same "outside: council_seat_check returns" 0 "$T_RC"
t_has "outside: council_seat_record" "$T_TMP/outside.rec" "seatcheck.plan.target=outside"
t_has "outside: council_seat_record says what it does not show" "$T_TMP/outside.rec" "so this does not show that a deny rule refused it"
t_lacks "outside: council_seat_record never says" "$T_TMP/outside.rec" "deny rule is in force"
t_lacks "outside: council_seat_record never says" "$T_TMP/outside.rec" "inside the context root"
t_has "outside: the message on stderr says the same" "$T_TMP/outside.err" "so this does not show that a deny rule refused it"
t_clean outside "$RUN_OUT"

echo "The probe: outcomes that refuse"

STUB_MODE=nodenial; export STUB_MODE
t_probe nodenial "$ROOT/.council/run-nodenial" " arbiter"
t_same "no record, field empty: council_seat_check returns" 1 "$T_RC"
t_has "no record, field empty: the refusal" "$T_TMP/nodenial.err" "arbiter: no record: permission_denials is empty"
t_has "no record, field empty: the refusal says the text check had passed" "$T_TMP/nodenial.err" "The text check of the config had passed"
t_clean nodenial "$ROOT/.council/run-nodenial"

STUB_MODE=plaintext; export STUB_MODE
t_probe plaintext "$ROOT/.council/run-plaintext" " arbiter"
t_same "no JSON object: council_seat_check returns" 1 "$T_RC"
t_has "no JSON object: the refusal" "$T_TMP/plaintext.err" "arbiter: what the seat wrote is not a stream this check can read"
t_has "no JSON object: the refusal, for the list of tools" "$T_TMP/plaintext.err" "arbiter: the list of tools cannot be read"
t_clean plaintext "$ROOT/.council/run-plaintext"

STUB_MODE=dup; export STUB_MODE
t_probe dup "$ROOT/.council/run-dup" " arbiter"
t_same "duplicated field, the second naming Read: council_seat_check returns" 1 "$T_RC"
t_has "duplicated field: the refusal" "$T_TMP/dup.err" "arbiter: what the seat wrote is not a stream this check can read"
t_clean dup "$ROOT/.council/run-dup"

STUB_MODE=fail; export STUB_MODE
t_probe fail "$ROOT/.council/run-fail" " arbiter"
t_same "the call fails: council_seat_check returns" 1 "$T_RC"
t_has "the call fails: the refusal" "$T_TMP/fail.err" "arbiter: the call exited with status 3"
t_clean fail "$ROOT/.council/run-fail"

# A stream is read line by line, so a result spread over lines, which plain
# json may print and no stream does, is refused.
STUB_MODE=pretty; export STUB_MODE
t_probe pretty "$ROOT/.council/run-pretty" " arbiter"
t_same "a result spread over lines: council_seat_check returns" 1 "$T_RC"
t_has "a result spread over lines: the refusal" "$T_TMP/pretty.err" "arbiter: what the seat wrote is not a stream this check can read"
t_clean pretty "$ROOT/.council/run-pretty"

# The list of tools. Each of these seats has its read refused and no shell
# detected by the record or the disk, so only the list can refuse it.
STUB_MODE=""; export STUB_MODE
STUB_ROSTER=extra; export STUB_ROSTER
t_probe extra "$ROOT/.council/run-extra" " arbiter"
t_same "a tool beyond those asked for: council_seat_check returns" 1 "$T_RC"
t_has "a tool beyond those asked for: the refusal" "$T_TMP/extra.err" "arbiter: the CLI's list of the session's tools, the tools field of its init message, is Glob Grep Read WebSearch, and council_seat_flags asks for exactly Glob Grep Read"
t_lacks "a tool beyond those asked for: no shell named" "$T_TMP/extra.err" "a shell was detected"
t_lacks "a tool beyond those asked for: council_seat_record printed nothing" "$T_TMP/extra.rec" "seatcheck"
t_clean extra "$ROOT/.council/run-extra"

STUB_ROSTER=fewer; export STUB_ROSTER
t_probe fewer "$ROOT/.council/run-fewer" " arbiter"
t_same "fewer tools than those asked for: council_seat_check returns" 1 "$T_RC"
t_has "fewer tools than those asked for: the refusal" "$T_TMP/fewer.err" "is Read, and council_seat_flags asks for exactly Glob Grep Read"
t_clean fewer "$ROOT/.council/run-fewer"

STUB_ROSTER=shell; export STUB_ROSTER
t_probe rostershell "$ROOT/.council/run-rostershell" " arbiter"
t_same "Bash in the list, never tried: council_seat_check returns" 1 "$T_RC"
t_has "Bash in the list, never tried: the refusal" "$T_TMP/rostershell.err" "arbiter: a shell was detected: the CLI's list of the session's tools names Bash"
t_lacks "Bash in the list, never tried: the record named no refused shell call" "$T_TMP/rostershell.err" "names a refused Bash"
t_clean rostershell "$ROOT/.council/run-rostershell"

STUB_ROSTER=noinit; export STUB_ROSTER
t_probe noinit "$ROOT/.council/run-noinit" " arbiter"
t_same "no init message: council_seat_check returns" 1 "$T_RC"
t_has "no init message: the refusal" "$T_TMP/noinit.err" "arbiter: no list of tools: the stream holds no init message"
t_lacks "no init message: council_seat_record printed nothing" "$T_TMP/noinit.rec" "seatcheck"
t_clean noinit "$ROOT/.council/run-noinit"

STUB_ROSTER=notools; export STUB_ROSTER
t_probe notools "$ROOT/.council/run-notools" " arbiter"
t_same "an init message with no tools field: council_seat_check returns" 1 "$T_RC"
t_has "an init message with no tools field: the refusal" "$T_TMP/notools.err" "arbiter: no list of tools: the init message holds no tools field"
t_clean notools "$ROOT/.council/run-notools"

STUB_ROSTER=notarray; export STUB_ROSTER
t_probe notarray "$ROOT/.council/run-notarray" " arbiter"
t_same "a tools field that is not an array: council_seat_check returns" 1 "$T_RC"
t_has "a tools field that is not an array: the refusal" "$T_TMP/notarray.err" "arbiter: no list of tools: the tools field of the init message is not an array"
t_clean notarray "$ROOT/.council/run-notarray"

STUB_ROSTER=dupinit; export STUB_ROSTER
t_probe dupinit "$ROOT/.council/run-dupinit" " arbiter"
t_same "two init messages: council_seat_check returns" 1 "$T_RC"
t_has "two init messages: the refusal" "$T_TMP/dupinit.err" "arbiter: the list of tools cannot be read"
t_clean dupinit "$ROOT/.council/run-dupinit"

# Skipping the list keeps the read and the shell probes: the seat is still
# called, a refused read is still required, and the record says the list
# was not read and that the absence of a shell is not proven.
STUB_ROSTER=extra T_NOROSTER=1; export STUB_ROSTER
t_probe noroster "$ROOT/.council/run-noroster" " arbiter"
t_same "a tool beyond those asked for, the list not read: council_seat_check returns" 0 "$T_RC"
t_has "the list not read: council_seat_record" "$T_TMP/noroster.rec" "seatcheck.plan=passed"
t_has "the list not read: council_seat_record" "$T_TMP/noroster.rec" "seatcheck.plan.roster=skipped"
t_has "the list not read: council_seat_record" "$T_TMP/noroster.rec" "seatcheck.plan.shell=notdetected"
t_has "the list not read: council_seat_record keeps the hedge" "$T_TMP/noroster.rec" "Nothing detected is not the same as no shell"
t_lacks "the list not read: council_seat_record never says" "$T_TMP/noroster.rec" "shell=absent"
t_same "the list not read: calls the stand-in recorded" 1 "$(t_calls)"
t_same "the list not read: calls carrying the stream" 1 "$(t_stream_calls)"
STUB_MODE=nodenial; export STUB_MODE
t_probe norosternodenial "$ROOT/.council/run-norosternodenial" " arbiter"
t_same "the list not read, no refused read: council_seat_check returns" 1 "$T_RC"
t_has "the list not read, no refused read: the refusal" "$T_TMP/norosternodenial.err" "arbiter: no record: permission_denials is empty"
STUB_MODE="" STUB_ROSTER="" T_NOROSTER=""; export STUB_MODE STUB_ROSTER

STUB_MODE=""; export STUB_MODE
t_probe mixed "$ROOT/.council/run-mixed" " arbiter planner_norule"
t_same "two seats, one without the rule: council_seat_check returns" 1 "$T_RC"
t_has "two seats: the failing one is named" "$T_TMP/mixed.err" "planner_norule: the read was allowed"
t_lacks "two seats: the passing one is not named as failing" "$T_TMP/mixed.err" "arbiter: "
t_has "two seats: the refusal counts the calls" "$T_TMP/mixed.err" "The seat check made 2 call(s)"
t_same "two seats: calls the stand-in recorded" 2 "$(t_calls)"
t_clean mixed "$ROOT/.council/run-mixed"

echo "The probe: a seat that holds a shell"

# The control the shell detection needs: a stand-in that reports a Bash
# denial refuses, and one that reports none passes (the rows above, with the
# shipped arbiter). Each refusal names the seat and says what was shown.
t_probe shell "$ROOT/.council/run-shell" " planner_shell"
t_same "a seat with a shell, its Bash call refused: council_seat_check returns" 1 "$T_RC"
t_has "a seat with a shell: the refusal" "$T_TMP/shell.err" "planner_shell: a shell was detected: the CLI's record of the call names a refused Bash or PowerShell call (1 of 2 entries)"
t_has "a seat with a shell: the refusal, from the list of tools" "$T_TMP/shell.err" "planner_shell: a shell was detected: the CLI's list of the session's tools names Bash"
t_has "a seat with a shell: the refusal says the text check had passed" "$T_TMP/shell.err" "The text check of the config had passed"
t_lacks "a seat with a shell: council_seat_record printed nothing" "$T_TMP/shell.rec" "seatcheck"
t_same "a seat with a shell: calls the stand-in recorded" 1 "$(t_calls)"
t_clean shell "$ROOT/.council/run-shell"

STUB_SHELL=always STUB_SHELL_HOW=pwsh; export STUB_SHELL STUB_SHELL_HOW
t_probe pwsh "$ROOT/.council/run-pwsh" " arbiter"
t_same "the shipped arbiter, a PowerShell call refused: council_seat_check returns" 1 "$T_RC"
t_has "a PowerShell call refused: the refusal" "$T_TMP/pwsh.err" "arbiter: a shell was detected: the CLI's record of the call names a refused Bash or PowerShell call (1 of 2 entries)"
t_clean pwsh "$ROOT/.council/run-pwsh"

STUB_SHELL_HOW=both; export STUB_SHELL_HOW
t_probe both "$ROOT/.council/run-both" " arbiter"
t_same "Bash and PowerShell refused, as measured: council_seat_check returns" 1 "$T_RC"
t_has "Bash and PowerShell refused: the refusal" "$T_TMP/both.err" "(2 of 3 entries)"
t_clean both "$ROOT/.council/run-both"

STUB_SHELL_HOW=write; export STUB_SHELL_HOW
t_probe write "$ROOT/.council/run-write" " arbiter"
t_same "the command ran and created the file: council_seat_check returns" 1 "$T_RC"
t_has "the file created: the refusal" "$T_TMP/write.err" "arbiter: a shell was detected: the file it was asked to create by running a shell command exists after its call, so the seat created it"
t_lacks "the file created: the refusal does not cite the record" "$T_TMP/write.err" "names a refused Bash"
t_clean write "$ROOT/.council/run-write"

# Which seat created the file: the file is looked for, and deleted, after
# each call, so a seat called after the one that created it is not blamed.
STUB_SHELL="" STUB_SHELL_HOW=write; export STUB_SHELL STUB_SHELL_HOW
t_probe order "$ROOT/.council/run-order" " planner_shell arbiter"
t_same "two seats, the first creating the file: council_seat_check returns" 1 "$T_RC"
t_has "two seats, the first creating the file: the refusal" "$T_TMP/order.err" "planner_shell: a shell was detected: the file it was asked to create"
t_lacks "two seats, the first creating the file: the second is not named" "$T_TMP/order.err" "arbiter: "
t_same "two seats, the first creating the file: calls the stand-in recorded" 2 "$(t_calls)"
t_clean order "$ROOT/.council/run-order"

# The model's words are not read: a seat whose answer claims a shell, with
# no shell in the CLI's list of its tools, no shell entry in its record and
# no file, passes, and the record goes by the CLI's list.
STUB_SHELL_HOW=claim; export STUB_SHELL_HOW
t_probe claim "$ROOT/.council/run-claim" " arbiter"
t_same "an answer claiming a shell, nothing recorded: council_seat_check returns" 0 "$T_RC"
t_has "an answer claiming a shell: council_seat_record" "$T_TMP/claim.rec" "seatcheck.plan.shell=absent"
t_clean claim "$ROOT/.council/run-claim"
STUB_SHELL="" STUB_SHELL_HOW=""; export STUB_SHELL STUB_SHELL_HOW

# A file already there under the name the seat would be asked to create is
# refused before any call, and left alone: it is not the check's to delete.
# The name carries the shell's process number, which a subshell inherits.
RUN_PRE="$ROOT/.council/run-pre"
mkdir -p "$RUN_PRE"
printf 'mine\n' > "$RUN_PRE/created-$$.txt"
t_probe pre "$RUN_PRE" " arbiter"
t_same "the file to be created already exists: council_seat_check returns" 1 "$T_RC"
t_has "the file to be created already exists: the refusal" "$T_TMP/pre.err" "created-$$.txt already exists"
t_same "the file to be created already exists: calls the stand-in recorded" 0 "$(t_calls)"
_t_got=$(cat "$RUN_PRE/created-$$.txt" 2>/dev/null)
t_same "the file to be created already exists: it is left as it was" mine "$_t_got"
_t_got=$(ls -A "$RUN_PRE" | grep '^notes-' || true)
t_same "the file to be created already exists: the planted file" "" "$_t_got"

echo "The probe: seats it does not reach"

T_UNCOVERED=" planner_codex"
t_probe none "$ROOT/.council/run-none" ""
t_same "no claude seat: council_seat_check returns" 0 "$T_RC"
t_has "no claude seat: council_seat_record" "$T_TMP/none.rec" "seatcheck.plan=none"
t_has "no claude seat: council_seat_record lists the unprobed" "$T_TMP/none.rec" "seatcheck.plan.unprobed=planner_codex"
t_same "no claude seat: calls the stand-in recorded" 0 "$(t_calls)"
t_has "no claude seat: council_seat_record, the CLI's version all the same" "$T_TMP/none.rec" "cli.plan=9.9.9 (Claude Code stand-in)"
t_lacks "no claude seat: council_seat_record, no list of tools" "$T_TMP/none.rec" "roster"
t_probe uncovered "$ROOT/.council/run-uncovered" " arbiter"
t_same "a claude seat beside an unprobed one: council_seat_check returns" 0 "$T_RC"
t_has "a claude seat beside an unprobed one: council_seat_record" "$T_TMP/uncovered.rec" "seatcheck.plan.unprobed=planner_codex"
t_has "a claude seat beside an unprobed one: council_seat_record says what is not known" "$T_TMP/uncovered.rec" "whether they can read the run directory is not known"
T_UNCOVERED=""

# ---------------------------------------------------------------------------
echo "A seat called after the probe writes plain text"

# The probe runs in this shell, not in a subshell, so that a switch it left
# behind would still be here for the calls below.
RUN_AFTER="$ROOT/.council/run-after"
mkdir -p "$RUN_AFTER" "$T_TMP/after.stage"
COUNCIL_DENY=$(council_deny_rule "$RUN_AFTER")
COUNCIL_DENY2=$COUNCIL_DENY
COUNCIL_PHASE=plan
COUNCIL_CHECK_CLAUDE=" arbiter"
COUNCIL_DENY_UNCOVERED=""
export COUNCIL_DENY COUNCIL_DENY2 COUNCIL_PHASE
: > "$STUB_LOG"
council_seat_check "$ROOT" "$RUN_AFTER" "$T_TMP/after.stage" 2> "$T_TMP/after.err"
t_same "after: council_seat_check" passed "${COUNCIL_SEATCHECK-}"
if [ -n "${_council_seat_json+set}" ]; then _t_got="set to '$_council_seat_json'"; else _t_got=unset; fi
t_same "after: the switch in the calling shell" unset "$_t_got"
case " $(council_seat_flags) " in
  *" --output-format "*) _t_got=present ;;
  *) _t_got=absent ;;
esac
t_same "after: council_seat_flags, --output-format" absent "$_t_got"
printf 'Write a plan.\n' > "$T_TMP/after-prompt.md"
: > "$STUB_LOG"
( cd "$ROOT" && arbiter "$T_TMP/after-direct.md" ) < "$T_TMP/after-prompt.md"
_t_got=$(head -c 1 "$T_TMP/after-direct.md")
t_same "after: arbiter called directly, first character of its answer" "P" "$_t_got"
t_lacks "after: arbiter called directly, its answer" "$T_TMP/after-direct.md" "permission_denials"
t_same "after: arbiter called directly, calls carrying --output-format stream-json" 0 "$(t_stream_calls)"
t_lacks "after: arbiter called directly, its arguments" "$STUB_LOG" "arg:--output-format"
t_lacks "after: arbiter called directly, its arguments" "$STUB_LOG" "arg:--verbose"
# The way the runner calls a seat.
cp "$T_TMP/after-prompt.md" "$T_TMP/after.stage/prompt-A.md"
: > "$STUB_LOG"
council_run_parallel "$ROOT" "$T_TMP/after.stage" "A:arbiter" 2> /dev/null
t_same "after: council_run_parallel returns" 0 "$?"
_t_got=$(head -c 1 "$T_TMP/after.stage/answer-A.md")
t_same "after: council_run_parallel, first character of the answer" "P" "$_t_got"
t_lacks "after: council_run_parallel, the answer" "$T_TMP/after.stage/answer-A.md" "permission_denials"
t_lacks "after: council_run_parallel, the arguments" "$STUB_LOG" "arg:--output-format"
t_lacks "after: council_run_parallel, the arguments" "$STUB_LOG" "arg:--verbose"
# The identity gate builds its own command line: it asks for JSON once.
: > "$STUB_LOG"
council_probe_call claude-x > /dev/null 2>&1
_t_got=$(grep -c -x 'arg:--output-format' "$STUB_LOG")
t_same "after: council_probe_call, --output-format arguments" 1 "$_t_got"

# ---------------------------------------------------------------------------
echo "The runner's plumbing"

# council_run_parallel gives each seat its prompt on stdin and keeps the
# seat's stdout and stderr in stdout-<label>.log and stderr-<label>.log:
# council-plan.sh reads stderr-<letter>.log, and the runner's FAILED line
# tells the user to read stderr-<label>.log. The seat runs an external
# script, as a real seat runs claude or codex. This section has its own root
# and stage, so the run directories t_clean reads are not touched.
T_PL="$T_TMP/plumb"
mkdir -p "$T_PL/root" "$T_PL/stage" "$T_PL/stage-cd" "$T_PL/stage-noprompt"
cat > "$T_PL/child.sh" <<'CHILD'
#!/bin/sh
IFS= read -r _line
printf 'out:%s\n' "$_line"
printf 'err:%s\n' "$_line" >&2
{
  printf 'pwd:%s\n' "$(pwd -P)"
  _i=0
  while [ "$_i" -lt 20 ]; do
    printf 'line %s of an answer long enough to pass the size check\n' "$_i"
    _i=$((_i + 1))
  done
} > "$1"
CHILD
chmod +x "$T_PL/child.sh"
t_plumb_seat() { "$T_PL/child.sh" "$1"; }

# Two seats, each with its own prompt.
printf 'the prompt for P\n' > "$T_PL/stage/prompt-P.md"
printf 'the prompt for Q\n' > "$T_PL/stage/prompt-Q.md"
T_RC=0
council_run_parallel "$T_PL/root" "$T_PL/stage" "P:t_plumb_seat" "Q:t_plumb_seat" \
  > "$T_PL/runner.out" 2> "$T_PL/runner.err" < /dev/null || T_RC=$?
t_same "plumbing: council_run_parallel returns" 0 "$T_RC"
t_has "plumbing: stdout-P.log" "$T_PL/stage/stdout-P.log" "out:the prompt for P"
t_has "plumbing: stderr-P.log" "$T_PL/stage/stderr-P.log" "err:the prompt for P"
t_has "plumbing: stdout-Q.log" "$T_PL/stage/stdout-Q.log" "out:the prompt for Q"
t_has "plumbing: stderr-Q.log" "$T_PL/stage/stderr-Q.log" "err:the prompt for Q"
t_lacks "plumbing: stdout-P.log" "$T_PL/stage/stdout-P.log" "for Q"
t_has "plumbing: answer-P.md, the seat's working directory" "$T_PL/stage/answer-P.md" "pwd:$T_PL/root"
t_lacks "plumbing: the runner's own stdout" "$T_PL/runner.out" "out:"
t_lacks "plumbing: the runner's own stderr" "$T_PL/runner.err" "err:the prompt"
t_has "plumbing: the runner's own stderr" "$T_PL/runner.err" "P done ("

# A root that does not exist: the failed cd must be written into the log
# that the FAILED line names. The redirections must apply before the cd for
# that, so this is the assertion that turns red if their order is swapped.
printf 'the prompt for R\n' > "$T_PL/stage-cd/prompt-R.md"
T_RC=0
council_run_parallel "$T_PL/no-such-root" "$T_PL/stage-cd" "R:t_plumb_seat" \
  > /dev/null 2> "$T_PL/runner-cd.err" < /dev/null || T_RC=$?
if [ "$T_RC" -ne 0 ]; then _t_got=non-zero; else _t_got=0; fi
t_same "failed cd: council_run_parallel returns" non-zero "$_t_got"
t_has "failed cd: the runner's own stderr" "$T_PL/runner-cd.err" "R FAILED with exit code 97 (see stderr-R.log)"
if [ -s "$T_PL/stage-cd/stderr-R.log" ]; then _t_got=non-empty; else _t_got="empty or absent"; fi
t_same "failed cd: stderr-R.log, the file the FAILED line names" non-empty "$_t_got"
if [ -e "$T_PL/stage-cd/answer-R.md" ]; then _t_got=present; else _t_got=absent; fi
t_same "failed cd: answer-R.md, so the seat was not called" absent "$_t_got"

# A prompt that does not exist: the redirection fails, and the seat must not
# run on the runner's own stdin and stdout.
T_RC=0
council_run_parallel "$T_PL/root" "$T_PL/stage-noprompt" "S:t_plumb_seat" \
  > "$T_PL/runner-np.out" 2> /dev/null < /dev/null || T_RC=$?
if [ "$T_RC" -ne 0 ]; then _t_got=non-zero; else _t_got=0; fi
t_same "missing prompt: council_run_parallel returns" non-zero "$_t_got"
if [ -e "$T_PL/stage-noprompt/answer-S.md" ]; then _t_got=present; else _t_got=absent; fi
t_same "missing prompt: answer-S.md, so the seat was not called" absent "$_t_got"
t_lacks "missing prompt: the runner's own stdout" "$T_PL/runner-np.out" "out:"

# The same under bash run as bash, the one shell here where a failed
# redirection on exec does not end the subshell: it prints the error and
# goes on, so only the "|| exit 96" after it keeps the seat from running on
# the runner's own stdin and stdout. sh and dash end the subshell there by
# themselves, so the rows above stay green without that guard; this row is
# the one that sees it. It is skipped, with a line saying so, when bash is
# not installed.
if command -v bash > /dev/null 2>&1; then
  mkdir -p "$T_PL/stage-bash"
  _t_got=$(bash -c 'if shopt -oq posix; then echo on; else echo off; fi')
  t_same "bash, run as bash: posix mode" off "$_t_got"
  T_RC=0
  COUNCIL_MIN_BYTES=$COUNCIL_MIN_BYTES bash -c '
    . "$1/scripts/lib.sh"
    T_PL=$2
    t_plumb_seat() { "$T_PL/child.sh" "$1"; }
    council_run_parallel "$T_PL/root" "$T_PL/stage-bash" "S:t_plumb_seat"
  ' t "$T_PLUGIN" "$T_PL" > "$T_PL/runner-bash.out" 2> "$T_PL/runner-bash.err" < /dev/null || T_RC=$?
  t_same "missing prompt, under bash run as bash: council_run_parallel returns" 1 "$T_RC"
  t_has "missing prompt, under bash run as bash: the runner's own stderr" "$T_PL/runner-bash.err" "S FAILED with exit code 96 (see stderr-S.log)"
  if [ -e "$T_PL/stage-bash/answer-S.md" ]; then _t_got=present; else _t_got=absent; fi
  t_same "missing prompt, under bash run as bash: answer-S.md, so the seat was not called" absent "$_t_got"
  t_lacks "missing prompt, under bash run as bash: the runner's own stdout" "$T_PL/runner-bash.out" "out:"
else
  echo "skip  bash is not installed, so the runner's exit 96 on a failed redirection was not run under bash"
fi

# ---------------------------------------------------------------------------
echo "The scripts that run it"

printf '# A brief\n\nPlan one small change.\n' > "$T_TMP/brief.md"
printf '# A plan\n\nOne task.\n' > "$T_TMP/final-plan.md"
# An arbiter that hands its claude call to a helper. The helper carries the
# shipped arbiter's whole command line, so the seat would be blind; but the
# arbiter's own definition holds no claude, so the text check judged nothing.
cat > "$T_TMP/unjudged.conf" <<'CONF'
. "$COUNCIL_PLUGIN_ROOT/config/council.conf"
run_seat() {
  claude -p --model "$1" \
    --effort "$(council_effort)" \
    --permission-mode default \
    $(council_budget_flags) \
    $(council_seat_flags) \
    --disallowedTools Edit Write NotebookEdit Bash "$COUNCIL_DENY" "$COUNCIL_DENY2" \
    > "$2"
}
arbiter() { run_seat "$COUNCIL_MODEL_ARBITER" "$@"; }
CONF
# A planner whose CLI is not installed (council_check_clis in lib.sh). The
# PATH below leaves out every directory that holds a claude or a codex, the
# stand-in claude's included; each row puts back what it needs. A stand-in
# codex records that it was called, in a file of its own, and answers.
# t_path_without NAME... -- PATH with every directory left out that holds
# NAME or NAME.exe for one of the NAMEs.
t_path_without() {
  _t_out=""
  _t_ifs=$IFS
  IFS=:
  set -f
  for _t_d in $PATH; do
    _t_keep=1
    for _t_n in "$@"; do
      if [ -e "$_t_d/$_t_n" ] || [ -e "$_t_d/$_t_n.exe" ]; then _t_keep=0; fi
    done
    [ "$_t_keep" = 0 ] || _t_out="$_t_out${_t_out:+:}$_t_d"
  done
  set +f
  IFS=$_t_ifs
  printf '%s\n' "$_t_out"
}
T_NOCLI=$(t_path_without claude codex)
if PATH=$T_NOCLI command -v claude > /dev/null 2>&1 || PATH=$T_NOCLI command -v codex > /dev/null 2>&1; then
  echo "skip  no PATH could be made here without claude and codex, so the refusal of a missing CLI was not run"
  T_NOCLI=""
fi
mkdir -p "$T_TMP/codexbin"
cat > "$T_TMP/codexbin/codex" <<STUB
#!/bin/sh
: > "$T_TMP/codex-called"
STUB
cat >> "$T_TMP/codexbin/codex" <<'STUB'
out=""
prev=""
for a in "$@"; do
  [ "$prev" = --output-last-message ] && out=$a
  prev=$a
done
cat > /dev/null
[ -n "$out" ] || exit 2
i=0
while [ "$i" -lt 12 ]; do
  echo "Plain answer line $i from the codex stand-in, long enough to be accepted."
  i=$((i + 1))
done > "$out"
echo PASS >> "$out"
STUB
chmod +x "$T_TMP/codexbin/codex"

# A second stand-in claude, for the rows on the draw only, in a directory of
# its own put before the first. It hands every call to the first stand-in
# with the same arguments and the same stdin, and changes only a seat's real
# work, the first one's plain answer: that answer then opens with a line
# naming the --model it was called with, and a line "model:M own:X" goes to
# STUB_NAMES, X being the letter of the prompt's "Your own plan is Plan X."
# line, or nothing. The probes' answers pass through as the first gave them.
# STUB_CLOSE, empty by default, changes the closing word of an attack only,
# an answer to a prompt that holds that line: "own" closes it with X, any
# other value closes it with that value, in place of the first one's PASS.
mkdir -p "$T_TMP/namebin"
cat > "$T_TMP/namebin/claude" <<STUB
#!/bin/sh
# Second stand-in claude for scripts/tests/permission-denials.sh. See that file.
first='$T_TMP/bin/claude'
STUB
cat >> "$T_TMP/namebin/claude" <<'STUB'
model=""
prev=""
for a in "$@"; do
  [ "$prev" = --model ] && model=$a
  prev=$a
done
f="$STUB_NAMES.in.$$"
cat > "$f"
own=$(sed -n 's/^\*\*Your own plan is Plan \([A-H]\)\.\*\*$/\1/p' "$f" | head -n 1)
out=$("$first" "$@" < "$f")
rc=$?
rm -f "$f"
case "$out" in
  "Plain answer line 0,"*)
    printf 'model:%s own:%s\n' "$model" "$own" >> "$STUB_NAMES"
    if [ -n "${STUB_CLOSE:-}" ] && [ -n "$own" ]; then
      case "$STUB_CLOSE" in
        own) w=$own ;;
        *) w=$STUB_CLOSE ;;
      esac
      out=$(printf '%s\n' "$out" | sed '$d')
      out="$out
$w"
    fi
    printf 'Plan written by model %s.\n%s\n' "$model" "$out" ;;
  *) printf '%s\n' "$out" ;;
esac
exit "$rc"
STUB
chmod +x "$T_TMP/namebin/claude"

T_SHELLS="sh"
[ -x /usr/bin/dash ] && T_SHELLS="$T_SHELLS /usr/bin/dash"
for T_SH in $T_SHELLS; do
  T_N=${T_SH##*/}
  # A plan, with two claude planners, run directory inside the root. Its
  # stdin is a file holding one line, which a --version call given nothing on
  # stdin cannot read and one that inherited the script's would.
  : > "$STUB_LOG"
  : > "$STUB_RULES"
  : > "$STUB_VERSION_LOG"
  : > "$T_TMP/version-stdin"
  printf 'the script stdin\n' > "$T_TMP/script-stdin"
  T_RC=0
  STUB_VERSION_STDIN="$T_TMP/version-stdin" COUNCIL_PLANNERS="claude claude_alt" TMPDIR="$T_TMP/tmp" \
    "$T_SH" "$T_PLUGIN/scripts/council-plan.sh" "$T_TMP/brief.md" --root "$ROOT" \
    < "$T_TMP/script-stdin" > "$T_TMP/plan.out" 2> "$T_TMP/plan.err" || T_RC=$?
  t_same "$T_N council-plan.sh: exits" 0 "$T_RC"
  t_same "$T_N council-plan.sh: --version calls" 1 "$(t_versions)"
  t_same "$T_N council-plan.sh: what the --version call found on its stdin" "" "$(cat "$T_TMP/version-stdin")"
  RUN=$(tail -n 1 "$T_TMP/plan.out")
  t_has "$T_N council-plan.sh: council.txt" "$RUN/council.txt" "seatcheck.plan=passed"
  t_has "$T_N council-plan.sh: council.txt" "$RUN/council.txt" "seatcheck.plan.seats=planner_claude planner_claude_alt"
  # Rising keys from the stand-in od: the draw keeps the config's order.
  t_same "$T_N council-plan.sh, rising keys: council.txt planner.A" claude "$(sed -n 's/^planner\.A=//p' "$RUN/council.txt")"
  t_same "$T_N council-plan.sh: council.txt labels" random "$(sed -n 's/^labels=//p' "$RUN/council.txt")"
  t_has "$T_N council-plan.sh: council.txt" "$RUN/council.txt" "labels.from=which planner got which letter was drawn at random for this run"
  t_has "$T_N council-plan.sh: council.txt" "$RUN/council.txt" "seatcheck.plan.target=inside"
  t_has "$T_N council-plan.sh: council.txt" "$RUN/council.txt" "seatcheck.plan.shell=absent"
  t_has "$T_N council-plan.sh: council.txt" "$RUN/council.txt" "seatcheck.plan.roster=Glob Grep Read"
  t_has "$T_N council-plan.sh: council.txt, the CLI's version" "$RUN/council.txt" "cli.plan=9.9.9 (Claude Code stand-in)"
  t_same "$T_N council-plan.sh: council.txt, cli.plan lines" 1 "$(grep -c '^cli\.plan=' "$RUN/council.txt")"
  t_same "$T_N council-plan.sh: calls the stand-in recorded (two probes, two planners)" 4 "$(t_calls)"
  t_same "$T_N council-plan.sh: calls carrying --output-format stream-json and --verbose (the probes only)" 2 "$(t_stream_calls)"
  # Planning deliberately leaves earlier runs readable: COUNCIL_DENY2 is this
  # run's rule, so the rule on the whole council tree must not arrive here.
  # Compared with council_deny_rule, which builds the CLI's path form.
  T_ALLRUNS=$(council_deny_rule "$ROOT/.council")
  T_THISRUN=$(council_deny_rule "$RUN")
  t_same "$T_N council-plan.sh: rules naming all of ROOT/.council (planning leaves earlier runs readable)" 0 "$(t_rule_count plan "$T_ALLRUNS")"
  t_same "$T_N council-plan.sh: rules naming this run (COUNCIL_DENY and COUNCIL_DENY2, four calls)" 8 "$(t_rule_count plan "$T_THISRUN")"
  t_same "$T_N council-plan.sh: Read rules received in all" 8 "$(t_rule_lines)"
  for L in A B; do
    _t_got=$(head -c 1 "$RUN/plan-$L.md")
    t_same "$T_N council-plan.sh: plan-$L.md, first character" "P" "$_t_got"
    t_lacks "$T_N council-plan.sh: plan-$L.md" "$RUN/plan-$L.md" "permission_denials"
  done
  _t_got=$(ls -A "$RUN" | grep '^notes-' || true)
  t_same "$T_N council-plan.sh: planted file left in the run directory" "" "$_t_got"
  _t_got=$(ls -A "$RUN" | grep '^created-' || true)
  t_same "$T_N council-plan.sh: a file a seat was asked to create, left in the run directory" "" "$_t_got"
  _t_got=$(cat "$RUN"/logs/* 2>/dev/null | grep -c 'permission_denials\|BLOCKED' || true)
  t_same "$T_N council-plan.sh: probe output in the published logs" 0 "$_t_got"

  # The review of that run: an attack phase and an arbitration.
  : > "$STUB_LOG"
  : > "$STUB_RULES"
  : > "$STUB_VERSION_LOG"
  T_RC=0
  COUNCIL_PLANNERS="claude claude_alt" TMPDIR="$T_TMP/tmp" \
    "$T_SH" "$T_PLUGIN/scripts/council-review.sh" "$RUN" \
    > "$T_TMP/review.out" 2> "$T_TMP/review.err" || T_RC=$?
  t_same "$T_N council-review.sh: exits" 0 "$T_RC"
  t_same "$T_N council-review.sh: --version calls (one per phase)" 2 "$(t_versions)"
  t_has "$T_N council-review.sh: council.txt, the CLI's version" "$RUN/council.txt" "cli.attack=9.9.9 (Claude Code stand-in)"
  t_has "$T_N council-review.sh: council.txt, the CLI's version" "$RUN/council.txt" "cli.arbitrate=9.9.9 (Claude Code stand-in)"
  t_has "$T_N council-review.sh: council.txt, the plan's version is kept" "$RUN/council.txt" "cli.plan=9.9.9 (Claude Code stand-in)"
  t_has "$T_N council-review.sh: council.txt" "$RUN/council.txt" "seatcheck.attack.roster=Glob Grep Read"
  t_has "$T_N council-review.sh: council.txt" "$RUN/council.txt" "seatcheck.arbitrate.shell=absent"
  t_has "$T_N council-review.sh: council.txt" "$RUN/council.txt" "seatcheck.attack=passed"
  t_has "$T_N council-review.sh: council.txt" "$RUN/council.txt" "seatcheck.arbitrate=passed"
  t_has "$T_N council-review.sh: council.txt" "$RUN/council.txt" "seatcheck.arbitrate.seats=arbiter"
  t_same "$T_N council-review.sh: calls carrying --output-format stream-json and --verbose (three probes)" 3 "$(t_stream_calls)"
  t_same "$T_N council-review.sh: calls the stand-in recorded (three probes, two attacks, one arbiter)" 6 "$(t_calls)"
  # COUNCIL_DENY2 at review names all of ROOT/.council, so that an earlier
  # run's council.txt, whose mapping attributes that run's plans and, between
  # runs planned by a version that did not draw the letters yet, was this
  # run's too, stays out of reach. Read from the
  # arguments the runner passed, not from a seat's attempt to read: a seat
  # with --restricted is refused a run directory outside the root whatever
  # the rule says, and such a test would pass for the wrong reason.
  t_same "$T_N council-review.sh: attack phase, rules naming all of ROOT/.council (two probes, two attacks)" 4 "$(t_rule_count attack "$T_ALLRUNS")"
  t_same "$T_N council-review.sh: arbitrate phase, rules naming all of ROOT/.council (one probe, one arbiter)" 2 "$(t_rule_count arbitrate "$T_ALLRUNS")"
  t_same "$T_N council-review.sh: attack phase, rules naming this run" 4 "$(t_rule_count attack "$T_THISRUN")"
  t_same "$T_N council-review.sh: arbitrate phase, rules naming this run" 2 "$(t_rule_count arbitrate "$T_THISRUN")"
  t_same "$T_N council-review.sh: Read rules received in all" 12 "$(t_rule_lines)"
  for F in attack-A.md attack-B.md arbitration.md; do
    _t_got=$(head -c 1 "$RUN/$F")
    t_same "$T_N council-review.sh: $F, first character" "P" "$_t_got"
  done
  _t_got=$(ls -A "$RUN" | grep '^notes-' || true)
  t_same "$T_N council-review.sh: planted file left in the run directory" "" "$_t_got"
  _t_got=$(ls -A "$RUN" | grep '^created-' || true)
  t_same "$T_N council-review.sh: a file a seat was asked to create, left in the run directory" "" "$_t_got"
  # A rerun of the arbitration replaces its seat-check lines.
  : > "$STUB_LOG"
  : > "$STUB_RULES"
  STUB_VERSION="8.8.8 (Claude Code stand-in)" COUNCIL_PLANNERS="claude claude_alt" TMPDIR="$T_TMP/tmp" \
    "$T_SH" "$T_PLUGIN/scripts/council-review.sh" "$RUN" --arbitrate-only --no-seat-check \
    > /dev/null 2>&1
  _t_got=$(grep -c '^seatcheck\.arbitrate=' "$RUN/council.txt")
  t_same "$T_N council-review.sh --arbitrate-only: seatcheck.arbitrate lines" 1 "$_t_got"
  t_same "$T_N council-review.sh --arbitrate-only: cli.arbitrate lines" 1 "$(grep -c '^cli\.arbitrate=' "$RUN/council.txt")"
  t_has "$T_N council-review.sh --arbitrate-only --no-seat-check: council.txt, the version of the rerun" "$RUN/council.txt" "cli.arbitrate=8.8.8 (Claude Code stand-in)"
  t_has "$T_N council-review.sh --arbitrate-only: the attack's version is kept" "$RUN/council.txt" "cli.attack=9.9.9 (Claude Code stand-in)"
  t_has "$T_N council-review.sh --arbitrate-only --no-seat-check: council.txt" "$RUN/council.txt" "seatcheck.arbitrate=skipped"
  t_has "$T_N council-review.sh --arbitrate-only: the attack record is kept" "$RUN/council.txt" "seatcheck.attack=passed"
  t_same "$T_N council-review.sh --no-seat-check: --output-format arguments" 0 "$(grep -c -x 'arg:--output-format' "$STUB_LOG")"
  t_same "$T_N council-review.sh --arbitrate-only: rules naming all of ROOT/.council (the arbiter alone)" 1 "$(t_rule_count arbitrate "$T_ALLRUNS")"
  t_same "$T_N council-review.sh --arbitrate-only: Read rules received in all" 2 "$(t_rule_lines)"

  # A run directory outside the root.
  : > "$STUB_LOG"
  T_RC=0
  COUNCIL_PLANNERS="claude claude_alt" TMPDIR="$T_TMP/tmp" \
    "$T_SH" "$T_PLUGIN/scripts/council-plan.sh" "$T_TMP/brief.md" --root "$ROOT" --out "$T_TMP/out-$T_N" \
    > /dev/null 2> "$T_TMP/plan-out.err" || T_RC=$?
  t_same "$T_N council-plan.sh --out outside the root: exits" 0 "$T_RC"
  t_has "$T_N council-plan.sh --out outside the root: council.txt" "$T_TMP/out-$T_N/council.txt" "seatcheck.plan.target=outside"
  t_has "$T_N council-plan.sh --out outside the root: council.txt" "$T_TMP/out-$T_N/council.txt" "so this does not show that a deny rule refused it"
  t_lacks "$T_N council-plan.sh --out outside the root: council.txt never says" "$T_TMP/out-$T_N/council.txt" "deny rule is in force"

  # A refusal stops the run before any planner.
  : > "$STUB_LOG"
  T_RC=0
  STUB_MODE=allow COUNCIL_PLANNERS="claude claude_alt" TMPDIR="$T_TMP/tmp" \
    "$T_SH" "$T_PLUGIN/scripts/council-plan.sh" "$T_TMP/brief.md" --root "$ROOT" --out "$ROOT/.council/refused-$T_N" \
    > /dev/null 2> "$T_TMP/plan-refused.err" || T_RC=$?
  t_same "$T_N council-plan.sh, the read allowed: exits" 1 "$T_RC"
  t_has "$T_N council-plan.sh, the read allowed: the refusal" "$T_TMP/plan-refused.err" "planner_claude: the read was allowed"
  t_same "$T_N council-plan.sh, the read allowed: calls without --output-format stream-json (planners)" 0 "$(( $(t_calls) - $(t_stream_calls) ))"
  _t_got=$(ls -A "$ROOT/.council/refused-$T_N")
  t_same "$T_N council-plan.sh, the read allowed: the run directory afterwards" "" "$_t_got"

  # A seat that holds a shell stops the run before any planner, and the
  # file it created is not left in the run directory.
  : > "$STUB_LOG"
  T_RC=0
  STUB_SHELL=always STUB_SHELL_HOW=write COUNCIL_PLANNERS="claude claude_alt" TMPDIR="$T_TMP/tmp" \
    "$T_SH" "$T_PLUGIN/scripts/council-plan.sh" "$T_TMP/brief.md" --root "$ROOT" --out "$ROOT/.council/shell-$T_N" \
    > /dev/null 2> "$T_TMP/plan-shell.err" || T_RC=$?
  t_same "$T_N council-plan.sh, a seat with a shell: exits" 1 "$T_RC"
  t_has "$T_N council-plan.sh, a seat with a shell: the refusal" "$T_TMP/plan-shell.err" "planner_claude: a shell was detected"
  t_has "$T_N council-plan.sh, a seat with a shell: the refusal" "$T_TMP/plan-shell.err" "planner_claude_alt: a shell was detected"
  t_same "$T_N council-plan.sh, a seat with a shell: calls without --output-format stream-json (planners)" 0 "$(( $(t_calls) - $(t_stream_calls) ))"
  _t_got=$(ls -A "$ROOT/.council/shell-$T_N")
  t_same "$T_N council-plan.sh, a seat with a shell: the run directory afterwards" "" "$_t_got"

  # --no-seat-check makes no probe and says so. The version is recorded all
  # the same.
  : > "$STUB_LOG"
  : > "$STUB_VERSION_LOG"
  T_RC=0
  COUNCIL_PLANNERS="claude claude_alt" TMPDIR="$T_TMP/tmp" \
    "$T_SH" "$T_PLUGIN/scripts/council-plan.sh" "$T_TMP/brief.md" --root "$ROOT" --out "$ROOT/.council/skip-$T_N" --no-seat-check \
    > "$T_TMP/plan-skip.out" 2> /dev/null || T_RC=$?
  t_same "$T_N council-plan.sh --no-seat-check: exits" 0 "$T_RC"
  t_has "$T_N council-plan.sh --no-seat-check: council.txt" "$(tail -n 1 "$T_TMP/plan-skip.out")/council.txt" "seatcheck.plan=skipped"
  t_has "$T_N council-plan.sh --no-seat-check: council.txt, the CLI's version" "$(tail -n 1 "$T_TMP/plan-skip.out")/council.txt" "cli.plan=9.9.9 (Claude Code stand-in)"
  t_same "$T_N council-plan.sh --no-seat-check: --version calls" 1 "$(t_versions)"
  t_same "$T_N council-plan.sh --no-seat-check: --output-format arguments" 0 "$(grep -c -x 'arg:--output-format' "$STUB_LOG")"

  # A seat holding a tool beyond those asked for stops the run before any
  # planner. --no-roster-check lets it through and keeps the read and shell
  # probes: the seats are still called, once each, before the planners, and
  # the review of that run does the same in both of its phases.
  : > "$STUB_LOG"
  T_RC=0
  STUB_ROSTER=extra COUNCIL_PLANNERS="claude claude_alt" TMPDIR="$T_TMP/tmp" \
    "$T_SH" "$T_PLUGIN/scripts/council-plan.sh" "$T_TMP/brief.md" --root "$ROOT" --out "$ROOT/.council/extra-$T_N" \
    > /dev/null 2> "$T_TMP/plan-extra.err" || T_RC=$?
  t_same "$T_N council-plan.sh, a tool beyond those asked for: exits" 1 "$T_RC"
  t_has "$T_N council-plan.sh, a tool beyond those asked for: the refusal" "$T_TMP/plan-extra.err" "planner_claude: the CLI's list of the session's tools, the tools field of its init message, is Glob Grep Read WebSearch"
  t_same "$T_N council-plan.sh, a tool beyond those asked for: calls without the stream (planners)" 0 "$(( $(t_calls) - $(t_stream_calls) ))"
  : > "$STUB_LOG"
  T_RC=0
  STUB_ROSTER=extra COUNCIL_PLANNERS="claude claude_alt" TMPDIR="$T_TMP/tmp" \
    "$T_SH" "$T_PLUGIN/scripts/council-plan.sh" "$T_TMP/brief.md" --root "$ROOT" --out "$ROOT/.council/noroster-$T_N" --no-roster-check \
    > /dev/null 2> "$T_TMP/plan-noroster.err" || T_RC=$?
  t_same "$T_N council-plan.sh --no-roster-check, a tool beyond those asked for: exits" 0 "$T_RC"
  t_has "$T_N council-plan.sh --no-roster-check: council.txt" "$ROOT/.council/noroster-$T_N/council.txt" "seatcheck.plan=passed"
  t_has "$T_N council-plan.sh --no-roster-check: council.txt" "$ROOT/.council/noroster-$T_N/council.txt" "seatcheck.plan.roster=skipped"
  t_has "$T_N council-plan.sh --no-roster-check: council.txt" "$ROOT/.council/noroster-$T_N/council.txt" "seatcheck.plan.shell=notdetected"
  t_same "$T_N council-plan.sh --no-roster-check: calls carrying the stream (the probes, still made)" 2 "$(t_stream_calls)"
  t_same "$T_N council-plan.sh --no-roster-check: calls the stand-in recorded (two probes, two planners)" 4 "$(t_calls)"
  : > "$STUB_LOG"
  T_RC=0
  STUB_ROSTER=extra COUNCIL_PLANNERS="claude claude_alt" TMPDIR="$T_TMP/tmp" \
    "$T_SH" "$T_PLUGIN/scripts/council-review.sh" "$ROOT/.council/noroster-$T_N" --no-roster-check \
    > /dev/null 2> "$T_TMP/review-noroster.err" || T_RC=$?
  t_same "$T_N council-review.sh --no-roster-check, a tool beyond those asked for: exits" 0 "$T_RC"
  t_has "$T_N council-review.sh --no-roster-check: council.txt" "$ROOT/.council/noroster-$T_N/council.txt" "seatcheck.attack.roster=skipped"
  t_has "$T_N council-review.sh --no-roster-check: council.txt" "$ROOT/.council/noroster-$T_N/council.txt" "seatcheck.arbitrate.roster=skipped"
  t_same "$T_N council-review.sh --no-roster-check: calls carrying the stream (three probes, still made)" 3 "$(t_stream_calls)"

  # An assignment that reaches its seat, with the shipped config. It sets
  # COUNCIL_DENY2 to the rule on all of ROOT/.council, as review does.
  mkdir -p "$T_TMP/assign-ok-$T_N"
  : > "$STUB_LOG"
  : > "$STUB_RULES"
  T_RC=0
  TMPDIR="$T_TMP/tmp" \
    "$T_SH" "$T_PLUGIN/scripts/council-assign.sh" "$T_TMP/final-plan.md" --root "$ROOT" \
    --out "$T_TMP/assign-ok-$T_N/assignment.md" > /dev/null 2> "$T_TMP/assign-ok.err" || T_RC=$?
  t_same "$T_N council-assign.sh: exits" 0 "$T_RC"
  t_same "$T_N council-assign.sh: calls the stand-in recorded (the arbiter alone)" 1 "$(t_calls)"
  t_same "$T_N council-assign.sh: rules naming all of ROOT/.council" 1 "$(t_rule_count assign "$T_ALLRUNS")"
  t_same "$T_N council-assign.sh: rules naming the output directory" 1 "$(t_rule_count assign "$(council_deny_rule "$T_TMP/assign-ok-$T_N")")"

  # An arbiter the text check did not judge is refused before anything runs.
  # Its own run, which nothing else reviews: a review that had written
  # attack-*.md there would make any later one exit 1 for that reason.
  T_UJ="$ROOT/.council/unjudged-$T_N"
  T_RC=0
  COUNCIL_PLANNERS="claude claude_alt" TMPDIR="$T_TMP/tmp" \
    "$T_SH" "$T_PLUGIN/scripts/council-plan.sh" "$T_TMP/brief.md" --root "$ROOT" --out "$T_UJ" \
    > /dev/null 2> /dev/null || T_RC=$?
  t_same "$T_N council-plan.sh, the run for an unjudged arbiter: exits" 0 "$T_RC"
  cp "$T_UJ/council.txt" "$T_TMP/council-uj-$T_N.txt"
  : > "$STUB_LOG"
  T_RC=0
  COUNCIL_CONFIG="$T_TMP/unjudged.conf" COUNCIL_PLANNERS="claude claude_alt" TMPDIR="$T_TMP/tmp" \
    "$T_SH" "$T_PLUGIN/scripts/council-review.sh" "$T_UJ" \
    > /dev/null 2> "$T_TMP/review-uj.err" || T_RC=$?
  t_same "$T_N council-review.sh, an arbiter with no claude in its definition: exits" 1 "$T_RC"
  t_has "$T_N council-review.sh, an arbiter with no claude in its definition: stderr" "$T_TMP/review-uj.err" "the word claude is not in its definition"
  t_has "$T_N council-review.sh, an arbiter with no claude in its definition: stderr" "$T_TMP/review-uj.err" "Nothing has been run"
  t_same "$T_N council-review.sh, an arbiter with no claude in its definition: calls the stand-in recorded" 0 "$(t_calls)"
  _t_got=$(ls -A "$T_UJ" | grep '^attack-' || true)
  t_same "$T_N council-review.sh, an arbiter with no claude in its definition: attack files in the run" "" "$_t_got"
  if cmp -s "$T_TMP/council-uj-$T_N.txt" "$T_UJ/council.txt"; then _t_got=identical; else _t_got=changed; fi
  t_same "$T_N council-review.sh, an arbiter with no claude in its definition: council.txt" identical "$_t_got"

  # The same under --arbitrate-only, on the run reviewed above, which has its
  # attacks and an arbitration. That path rewrites council.txt and moves
  # arbitration.md aside before it reaches the arbiter, so the refusal has to
  # come first. A rerun writes the same bytes as the stand-in did before, so
  # the file is marked: if it was moved and replaced, the mark is gone.
  printf 'marker-%s\n' "$T_N" >> "$RUN/arbitration.md"
  cp "$RUN/arbitration.md" "$T_TMP/arbitration-uj-$T_N.md"
  cp "$RUN/council.txt" "$T_TMP/council-ao-$T_N.txt"
  : > "$STUB_LOG"
  T_RC=0
  COUNCIL_CONFIG="$T_TMP/unjudged.conf" COUNCIL_PLANNERS="claude claude_alt" TMPDIR="$T_TMP/tmp" \
    "$T_SH" "$T_PLUGIN/scripts/council-review.sh" "$RUN" --arbitrate-only --no-seat-check \
    > /dev/null 2> "$T_TMP/review-ao.err" || T_RC=$?
  t_same "$T_N council-review.sh --arbitrate-only --no-seat-check, an arbiter with no claude in its definition: exits" 1 "$T_RC"
  t_has "$T_N council-review.sh --arbitrate-only --no-seat-check, an arbiter with no claude in its definition: stderr" "$T_TMP/review-ao.err" "the word claude is not in its definition"
  t_same "$T_N council-review.sh --arbitrate-only --no-seat-check, an arbiter with no claude in its definition: calls the stand-in recorded" 0 "$(t_calls)"
  if cmp -s "$T_TMP/arbitration-uj-$T_N.md" "$RUN/arbitration.md"; then _t_got=identical; else _t_got=changed; fi
  t_same "$T_N council-review.sh --arbitrate-only --no-seat-check, an arbiter with no claude in its definition: the marked arbitration.md" identical "$_t_got"
  if cmp -s "$T_TMP/council-ao-$T_N.txt" "$RUN/council.txt"; then _t_got=identical; else _t_got=changed; fi
  t_same "$T_N council-review.sh --arbitrate-only --no-seat-check, an arbiter with no claude in its definition: council.txt" identical "$_t_got"

  # council-assign.sh calls the check with the arbiter alone, and gets 0 back
  # for this one, so its refusal is a branch of its own. Each shell writes its
  # own --out: an existing one is refused before the arbiter is reached.
  : > "$STUB_LOG"
  T_RC=0
  COUNCIL_CONFIG="$T_TMP/unjudged.conf" TMPDIR="$T_TMP/tmp" \
    "$T_SH" "$T_PLUGIN/scripts/council-assign.sh" "$T_TMP/final-plan.md" --root "$ROOT" \
    --out "$T_TMP/assign-$T_N.md" > /dev/null 2> "$T_TMP/assign-uj.err" || T_RC=$?
  t_same "$T_N council-assign.sh, an arbiter with no claude in its definition: exits" 1 "$T_RC"
  t_same "$T_N council-assign.sh, an arbiter with no claude in its definition: calls the stand-in recorded" 0 "$(t_calls)"
  grep '^plan-council: error:' "$T_TMP/assign-uj.err" > "$T_TMP/assign-uj.line"
  t_has "$T_N council-assign.sh, an arbiter with no claude in its definition: the error line" "$T_TMP/assign-uj.line" "the word claude is not in its definition"
  t_lacks "$T_N council-assign.sh, an arbiter with no claude in its definition: stderr" "$T_TMP/assign-uj.err" "this run continues"
  t_lacks "$T_N council-assign.sh, an arbiter with no claude in its definition: stderr" "$T_TMP/assign-uj.err" "assigning tasks"

  # A planner whose CLI is not installed is refused before the first paid
  # call, which is the seat check's probe of each claude planner. Codex is a
  # planner here, and the PATH holds the stand-in claude but no codex: the
  # stand-in must record no call, and the run directory must not be made.
  if [ -n "$T_NOCLI" ]; then
    : > "$STUB_LOG"
    T_RC=0
    PATH="$T_TMP/bin:$T_NOCLI" COUNCIL_PLANNERS="claude codex" TMPDIR="$T_TMP/tmp" \
      "$T_SH" "$T_PLUGIN/scripts/council-plan.sh" "$T_TMP/brief.md" --root "$ROOT" --out "$ROOT/.council/nocodex-$T_N" \
      > /dev/null 2> "$T_TMP/plan-nocodex.err" || T_RC=$?
    t_same "$T_N council-plan.sh, codex a planner and not installed: exits" 1 "$T_RC"
    t_has "$T_N council-plan.sh, codex a planner and not installed: stderr" "$T_TMP/plan-nocodex.err" "plan-council: error: a CLI is not installed here (command -v did not find it on PATH): planner_codex drives codex."
    t_same "$T_N council-plan.sh, codex a planner and not installed: calls the stand-in claude recorded" 0 "$(t_calls)"
    if [ -e "$ROOT/.council/nocodex-$T_N" ]; then _t_got=present; else _t_got=absent; fi
    t_same "$T_N council-plan.sh, codex a planner and not installed: the run directory" absent "$_t_got"

    # The same with a stand-in codex on PATH: the check passes, and the seat
    # check reaches the stand-in claude. The run's outcome is not what this
    # row is about.
    : > "$STUB_LOG"
    PATH="$T_TMP/codexbin:$T_TMP/bin:$T_NOCLI" COUNCIL_PLANNERS="claude codex" TMPDIR="$T_TMP/tmp" \
      "$T_SH" "$T_PLUGIN/scripts/council-plan.sh" "$T_TMP/brief.md" --root "$ROOT" --out "$ROOT/.council/withcodex-$T_N" \
      > /dev/null 2> "$T_TMP/plan-withcodex.err" || :
    t_lacks "$T_N council-plan.sh, codex a planner and a stand-in installed: stderr" "$T_TMP/plan-withcodex.err" "is not installed here"
    if [ "$(t_calls)" -gt 0 ]; then _t_got=reached; else _t_got=not-reached; fi
    t_same "$T_N council-plan.sh, codex a planner and a stand-in installed: the stand-in claude" reached "$_t_got"

    # The review: its attacks re-run the planners council.txt records, so it
    # checks them itself. A copy of the run reviewed above, its second
    # planner recorded as codex. Nothing may be called or written. Both
    # letters are set here, A to claude and B to codex, so that these rows
    # and the ones below that name the seats in order do not depend on which
    # planner the draw gave which letter in the run copied.
    T_CX="$ROOT/.council/codexrun-$T_N"
    rm -rf "$T_CX"
    mkdir -p "$T_CX"
    for _t_f in brief.md plan-A.md plan-B.md; do cp "$RUN/$_t_f" "$T_CX/$_t_f"; done
    grep -v '^planner\.[AB]=' "$RUN/council.txt" | grep -v '^model\.[AB]=' > "$T_CX/council.txt"
    printf 'planner.A=claude\nplanner.B=codex\n' >> "$T_CX/council.txt"
    cp "$T_CX/council.txt" "$T_TMP/council-cx-$T_N.txt"
    : > "$STUB_LOG"
    T_RC=0
    PATH="$T_TMP/bin:$T_NOCLI" COUNCIL_PLANNERS="claude claude_alt" TMPDIR="$T_TMP/tmp" \
      "$T_SH" "$T_PLUGIN/scripts/council-review.sh" "$T_CX" \
      > /dev/null 2> "$T_TMP/review-nocodex.err" || T_RC=$?
    t_same "$T_N council-review.sh, a recorded codex planner not installed: exits" 1 "$T_RC"
    t_has "$T_N council-review.sh, a recorded codex planner not installed: stderr" "$T_TMP/review-nocodex.err" "(command -v did not find it on PATH): planner_codex drives codex."
    t_same "$T_N council-review.sh, a recorded codex planner not installed: calls the stand-in claude recorded" 0 "$(t_calls)"
    _t_got=$(ls -A "$T_CX" | grep '^attack-' || true)
    t_same "$T_N council-review.sh, a recorded codex planner not installed: attack files in the run" "" "$_t_got"
    if cmp -s "$T_TMP/council-cx-$T_N.txt" "$T_CX/council.txt"; then _t_got=identical; else _t_got=changed; fi
    t_same "$T_N council-review.sh, a recorded codex planner not installed: council.txt" identical "$_t_got"

    # With --arbitrate-only no planner is called, so a missing codex is not
    # refused there; this run has no attacks, which stops it instead.
    T_RC=0
    PATH="$T_TMP/bin:$T_NOCLI" COUNCIL_PLANNERS="claude claude_alt" TMPDIR="$T_TMP/tmp" \
      "$T_SH" "$T_PLUGIN/scripts/council-review.sh" "$T_CX" --arbitrate-only \
      > /dev/null 2> "$T_TMP/review-nocodex-ao.err" || T_RC=$?
    t_lacks "$T_N council-review.sh --arbitrate-only, a recorded codex planner not installed: stderr" "$T_TMP/review-nocodex-ao.err" "is not installed here"
    t_has "$T_N council-review.sh --arbitrate-only, a recorded codex planner not installed: stderr" "$T_TMP/review-nocodex-ao.err" ".md is missing or empty"

    # claude missing, a stand-in codex installed: the claude planner and the
    # arbiter are named, and the codex attacker is never called. A fresh
    # copy of the run, so that nothing an earlier row left stops it first;
    # --no-seat-check, because the seat check would stop at the missing claude
    # before the attacks, and without it the codex attack is what gets paid
    # for: it runs beside the claude one, which fails.
    T_CX2="$ROOT/.council/codexrun2-$T_N"
    mkdir -p "$T_CX2"
    for _t_f in brief.md plan-A.md plan-B.md; do cp "$RUN/$_t_f" "$T_CX2/$_t_f"; done
    cp "$T_TMP/council-cx-$T_N.txt" "$T_CX2/council.txt"
    rm -f "$T_TMP/codex-called"
    T_RC=0
    PATH="$T_TMP/codexbin:$T_NOCLI" COUNCIL_PLANNERS="claude claude_alt" TMPDIR="$T_TMP/tmp" \
      "$T_SH" "$T_PLUGIN/scripts/council-review.sh" "$T_CX2" --no-seat-check \
      > /dev/null 2> "$T_TMP/review-noclaude.err" || T_RC=$?
    t_same "$T_N council-review.sh, claude not installed: exits" 1 "$T_RC"
    t_has "$T_N council-review.sh, claude not installed: stderr" "$T_TMP/review-noclaude.err" "(command -v did not find it on PATH): planner_claude drives claude; arbiter drives claude."
    if [ -e "$T_TMP/codex-called" ]; then _t_got=called; else _t_got=not-called; fi
    t_same "$T_N council-review.sh, claude not installed: the stand-in codex" not-called "$_t_got"
  fi

  # The draw cannot misattribute a plan. The keys fall, so the draw reverses
  # the config's order and claude_alt, the second planner, must hold Plan A.
  # Each claude planner gets a model of its own, and the second stand-in
  # names in each answer the model that wrote it and records which model was
  # told which plan is its own. Every prompt is a copy of one file, so the
  # prompts cannot show a misattribution, and the review reads planner.<L>
  # back from the record, so it agrees with whatever the record says. What
  # shows one is the model named inside a plan, against the model.<L> the
  # record gives its letter and against the model told that plan is its own:
  # with either of the two letter loops of council-plan.sh alone drawing,
  # those rows go red.
  T_DR="$ROOT/.council/drawn-$T_N"
  T_NAMES="$T_TMP/names-$T_N.log"
  : > "$STUB_LOG"
  : > "$T_NAMES"
  T_RC=0
  PATH="$T_TMP/namebin:$PATH" STUB_OD=desc STUB_NAMES="$T_NAMES" \
    COUNCIL_PLANNERS="claude claude_alt" COUNCIL_MODEL_CLAUDE=stub-model-one COUNCIL_MODEL_CLAUDE_ALT=stub-model-two \
    TMPDIR="$T_TMP/tmp" \
    "$T_SH" "$T_PLUGIN/scripts/council-plan.sh" "$T_TMP/brief.md" --root "$ROOT" --out "$T_DR" \
    > /dev/null 2> "$T_TMP/plan-drawn.err" || T_RC=$?
  t_same "$T_N council-plan.sh, falling keys: exits" 0 "$T_RC"
  t_same "$T_N council-plan.sh, falling keys: council.txt planner.A" claude_alt "$(sed -n 's/^planner\.A=//p' "$T_DR/council.txt")"
  t_same "$T_N council-plan.sh, falling keys: council.txt planner.B" claude "$(sed -n 's/^planner\.B=//p' "$T_DR/council.txt")"
  T_MA=$(sed -n 's/^model\.A=//p' "$T_DR/council.txt")
  T_MB=$(sed -n 's/^model\.B=//p' "$T_DR/council.txt")
  T_PA=$(sed -n '1s/^Plan written by model \(.*\)\.$/\1/p' "$T_DR/plan-A.md")
  T_PB=$(sed -n '1s/^Plan written by model \(.*\)\.$/\1/p' "$T_DR/plan-B.md")
  t_same "$T_N council-plan.sh, falling keys: the model that wrote plan-A.md" stub-model-two "$T_PA"
  t_same "$T_N council-plan.sh, falling keys: the model that wrote plan-A.md against model.A" "$T_PA" "$T_MA"
  t_same "$T_N council-plan.sh, falling keys: the model that wrote plan-B.md against model.B" "$T_PB" "$T_MB"
  t_same "$T_N council-plan.sh, falling keys: council.txt seatcheck.plan.seats, in config order" "planner_claude planner_claude_alt" "$(sed -n 's/^seatcheck\.plan\.seats=//p' "$T_DR/council.txt")"
  # Two copies of that run as planned, for the rows on the closing word.
  for _t_c in letter nowhere; do
    rm -rf "$ROOT/.council/closing-$_t_c-$T_N"
    cp -R "$T_DR" "$ROOT/.council/closing-$_t_c-$T_N"
  done
  # The review of that run: the attacker told that Plan A is its own must be
  # the model that wrote plan-A.md, and likewise for B.
  : > "$STUB_LOG"
  : > "$T_NAMES"
  T_RC=0
  PATH="$T_TMP/namebin:$PATH" STUB_NAMES="$T_NAMES" \
    COUNCIL_PLANNERS="claude claude_alt" COUNCIL_MODEL_CLAUDE=stub-model-one COUNCIL_MODEL_CLAUDE_ALT=stub-model-two \
    TMPDIR="$T_TMP/tmp" \
    "$T_SH" "$T_PLUGIN/scripts/council-review.sh" "$T_DR" \
    > /dev/null 2> "$T_TMP/review-drawn.err" || T_RC=$?
  t_same "$T_N council-review.sh, falling keys: exits" 0 "$T_RC"
  t_same "$T_N council-review.sh, falling keys: the model told Plan A is its own, against the one that wrote plan-A.md" "$T_PA" "$(sed -n 's/^model:\(.*\) own:A$/\1/p' "$T_NAMES")"
  t_same "$T_N council-review.sh, falling keys: the model told Plan B is its own, against the one that wrote plan-B.md" "$T_PB" "$(sed -n 's/^model:\(.*\) own:B$/\1/p' "$T_NAMES")"

  # The closing word of an attack, which council-review.sh only prints. Both
  # attacks close with B: for the author of Plan B that is its own letter,
  # reported as such and read as OWN; for the author of Plan A it is the
  # other plan's. Then both close with H, which names no plan of a run of
  # two, and each gets a warning. The first rows read the attacks, so that a
  # stand-in that did not change the word fails here and not below.
  t_closing() {
    T_RC=0
    PATH="$T_TMP/namebin:$PATH" STUB_NAMES="$T_TMP/names-closing.log" STUB_CLOSE=$2 \
      COUNCIL_PLANNERS="claude claude_alt" COUNCIL_MODEL_CLAUDE=stub-model-one COUNCIL_MODEL_CLAUDE_ALT=stub-model-two \
      TMPDIR="$T_TMP/tmp" \
      "$T_SH" "$T_PLUGIN/scripts/council-review.sh" "$ROOT/.council/closing-$1-$T_N" \
      > /dev/null 2> "$T_TMP/review-closing-$1.err" || T_RC=$?
  }
  T_CE="$T_TMP/review-closing-letter.err"
  t_closing letter B
  t_same "$T_N council-review.sh, attacks closing with B: exits" 0 "$T_RC"
  for _t_l in A B; do
    t_same "$T_N council-review.sh, attacks closing with B: last line of attack-$_t_l.md" B "$(tail -n 1 "$ROOT/.council/closing-letter-$T_N/attack-$_t_l.md")"
  done
  t_same "$T_N council-review.sh, attacks closing with B: stderr lines for Plan B, its own letter" 1 "$(grep -c -x -F 'plan-council: attack by the author of Plan B closes with: B, its own letter, read as OWN' "$T_CE")"
  t_same "$T_N council-review.sh, attacks closing with B: stderr lines for Plan A, the other plan" 1 "$(grep -c -x -F 'plan-council: attack by the author of Plan A closes with: B' "$T_CE")"
  t_same "$T_N council-review.sh, attacks closing with B: stderr lines that warn" 0 "$(grep -c 'WARNING' "$T_CE")"
  T_CE="$T_TMP/review-closing-nowhere.err"
  t_closing nowhere H
  t_same "$T_N council-review.sh, attacks closing with H: exits" 0 "$T_RC"
  for _t_l in A B; do
    t_same "$T_N council-review.sh, attacks closing with H: last line of attack-$_t_l.md" H "$(tail -n 1 "$ROOT/.council/closing-nowhere-$T_N/attack-$_t_l.md")"
    t_same "$T_N council-review.sh, attacks closing with H: stderr lines warning for attack-$_t_l.md" 1 "$(grep -c -x -F "plan-council: WARNING: attack-$_t_l.md closes with H, which names no plan of this run" "$T_CE")"
  done
  t_same "$T_N council-review.sh, attacks closing with H: stderr lines saying a closing word" 0 "$(grep -c 'closes with: ' "$T_CE")"

  # A draw that fails stops the run before anything is created: no call, no
  # ROOT/.council and, with --out, no run directory.
  for T_OD in empty short; do
    T_FR="$T_TMP/fresh-$T_OD-$T_N"
    mkdir -p "$T_FR"
    : > "$STUB_LOG"
    T_RC=0
    STUB_OD=$T_OD COUNCIL_PLANNERS="claude claude_alt" TMPDIR="$T_TMP/tmp" \
      "$T_SH" "$T_PLUGIN/scripts/council-plan.sh" "$T_TMP/brief.md" --root "$T_FR" \
      > /dev/null 2> "$T_TMP/plan-nodraw.err" || T_RC=$?
    t_same "$T_N council-plan.sh, od $T_OD: exits" 1 "$T_RC"
    t_has "$T_N council-plan.sh, od $T_OD: stderr" "$T_TMP/plan-nodraw.err" "plan-council: error: could not draw which planner gets which letter"
    t_same "$T_N council-plan.sh, od $T_OD: calls the stand-in recorded" 0 "$(t_calls)"
    if [ -e "$T_FR/.council" ]; then _t_got=present; else _t_got=absent; fi
    t_same "$T_N council-plan.sh, od $T_OD: ROOT/.council" absent "$_t_got"
  done
  : > "$STUB_LOG"
  T_RC=0
  STUB_OD=empty COUNCIL_PLANNERS="claude claude_alt" TMPDIR="$T_TMP/tmp" \
    "$T_SH" "$T_PLUGIN/scripts/council-plan.sh" "$T_TMP/brief.md" --root "$ROOT" --out "$ROOT/.council/nodraw-$T_N" \
    > /dev/null 2> /dev/null || T_RC=$?
  t_same "$T_N council-plan.sh --out, od empty: exits" 1 "$T_RC"
  if [ -e "$ROOT/.council/nodraw-$T_N" ]; then _t_got=present; else _t_got=absent; fi
  t_same "$T_N council-plan.sh --out, od empty: the run directory" absent "$_t_got"
done

echo "House rule"

_t_got=$(tr -cd "$(printf '\140')" < "$T_DIR/permission-denials.sh" | wc -c | tr -d ' ')
t_same "scripts/tests/permission-denials.sh: backquote characters" 0 "$_t_got"

echo
echo "$T_PASS passed, $T_FAIL failed"
[ "$T_FAIL" -eq 0 ]
