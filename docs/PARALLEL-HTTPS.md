# LAN HTTPS with one or three connections

**Three connections reduced verified-save time by about 28% on the tested Windows-to-Debian Wi-Fi link.** For 1 GB they saved 2 minutes 58 seconds. These measurements describe the original desktop prototype. The [current LAN implementation](ARCHITECTURE.md#milestone-1-decision-and-wire-format) uses three ranges above 50,000,000 bytes and shares three downloads across a batch.

The [experimental patch](../evaluation/parallel-https.patch) compares one HTTPS response with three concurrent responses for **one accepted file**. At measurement time the app used a single response. Both modes ran in the same private Flutter release executable on each machine on 25 December 2026. No change was made to the public protocol, website or Worker. See the [benchmark instructions](../evaluation/README.md#one-versus-three-https-connections) and [measurements](../evaluation/results/parallel-https.jsonl).

## Measurements

File sizes are decimal, capped at 1 GB per case. Data time starts at automated acceptance and includes the HTTPS data requests and final disk flush. Saved time also includes the receiver's full SHA-256 reread, rename and receipt. Setup and sender pre-hash happen earlier. Control requests for pairing and completion are separate from the data connection count.

| Environment and direction | Size | Sockets | Data s | MB/s | Saved s |
| --- | ---: | ---: | ---: | ---: | ---: |
| Windows to Debian, Wi-Fi | 100 MB | 1 | 59.43 | 1.68 | 64.13 |
| Windows to Debian, Wi-Fi | 100 MB | 3 | 41.68 | 2.40 | 46.54 |
| Windows to Debian, Wi-Fi | 1 GB | 1 | 596.01 | 1.68 | 641.18 |
| Windows to Debian, Wi-Fi | 1 GB | 3 | 416.47 | 2.40 | 463.19 |
| Debian to Windows, Wi-Fi | 10 MB | 1 | 52.67 | 0.19 | 52.81 |
| Debian to Windows, Wi-Fi | 10 MB | 3 | 44.80 | 0.22 | 45.00 |
| Isolated Debian, virtual Ethernet | 100 MB | 1 | 46.09 | 2.17 | 50.50 |
| Isolated Debian, virtual Ethernet | 100 MB | 3 | 43.13 | 2.32 | 47.56 |

The 100 MB rows are averages of two successes in each mode, in the order 1, 3, 3, 1. On the physical link the individual verified-save times were 64.21 and 64.04 seconds with one connection, 45.38 and 47.70 seconds with three. That is 42.6% more payload throughput and 27.4% less time through verified save. Mean receiver CPU time fell from 24.15 to 19.12 seconds. Mean sampled receiver peaks were 169.86 and 168.04 MiB. In the isolated Debian comparison throughput increased 6.9% and receiver CPU time rose from 20.16 to 21.10 seconds.

The 1 GB pair ran once in the order 1, 3. Throughput rose by 43.1% and time through verified save fell by 27.8%. Sender CPU time was 34.44 versus 32.73 seconds. Receiver CPU time was 241.36 versus 189.19 seconds. Sender peak resident memory was 68.74 versus 70.81 MiB. Receiver peak resident memory was 170.35 versus 230.94 MiB, a 60.59 MiB increase in this pair. The process measurements include runtime and native allocations. A single pair cannot establish the cause of the difference.

The 10 MB reverse pair is a single check in each mode. It ran in the order 3, 1. The two endpoints on virtual Ethernet shared one Debian machine, with no public route. They establish offline operation. The physical machines used their existing Wi-Fi. Network load and signal strength were not controlled. A more stable LAN by itself does not guarantee that more connections will increase throughput.

## Implementation and safeguards

- The sender advertises a three-stream experimental offer in the test copy. The matched receiver uses three authenticated requests. Each response streams a fixed half-open interval from `floor(size × i / 3)` up to `floor(size × (i + 1) / 3)`. The sender rejects duplicate parts and unknown indices. Files smaller than three bytes use one stream.
- The existing client checks the QR certificate pin for each socket. The harness passes the invitation through private pipes and supplies acceptance. No file bytes travel over SSH. The receiver verifies the expected start offset, content length and end of each stream. The driver checks both the number of distinct data sockets and peak overlapping responses. It records only counts.
- One staged file receives all parts. A single file handle serializes seeks and writes while up to three streams are downloading. Each reader waits for its write to finish before advancing. Progress counts written bytes across all three parts. No merge pass is required.
- The sender accepts a receipt only after all parts have been sent. The receiver checks whole-file length and SHA-256 before rename. The driver also compares both digests to the independent fixture hash and requires successful process exits.

## Failure and recovery

An early loopback test showed that closing a response before the cancellation request reached the sender could turn a cancellation into a failure. The prototype now waits for the cancellation signal before leaving each active response. All nine prototype tests passed, including uneven boundaries, tiny files, concurrent cancellation, and same-length corruption. The existing 20 app tests and one original benchmark test also passed.

The first physical cancellation attempt failed before the offer reached the receiver (`Unreachable`, zero file bytes). The reason remains unknown. Subsequent physical transfers connected. On retry, all three streams were active. The receiver requested cancellation after 8,003,103 bytes and finished cleanup in 2.61 seconds. Both peers reported cancellation, the staging directory was empty, and a fresh 20 MB transfer verified successfully.

For comparison, the single-connection control reached the cancelled state in 116 ms after 8,003,583 bytes and verified a fresh 20 MB transfer. The 2.61 s three-connection result is one observation. Repeat cancellation under contention and interrupted connections before enabling it in the app.

## Recommendation at the time of the experiment

Keep the prototype for further LAN testing. If adopted, negotiate support before acceptance, keep one connection for older peers and provide a clean fallback before starting any file data. Verify bounded memory on phones, successful cancellation when a single range stalls, and consistent performance in both directions on wired links and hotspots. The experiment does not establish a safe size threshold. It leaves internet routing unchanged.
