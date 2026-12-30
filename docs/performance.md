# Session scanner performance

The scanner has a budget of 1% of one CPU core at idle, 5% during writes and 150 MB of peak resident memory. These figures cover 200 active session logs and 10,000 archived logs. The full app has a separate check at the end of this page.

## Live FSEvents on 28 December 2026

Each run used an Apple M1 Max, arm64, macOS 27.3 and Swift 6.2.4. For the default run both processes started their event streams. The baseline saw 721 processes on the host. The candidate saw 743. The workload on this Mac changed between phases, so use the absolute limits to judge the result.

| Measurement | Baseline `aeaf28f` | Candidate `a9d168a` | Limit |
|---|---:|---:|---:|
| Idle CPU, one core | 0.711% | 0.940% | <1% |
| CPU during writes | 4.000% | 4.013% | <5% |
| Peak RSS, decimal MB | 35.963 | 36.684 | <150 |
| Snapshot latency p50 / p95 / max, ms | 158.6 / 298.5 / 631.9 | 181.4 / 273.5 / 288.6 | Report only |
| Append markers observed | 800/800 | 800/800 | ≥720/800 |
| Snapshots published | 211 | 316 | Report only |

The candidate used slightly more CPU at idle and under writes in this run. Both versions stayed within budget. The main difference appears when writers leave their files open.

Candidate source and harness SHA-256 `446290921a4fa30b463926c023b8da5d5a0d543564a4974e7ac32ad7aa1e429e`.

## Repeat the measurement

Use a normal macOS user session where FSEvents can start. Run the following from the project root at `a9d168a7c79fc593d7a0de122eef66e746ed8f84` to compare against the same baseline.

```sh
NOTCH_REQUIRE_FSEVENTS=1 sh scripts/test.sh
BENCH_BASE=aeaf28f78d0cc38a2c2465b97ea393bf9c27fdf1 sh scripts/bench-sessions.sh --duration 40
BENCH_BASE=aeaf28f78d0cc38a2c2465b97ea393bf9c27fdf1 sh scripts/bench-sessions.sh --duration 40 --keep-open
```

The first command requires live delivery of a new Claude project, a new Codex date tree and an exec stdout log within two seconds. Without the environment variable, the suite can skip that check if the host denies access.

The benchmark builds both scanners locally. It uses the event workload for a baseline that already has a file watcher. Each invocation prints the path to its own directory under `/private/tmp/an06-bench.XXXXXX`. Check the exit status and both `event_stream_started` fields in `results.json`. A process that fell back to polling can still deliver all the markers.

Each fixture contains 100 Claude logs, 100 Codex rollouts and 5,000 archived files per vendor. The Claude status files share the controller PID. Startup must publish 200 working rows. The benchmark reads the host process list and restricts exec logs to its fixture.

After three seconds to settle, each binary runs for 40 seconds at idle and 40 seconds with 20 appends per second. It visits all 200 logs every ten seconds and allows two seconds for late arrivals. Timestamps in session titles measure the delay between an append and a published snapshot. CPU comes from the change in `getrusage` divided by elapsed time. RSS uses peak `ru_maxrss` including startup.

## Watch and scan cadence

File-level FSEvents use a 180 ms latency and an 80 ms batch window. Event paths retain the canonical spelling supplied by FSEvents, including `/private/tmp` and `/private/var`. Scanner keys and interests use `ConfigRoots.physical`.

Existing log trees stay on separate file-event roots. Missing config/log roots use their nearest existing ancestor on a directory-event stream, without `kFSEventStreamCreateFlagFileEvents`. Symlink entries also get a directory-level parent watch. Creating a missing root or replacing a symlink refreshes the watch plan. Claude interests cover only the config root itself, `projects/` and `sessions/`. Events under `todos`, `debug`, `history` and `file-history` are discarded before subtree-rescan flags are interpreted. Lost-event flags still request a full scan.

The scanner tracks exact Codex exec stdout paths, even if a log lives directly in the home directory. The stream may watch the parent folder, but the scanner ignores sibling files. Process events share a trailing refresh, with at least 1.5 seconds between refreshes. Exec and rollout discovery share an argument and environment cache keyed by PID and process start time. An exit, PID reuse or an observed exec invalidates the entry. For unchanged processes the scanner can skip `KERN_PROCARGS2`. Process names remain cached between repairs.

With working file streams, a 1.25s tick checks cached liveness and the tails of active logs while agents or hook requests are active. Once all rows are finished, a one-shot timer runs at their next retention expiry. If any file stream fails to start, the 1.5s timer instead performs full scans, including when no agents are live. The 30s safety scan retries stream startup and repairs process registrations. Watch recreation is gated by changed paths/roots, so a failed startup callback cannot cause a tight retry loop.

An active file with the same device, inode, modification time and read offset at EOF needs one `stat`. A changed file is opened and checked again with `fstat` so rotation cannot transfer the old offset to a replacement. A write to the WAL can wake the reader without waiting for SQLite to close it. Changes to the shared-memory index alone do not trigger another read. Ordinary directory notifications for a subtree already covered by file events are filtered, keeping recovery events for missing roots, links and dropped batches.

## Writers that keep their files open

The second run used the same two binaries. The controller flushed each append and kept all file descriptors open until the scanner stopped. Both event streams started. The baseline saw 731 processes and the candidate saw 760.

| Measurement | Baseline `aeaf28f` | Candidate `a9d168a` |
|---|---:|---:|
| Idle CPU, one core | 0.798% | 0.813% |
| CPU during writes | 0.569% | 1.009% |
| Peak RSS, decimal MB | 35.537 | 36.405 |
| Snapshot latency p50 / p95 / max, ms | 5092.2 / 9583.6 / 10042.6 | 648.2 / 1201.6 / 1364.6 |
| Append markers observed | 200/800 | 800/800 |

These counts measure intermediate titles visible to the app. A later title can replace an earlier one between scans even though both records remain on disk. Latencies cover only the observed markers. The baseline missed the 90% delivery threshold. The candidate passed both runs. The script's exit status describes the candidate.

## The fallback result from 16 October 2026

The earlier sandbox denied FSEvents. With full scans every 1.5 seconds the fallback consumed 7.304% of one core at idle and 7.856% under load. It delivered 800 of 800 markers, peaked at 41.632 MB RSS and missed both CPU limits. The benchmark exited with code 1. That run used `d2af2908cc24196e6d96be5d8fe110cf4cf1ae44` as its baseline. To measure this path again, check that the event stream failed to start before interpreting the numbers.

## Installed app

The scanner benchmark omits SwiftUI, usage scans, card readers, hooks and sounds. Launch the installed copy, close the list, cards and Settings, and let startup settle. Record the visible widget and the number of active sessions when comparing runs.

```sh
python3 scripts/check-idle-cpu.py --duration 40
```

This separate check reads CPU time and RSS from the one process at `/Applications/Agent Notch.app/Contents/MacOS/AgentsNotch`. Its default CPU limit is 5% of a core.
