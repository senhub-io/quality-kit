#!/bin/sh
# Tests of scripts/race-lock.sh in a scratch lock directory.
#   tests/race-lock.sh [path/to/race-lock.sh]
set -u
K="${1:-$(dirname "$0")/../scripts/race-lock.sh}"
T=$(mktemp -d)
SENHUB_RACE_LOCK="$T/lock"
export SENHUB_RACE_LOCK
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

rm -f "$T/seen" "$T/suite" "$T/grandchild"
rmdir "$T" 2>/dev/null
[ "$fails" -eq 0 ]
