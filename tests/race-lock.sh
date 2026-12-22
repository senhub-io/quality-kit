#!/bin/sh
# Tests of scripts/race-lock.sh in a scratch lock directory.
#   tests/race-lock.sh [path/to/race-lock.sh]
set -u
K="${1:-$(dirname "$0")/../scripts/race-lock.sh}"
T=$(mktemp -d)
SENHUB_RACE_LOCK="$T/lock"
export SENHUB_RACE_LOCK
SENHUB_RACE_MIN_FREE_GB=0
export SENHUB_RACE_MIN_FREE_GB
fails=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: got $2, want $3"; fails=$((fails + 1)); fi; }
gone() { if [ -e "$T/lock" ]; then echo held; else echo free; fi; }

sh -c 'exit 0' & dead=$!; wait "$dead"
mkdir "$T/lock"; echo "$dead" > "$T/lock/pid"
sh "$K" true 2>/dev/null; check "dead holder cleared" "$?/$(gone)" "0/free"

mkdir "$T/lock"; touch -t 202001010000 "$T/lock"
sh "$K" true 2>/dev/null; check "old lock without pid cleared" "$?/$(gone)" "0/free"

sh "$K" sh -c 'exit 3' 2>/dev/null; check "suite's exit code kept, lock released" "$?/$(gone)" "3/free"

sh "$K" sh "$K" sh -c 'exit 5' 2>/dev/null & p=$!
i=0
while [ "$i" -lt 5 ] && kill -0 "$p" 2>/dev/null; do
	sleep 1
	i=$((i + 1))
done
if kill -0 "$p" 2>/dev/null; then
	kill -KILL "$p" 2>/dev/null
	wait "$p" 2>/dev/null
	rc=timeout
	rm -f "$T/lock/pid" "$T/lock/repo"; rmdir "$T/lock" 2>/dev/null
else
	wait "$p"
	rc=$?
fi
check "nested call finishes without waiting" "$rc/$(gone)" "5/free"

sh "$K" sh -c 'holder=$(cat "$1/pid"); seen=$(sh "$2" cat "$1/pid") && [ "$seen" = "$holder" ] && [ -d "$1" ] && [ "$(cat "$1/pid")" = "$holder" ]' sh "$T/lock" "$K" 2>/dev/null
check "nested call keeps the outer holder's lock" "$?/$(gone)" "0/free"

sh "$K" sh -c "cat \"$T/lock/pid\" \"$T/lock/repo\" > \"$T/seen\"; sleep 6" 2>/dev/null &
sleep 1; t0=$(date +%s); sh "$K" true 2>/dev/null; waited=$(( $(date +%s) - t0 )); wait
check "live holder waited for" "$([ "$waited" -ge 4 ] && echo yes || echo no)" "yes"
check "pid and repo written" "$(wc -l < "$T/seen" | tr -d ' ')" "2"

for sig in TERM HUP; do
	sh "$K" sh -c "echo \$\$ > \"$T/suite\"; exec sleep 30" 2>/dev/null & p=$!
	sleep 1; kill "-$sig" "$p"; wait "$p"; rc=$?
	if kill -0 "$(cat "$T/suite")" 2>/dev/null; then alive=yes; else alive=no; fi
	check "on $sig: suite stopped, lock released" "$rc/$(gone)/$alive" "$([ $sig = TERM ] && echo 143 || echo 129)/free/no"
done

# Without job control (dash has none when there is no terminal) the
# wrapper would start with INT ignored and the case could not be played.
jc=$(set -m 2>/dev/null; sh -c 'trap "exit 7" INT; sleep 3' & q=$!; set +m 2>/dev/null; sleep 1; kill -INT "$q"; wait "$q"; echo $?)
if [ "$jc" = 7 ]; then
	# A background job of a non-interactive shell starts with INT ignored,
	# and a shell cannot trap a signal ignored on entry; job control (-m)
	# starts it with INT handled, as a make check run from a terminal is.
	set -m
	sh "$K" sh -c "echo \$\$ > \"$T/suite\"; exec sleep 30" 2>/dev/null & p=$!
	set +m
	sleep 1; kill -INT "$p"
	i=0
	while [ "$i" -lt 5 ] && kill -0 "$p" 2>/dev/null; do
		sleep 1
		i=$((i + 1))
	done
	if kill -0 "$p" 2>/dev/null; then
		kill -KILL "$(cat "$T/suite")" "$p" 2>/dev/null
		wait "$p" 2>/dev/null
		rm -f "$T/lock/pid" "$T/lock/repo"; rmdir "$T/lock" 2>/dev/null
		rc=timeout
	else
		wait "$p"
		rc=$?
	fi
	if kill -0 "$(cat "$T/suite")" 2>/dev/null; then alive=yes; else alive=no; fi
	check "on INT: suite stopped within seconds, lock released" "$rc/$(gone)/$alive" "130/free/no"
