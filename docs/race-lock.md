# Machine-wide lock for -race suites

Race-detector test suites are heavy. On a machine shared by several repositories and sessions, only one runs at a time. Every repository uses the same script, `scripts/race-lock.sh`, copied unchanged from this kit. Its tests are in `tests/race-lock.sh`.

```sh
GOMAXPROCS=4 scripts/race-lock.sh go test -race -p 2 -count=1 ./...
```

## Convention

1. **The lock is one directory, taken by `mkdir`, which is atomic.** No other file, flock or tool is used. Its path is found in this order, so that no personal path is ever versioned:
   1. the environment variable `SENHUB_RACE_LOCK`;
   2. `git config --get hooks.raceLock`, set in each clone's `.git/config` or in the user's git config, never versioned. Every clone on the same machine sets the same path, otherwise it does not share the lock;
   3. otherwise `${TMPDIR:-/tmp}/race.lock.<uid>`, one per user, so that another user of the machine can neither hold nor clear it.
2. **The holder writes two files as soon as it holds the lock:** `pid`, the process id of the script, and `repo`, the path of the repository being tested. Nothing else goes in the directory. Taking the lock by hand, with a bare `mkdir`, is not allowed: always go through the script.
3. **A live holder is never taken over,** however long its suite runs. A waiter checks it with `kill -0 <pid>`, and waits while that succeeds.
4. **A dead holder is cleared:** a lock whose `pid` names a process that no longer runs. A lock with no `pid` for more than 5 minutes is also cleared: that run was killed between its `mkdir` and its `pid` write. Clearing first moves the directory aside with `mv`, which is atomic, then checks that the `pid` it moved is the one it judged dead. Two waiters that saw the same dead holder can therefore never remove the lock one of them has just taken.
5. **Release on EXIT, INT, TERM and HUP.** On a signal, the suite and all its descendants are stopped (deepest first) and waited for; INT stops them with TERM, because a command started in the background by a non-interactive shell ignores INT: neither it nor its test binaries outlive the lock. Only a lock whose `pid` is the releaser's own is released. Release removes the two files with `rm -f`, then the directory with `rmdir`; never `rm -rf`.
6. **Never skip the suite.** Waiting is the rule, and no timeout turns the wait into a failure. A waiter prints the pid and repository it waits for about once a minute.
7. **The exit code is the suite's own.**
8. **A nested call joins the run that already holds the lock.** The holder exports `SENHUB_RACE_LOCK_HOLDER` with its pid, and commands in its run inherit it. Before waiting, a call runs its command directly when that value is non-empty, matches the lock's `pid` file, and names a process that is still alive. It does not take, write, or release the lock; any other value is ignored. Two nested suites started in parallel by the same run are not serialised: both run under the outer run's lock.
9. **A nearly full disk refuses the run.** Before every lock attempt, the volume of `$GOCACHE` (found with `go env GOCACHE` when it is unset, otherwise the current directory; a missing directory is replaced by its nearest existing parent) must have at least `SENHUB_RACE_MIN_FREE_GB` GB free, where 1 GB is 1048576 KB. The default is 15 and 0 disables the check. Below the limit, nothing runs, no lock is taken, and the script exits 75; an unreadable free-space value warns and lets the run continue. Nested calls still join their holder directly.

Accepted residual risk: if a dead holder's pid is reused by an unrelated live process, the waiter keeps waiting. It names what it waits for, so a person can check and clear the lock.

## Updating the script

`sh` reads a running script as it goes. A waiting copy breaks if its file is rewritten in place. Always write the new version to a temporary file, then `mv` it over the old one.
