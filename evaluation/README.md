# LAN transport benchmark

This private Flutter package compares the [app's HTTPS implementation](../app/lib/lan.dart) with an experimental ordered WebRTC data channel. The [evaluation report](../docs/TRANSPORT-EVALUATION.md) records the decision, measurements and limits. The app has no dependency on this package. Do not package the benchmark with a release.

## Test the paired WebRTC workflow

From this directory, run `flutter pub get` and `flutter test --no-pub -d windows integration_test/session_test.dart` on a desktop with a private IPv4 interface. The test connects two native WebRTC peers using in-memory SDP and direct host candidates. It hands the ordered channels to the [file session adapter](lib/session_channel.dart). Both peers use the same model as the LAN app to choose files, review a batch and accept a subset before transferring. The test checks both directions on one session, including an empty file and a payload larger than the flow-control window.

This test uses the [shared app adapter](../app/lib/session_channel.dart) after a verified data channel opens. See the [native test instructions](../signaling/README.md) for QR and Worker coverage. QR-based internet rendezvous, remote peer verification and STUN on separate networks remain independent checks. Neither the website nor the deployed v1 Worker is contacted.

## Build two test binaries

Use a throwaway working directory for each copy. Keep `app/` beside `evaluation/`. On Debian use a private directory created with `mktemp -d /tmp/uft-rtc-XXXXXXXX` and copy just the necessary source files for those two packages. Exclude credentials, local configuration, generated directories, logs and actual user files.

Use the same Flutter SDK and lockfile on both machines. These runs used Flutter 3.50.2, Dart 3.14.2 and `flutter_webrtc` 1.8.0. Install the normal Flutter desktop build prerequisites and the native WebRTC plugin dependencies. The first build may download native libraries. Only the built executables are required for offline transfers.

From `evaluation/` on each machine run the following.

```sh
flutter pub get
dart format --output=none --set-exit-if-changed lib test
flutter analyze --no-pub
flutter test --no-pub
```

Use `flutter build windows --release --no-pub` on Windows x64 and `flutter build linux --release --no-pub` on Debian x64. Debian needs Python 3.9 or newer, Xvfb, xauth and xvfb-run. The isolation checks also use iproute2, util-linux and permission to create unprivileged user and network namespaces. No root access or changes to host routes are needed.

## Windows and Debian on the same LAN

Use test machines with sufficient disk space for one file at each end. Keep both awake and avoid other large transfers. Use a private IPv4 LAN with a direct SSH connection to the Debian host. The orchestrator uses the two numeric endpoints of that connection. The remote peer must be able to open an ephemeral listener for reverse runs.

Set these variables in the Windows process environment before running the driver.

| Variable | Meaning |
| --- | --- |
| `UFT_PEER` | Debian SSH user and address in OpenSSH destination syntax |
| `UFT_HOSTFILE` | Path to a known_hosts file with the previously verified server key |
| `UFT_REMOTE` | Absolute path to the remote `evaluation` directory under the private temporary directory above |

The Windows driver uses OpenSSH with strict host key checking and password authentication. Use a private SSH_ASKPASS helper with `SSH_ASKPASS_REQUIRE=force` and a nonempty `DISPLAY` so SSH cannot consume the protocol stream. Keep secrets out of command lines, logs and the source tree.

Run from Windows PowerShell in `evaluation/`. Each invocation starts new native processes and checks the exit statuses, planned byte count, outcome and advertised digest against a separately computed SHA-256. Only the test fixture is transferred. The driver deletes its unique test directories after the case. Use a different output file for each run.

```powershell
New-Item -ItemType Directory -Force run | Out-Null
py -3.12 -I -B tool/bench.py sample https:f:100:ok rtc:f:100:ok | Set-Content -Encoding utf8 run/sample.jsonl
if ($LASTEXITCODE -ne 0) { throw 'A trial failed' }
py -3.12 -I -B summarize.py run/sample.jsonl
```

The four fields in a case are transport (`https`, `https-auto` or `rtc`), direction (`f` for Windows sending, `r` for Debian sending), decimal megabytes and expected outcome (`ok` or `cancel`). **Limit new test files to 1 GB (1000 decimal MB) each.** Use `cancel` only for files appreciably larger than 8 MB. Use a fresh invitation after cancellation. Serial runs avoid contention. The driver stops on a failed case. The first argument is a run label, with `prep` and `clean` reserved for the remote helper.

## Independent offline check on Debian

The script requires a new namespace. It creates a second namespace connected by a virtual Ethernet pair and verifies that neither has a public route. The display and control pipes stay local. Run from `evaluation/` on Debian.

```bash
mkdir -p run
xvfb-run -a unshare -Urn bash tool/offline.sh isolated https:f:100:ok rtc:f:100:ok > run/isolated.jsonl
python3 -I -B summarize.py run/isolated.jsonl
```

To test a UDP restriction, apply the following rule **only inside the disposable namespace**. The first transfer should succeed. The second should time out at ICE with zero bytes sent. The driver exits with a failure status for that expected negative control.

```bash
xvfb-run -a unshare -Urn bash -ec '
  ip -4 rule add priority 30 ipproto udp unreachable
  ip -4 rule show pref 30 | grep -q ipproto.udp.unreachable
  exec bash tool/offline.sh restricted https:f:1:ok rtc:f:1:ok
' > run/restricted.jsonl
```

To check immediate process shutdown, prefix a separate 1 MB HTTPS isolated command with `UFT_IMMEDIATE_EXIT=1`. The normal harness leaves the event loop running for a second after recording the result. A receipt error means the receiver already renamed the verified file and did not confirm delivery of the acknowledgement. The driver still treats this as a failed trial.

## Direct ICE-TCP follow-up

The main build offers only UDP host candidates. To test whether direct TCP works through the same restriction, build a disposable second copy of the package on Debian. Keep it beside the original so that both use the same `../app` dependency. The [test patch](ice-modes.patch) changes only which transport types the SDP filter accepts.

```bash
set -e
probe=$(mktemp -d ../evaluation-ice-XXXXXXXX)
tar --exclude=ephemeral -cf - lib tool linux pubspec.yaml pubspec.lock analysis_options.yaml |
  tar -xf - -C "$probe"
tr -d '\r' < ice-modes.patch | (cd "$probe" && git apply -)
cd "$probe"
flutter pub get --offline
flutter analyze --no-pub
flutter build linux --release --no-pub
mkdir -p run
```

In that copy run the restricted check above with just `rtc:f:1:ok`. Prefix the command with `UFT_TCP_ONLY=1` for TCP-only candidates and repeat with `UFT_TCP_ONLY=0` to allow both UDP and TCP. Use distinct output files. Repeat with 100 MB, then run the mixed 1 MB case without the restriction as a control. Check the receiver's `selected` candidate types and protocol before counting a success. The [additional checks](results/ice-modes.jsonl) are separate from the main results. Run the original `summarize.py` with `--expected tcp` for the direct TCP logs. The default requires host-to-host UDP for successful WebRTC cases.

For a two-machine TCP check, apply the patch in fresh copies on both platforms, using a separate private Debian directory in the layout described above. Build each release normally. Set `UFT_TCP_ONLY=1` only on Windows before running the two-machine driver with `rtc:f:100:ok` and `rtc:r:10:ok`. Debian accepts both protocols. The test requires a selected TCP pair. Leave the main UDP benchmark binaries unchanged.

## One versus three HTTPS connections

Build both peers from the same source. Use `https` to suppress parallel negotiation and keep a one-response baseline. Use `https-auto` for the app’s default policy. At or below 50 decimal MB this sends one response. Above 50 MB it sends three ranges. The driver checks the sender’s peak active responses on successful transfers. Run `flutter test --no-pub test/batch_test.dart` from `app/` for the real TLS boundary and multi-file cases.

```powershell
py -3.12 -I -B tool/bench.py compare https:f:100:ok https-auto:f:100:ok https-auto:f:100:ok https:f:100:ok | Set-Content -Encoding utf8 run/compare.jsonl
if ($LASTEXITCODE -ne 0) { throw 'Comparison failed' }
py -3.12 -I -B summarize.py run/compare.jsonl
```

The [original experiment](../docs/PARALLEL-HTTPS.md) used the historical [parallel HTTPS patch](parallel-https.patch) and a forced `https3` mode in a disposable pre-batch checkout. It counted distinct sockets and overlapping responses even for small files. Keep that patch with the original evidence. It does not apply to the current app.

## Interpreting the output

`summarize.py` converts one or more JSON Lines logs to the compact format in [results](results/measurements.jsonl). Check the status of each record. Timings use monotonic clocks on each peer. Use the receiver clock to compare setup, payload and verified save, and each process's own counters for CPU and sampled resident memory. The report defines the intervals. The driver passes the QR invitation in memory over the test control path. Avoid capturing child process streams directly because they include a live invitation. No file chooser, camera or production signaling endpoint participates.