else
	echo "skip on INT: no job control in this shell"
fi

sh "$K" sh -c "sleep 30 & echo \$! > \"$T/grandchild\"; wait" 2>/dev/null & p=$!
sleep 1; kill -TERM "$p"; wait "$p"; sleep 1
if kill -0 "$(cat "$T/grandchild")" 2>/dev/null; then alive=yes; kill "$(cat "$T/grandchild")"; else alive=no; fi
check "on TERM: the suite's children stopped too" "$alive/$(gone)" "no/free"

mkdir "$T/lock"; echo $$ > "$T/lock/pid"
( sleep 6; rm -f "$T/lock/pid"; rmdir "$T/lock" ) &
t0=$(date +%s); sh "$K" true 2>/dev/null; waited=$(( $(date +%s) - t0 )); wait
check "another live holder's lock never taken" "$([ "$waited" -ge 4 ] && echo yes || echo no)" "yes"

mkdir "$T/lock"; echo $$ > "$T/lock/pid"
( sleep 6; rm -f "$T/lock/pid"; rmdir "$T/lock" ) &
t0=$(date +%s); SENHUB_RACE_LOCK_HOLDER=1 sh "$K" true 2>/dev/null; waited=$(( $(date +%s) - t0 )); wait
check "forged holder variable still waits for live holder" "$([ "$waited" -ge 4 ] && echo yes || echo no)" "yes"

mkdir "$T/bin"
cat > "$T/bin/df" <<'EOF'
#!/bin/sh
for last in "$@"; do :; done
printf '%s\n' "$last" > "$DF_ARG_FILE"
if [ "${FAKE_DF_EMPTY:-0}" = 1 ]; then
	exit 0
fi
if [ -n "${FAKE_FREE_FILE:-}" ]; then
	FAKE_FREE=$(cat "$FAKE_FREE_FILE")
fi
printf 'Filesystem 1024-blocks Used Available Capacity Mounted on\n'
printf 'map auto_home %s 0 %s 1%% /fake\n' "$FAKE_FREE" "$FAKE_FREE"
EOF
chmod +x "$T/bin/df"
PATH="$T/bin:$PATH"
DF_ARG_FILE="$T/df-arg"
GOCACHE="$T"
export PATH DF_ARG_FILE GOCACHE

rm -f "$T/ran"
FAKE_FREE=1048575 SENHUB_RACE_MIN_FREE_GB=1 sh "$K" touch "$T/ran" 2>"$T/err"
rc=$?
check "nearly full disk refuses before running" "$rc/$([ -e "$T/ran" ] && echo ran || echo absent)/$(gone)/$(wc -l < "$T/err" | tr -d ' ')" "75/absent/free/1"
check "refusal names free space and limit" "$(cat "$T/err")" "race-lock: not started: 0 GB free on the volume of $T, 1 GB needed; tell whoever manages this machine, do not clear the Go cache yourself"

rm -f "$T/ran"
FAKE_FREE=2097152 SENHUB_RACE_MIN_FREE_GB=1 sh "$K" touch "$T/ran" 2>"$T/err"
rc=$?
check "free space above the limit accepted" "$rc/$([ -f "$T/ran" ] && echo ran || echo absent)/$(gone)/$(wc -l < "$T/err" | tr -d ' ')" "0/ran/free/0"

rm -f "$T/ran"
FAKE_FREE=1048576 SENHUB_RACE_MIN_FREE_GB=1 sh "$K" touch "$T/ran" 2>"$T/err"
rc=$?
check "free space exactly at the limit accepted" "$rc/$([ -f "$T/ran" ] && echo ran || echo absent)/$(gone)" "0/ran/free"

rm -f "$T/ran"
(
	unset SENHUB_RACE_MIN_FREE_GB
	FAKE_FREE=15728639 sh "$K" touch "$T/ran"
) 2>"$T/err"
rc=$?
check "unset disk limit defaults to 15" "$rc/$([ -e "$T/ran" ] && echo ran || echo absent)/$(gone)" "75/absent/free"
check "default refusal names the 15 GB limit" "$(cat "$T/err")" "race-lock: not started: 14 GB free on the volume of $T, 15 GB needed; tell whoever manages this machine, do not clear the Go cache yourself"

rm -f "$T/ran"
FAKE_DF_EMPTY=1 FAKE_FREE=0 SENHUB_RACE_MIN_FREE_GB=1 sh "$K" touch "$T/ran" 2>"$T/err"
rc=$?
check "unreadable free space warns and runs" "$rc/$([ -f "$T/ran" ] && echo ran || echo absent)/$(gone)/$(cat "$T/err")" "0/ran/free/race-lock: cannot read the free space of $T; continuing"

rm -f "$T/ran" "$T/df-arg"
FAKE_FREE=1048575 SENHUB_RACE_MIN_FREE_GB=0 sh "$K" sh -c "SENHUB_RACE_MIN_FREE_GB=2 sh \"$K\" touch \"$T/ran\"" 2>"$T/err"
rc=$?
check "nested call bypasses its own disk limit" "$rc/$([ -f "$T/ran" ] && echo ran || echo absent)/$(gone)/$([ -e "$T/df-arg" ] && echo df || echo no-df)" "0/ran/free/no-df"

mkdir "$T/lock"
echo $$ > "$T/lock/pid"
echo "$T" > "$T/lock/repo"
echo 2097152 > "$T/free"
FAKE_FREE_FILE="$T/free" SENHUB_RACE_MIN_FREE_GB=1 sh "$K" true 2>"$T/err" & p=$!
sleep 1
if kill -0 "$p" 2>/dev/null; then waiting=yes; else waiting=no; fi
echo 0 > "$T/free"
i=0
while [ "$i" -lt 10 ] && kill -0 "$p" 2>/dev/null; do
	sleep 1
	i=$((i + 1))
done
kill -TERM "$p" 2>/dev/null
wait "$p"; rc=$?
check "disk filling while waiting refuses without touching holder" "$waiting/$rc/$(cat "$T/lock/pid")/$(cat "$T/lock/repo")/$(gone)" "yes/75/$$/$T/held"
rm -f "$T/lock/pid" "$T/lock/repo"
rmdir "$T/lock"

mkdir "$T/cache"
GOCACHE="$T/cache" FAKE_FREE=2097152 SENHUB_RACE_MIN_FREE_GB=1 sh "$K" true 2>"$T/err"
rc=$?
check "df measures a set GOCACHE" "$rc/$(cat "$T/df-arg")" "0/$T/cache"

mkdir "$T/cache-parent"
GOCACHE="$T/cache-parent/missing/cache" FAKE_FREE=2097152 SENHUB_RACE_MIN_FREE_GB=1 sh "$K" true 2>"$T/err"
rc=$?
check "df measures the nearest existing GOCACHE parent" "$rc/$(cat "$T/df-arg")" "0/$T/cache-parent"

GOCACHE=off FAKE_FREE=2097152 SENHUB_RACE_MIN_FREE_GB=1 sh "$K" true 2>"$T/err"
rc=$?
check "GOCACHE=off measures the current directory" "$rc/$(cat "$T/df-arg")" "0/$(pwd)"

rm -f "$T/seen" "$T/suite" "$T/grandchild" "$T/ran" "$T/err" "$T/df-arg" "$T/free" "$T/bin/df"
rmdir "$T/cache" "$T/cache-parent" "$T/bin" 2>/dev/null
rmdir "$T" 2>/dev/null
[ "$fails" -eq 0 ]
