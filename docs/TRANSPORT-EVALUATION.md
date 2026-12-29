# Should WebRTC carry local files too?

**WebRTC can carry both local and internet file data. Keep HTTPS as the LAN default for now.** Direct offline WebRTC won both 100 MB forward runs, came close at 1 GB and took about 14 minutes longer at 5 GB. HTTPS consistently reached the offer sooner. A follow-up confirmed that WebRTC can also work without UDP when direct TCP candidates are available. This makes a shared WebRTC data path feasible, with no clear performance or reliability benefit yet from replacing the working LAN path. No production code, website or Worker was changed for this experiment.

WebRTC protects data-channel messages with DTLS. The application still needs to authenticate the signaling exchange that conveys the peer's certificate fingerprint. This experiment used the same QR trust model as the app, with one pinned HTTPS request on the LAN. Replacing the payload transport alone would still leave that listener in place. See [RFC 8831, section 1](https://www.rfc-editor.org/rfc/rfc8831.html#section-1) and [RFC 8827, section 4](https://www.rfc-editor.org/rfc/rfc8827.html#section-4).

## How the published comparisons apply

I found no controlled study comparing these two native Flutter implementations with the same pinned identity, LAN, disk verification and receipt. The published tests help explain which measurements matter.

- [Drnasin, Grgic and Gledec, *Exploring WebRTC Potential for DICOM File Sharing*](https://www.vcl.fer.hr/papers_pdf/Exploring%20WebRTC%20Potential%20for%20DICOM%20File%20Sharing.pdf#page=8) compared file workloads on fast and constrained links. The authors found similar protocol-level performance for WebRTC and DICOMWeb STOW-RS. The HTTP/1.1 runs omitted TLS, and the WebRTC protocol test omitted a final receipt. Compression and batching also affected the application-level comparison.
- [Eskola and colleagues, *Performance Evaluation of WebRTC Data Channels*](https://tuhat.helsinki.fi/ws/portalfiles/portal/167373638/Eskola_webrtc.pdf#page=3) measured 18.12 MB/s at low latency and 1.82 MB/s at 50 ms simulated round-trip time in an older browser implementation. Buffering and latency changed throughput substantially. Those figures are specific to that test and do not predict current Flutter performance over the internet.
- The [browser transport benchmark](https://github.com/yohimik/ws-webrtc-benchmark#results) separates setup time from sustained throughput. Its loopback test uses a Go echo server and small messages. Its pooled HTTP connection also reuses prior setup. For our comparison both clients start fresh and connect directly to the device holding the file.
- [RFC 8835, section 3.4](https://www.rfc-editor.org/rfc/rfc8835.html#section-3.4) describes direct ICE-TCP candidates as another option when UDP is blocked. This is distinct from sending data through a TURN server. The main benchmark deliberately filtered out TCP candidates to measure the UDP path. The blocked-UDP result applies to that configuration.

## What ran

On 25 December 2026 the Windows 11 x64 and Debian 12 x64 machines used the same [Flutter benchmark source](../evaluation/README.md) and lockfile. Both used native release builds with Flutter 3.50.2, Dart 3.14.2 and flutter_webrtc 1.8.0. The two modes share the same executable on each OS. The desktop app does not load this package.

- **HTTPS** uses the [app's actual LAN sender and receiver](../app/lib/lan.dart), including claim, pinning, acceptance and the saved-file receipt.
- **WebRTC** uses an [experimental Flutter peer](../evaluation/lib/rtc.dart). The single-use signaling exchange checks the pinned certificate, session, invitation token, expiry and expected peer address. The signaling listener closes before file metadata or payload is sent. ICE has an empty server list. Each side exchanges only host UDP candidates on the chosen private address. The ordered, reliable channel uses negotiated ID 0, messages up to 64 KiB, a 2 MiB limit on unacknowledged data and progress acknowledgements every 512 KiB or at EOF.
- **Common checks** use real files made from a repeatable 1 MB pseudorandom block. Python computes an independent SHA-256 as it writes the source. Each sender pre-hashes the file. After automated acceptance the receiver writes sequentially, flushes and closes the staged file, checks its size, rereads it for SHA-256, renames it and exchanges a completion receipt. The driver requires the expected digest, both outcomes, correct lengths and successful process exits. New cases use fresh processes, credentials and files.
- **Control path** uses private process streams over SSH to automate the QR payload and test control. There is no QR camera, file picker, discovery, Cloudflare, STUN server, TURN, file relay or cloud storage in these tests. The physical machines remained connected to their normal Wi-Fi. The separate Linux isolation tests removed all external network routes.

## Windows sending to Debian

Trials ran serially. The 100 MB successes were ordered HTTPS, WebRTC, WebRTC, HTTPS, with a cancellation check just before the first use of each protocol. Sizes are decimal. Times are seconds except for setup, which is in milliseconds. See the [machine-readable results](../evaluation/results/measurements.jsonl) and [reproduction instructions](../evaluation/README.md).

| Payload | Transport | Setup ms | Data s | MB/s | Verify + receipt s | Saved s | Pre-hash s |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 100 MB A | HTTPS | 78.7 | 61.07 | 1.64 | 4.26 | 65.34 | 0.75 |
| 100 MB A | WebRTC | 548.4 | 44.30 | 2.26 | 4.23 | 48.54 | 0.78 |
| 100 MB B | WebRTC | 580.1 | 39.69 | 2.52 | 4.08 | 43.77 | 0.78 |
| 100 MB B | HTTPS | 47.2 | 59.09 | 1.69 | 4.53 | 63.62 | 1.11 |
| 1 GB | HTTPS | 58.5 | 601.17 | 1.66 | 47.55 | 648.73 | 6.94 |
| 1 GB | WebRTC | 817.5 | 596.19 | 1.68 | 44.60 | 640.79 | 7.10 |
| 5 GB | WebRTC | 1440.9 | 3963.99 | 1.26 | 209.55 | 4173.54 | 35.97 |
| 5 GB | HTTPS | 54.6 | 3098.17 | 1.61 | 213.91 | 3312.08 | 35.19 |

**Setup** starts when the receiver connects with an already parsed invitation and ends when it has reviewed the offer. It includes local signaling, ICE and channel opening for WebRTC. **Data** runs from just before automated acceptance through the receiver's final flush and close. **Saved** includes data, verification, rename and receipt. The sender's **pre-hash** is measured separately. The intervals exclude app startup, file generation, QR handoff, human decisions and the post-result process lifetime. They measure these implementations on these machines, including disk writes.

### Process cost

| Payload | Transport | Windows CPU s | Debian CPU s | Windows peak MiB | Debian peak MiB |
| --- | --- | ---: | ---: | ---: | ---: |
| 100 MB A | HTTPS | 4.78 | 24.06 | 71.49 | 172.44 |
| 100 MB A | WebRTC | 5.02 | 10.25 | 79.66 | 183.52 |
| 100 MB B | WebRTC | 5.20 | 9.84 | 79.61 | 180.89 |
| 100 MB B | HTTPS | 6.09 | 23.93 | 69.61 | 168.59 |
| 1 GB | HTTPS | 35.33 | 244.25 | 70.78 | 168.79 |
| 1 GB | WebRTC | 53.34 | 111.24 | 79.38 | 237.37 |
| 5 GB | WebRTC | 281.55 | 572.74 | 80.59 | 206.44 |
| 5 GB | HTTPS | 174.28 | 1202.10 | 68.68 | 221.50 |

[Process metrics](../evaluation/lib/metrics.dart) count CPU seconds across threads from transfer start through the terminal outcome on each peer, including verification. They exclude pre-hash and setup. Resident memory is the largest sample at transfer start or every 200 ms thereafter. It includes the Flutter runtime and native libraries. Sampling can miss brief spikes. Treat OS counters as within-machine comparisons. This experiment does not measure battery impact or the installed size of an app without the plugin.

WebRTC saved 100 MB in 44–49 seconds versus 64–65 seconds for HTTPS. At 1 GB the difference narrowed to 8 seconds over roughly 11 minutes. At 5 GB HTTPS finished 14 minutes 21 seconds earlier. WebRTC used less receiver CPU time in every forward run, with higher sender CPU time for both large files. Each large size was tested once per transport on a shared Wi-Fi network. Link conditions varied over the hours of testing. These results do not justify a file-size threshold for switching protocols.

The [Debian memory samples](../evaluation/results/receiver-memory.csv) show the 5 GB WebRTC receiver around 175 MiB near 2 GB and 203 MiB near 4 GB. HTTPS rose from 166 to 221 MiB over the same interval. Samples are from Linux process status approximately once a minute, aligned to the nearest receiver progress event. The faster 200 ms sampling produced the table above. Neither receiver held the entire file in memory. More runs are needed to explain the changes in resident memory and establish a bound. The WebRTC application window never exceeded 2 MiB in the completed tests.

### Direction matters

With Debian sending a **10 MB** file to Windows, HTTPS took 58.8 ms to set up, streamed at 0.309 MB/s and saved in 32.63 s. WebRTC took 495.9 ms to set up, streamed at 0.322 MB/s and saved in 31.19 s. Both passed. This is a directional smoke test. The link was asymmetric and these results do not predict reverse performance at 5 GB.

## Reliability checks

| Test | HTTPS | WebRTC |
| --- | --- | --- |
| Cancel after at least 8 MB of a 100 MB Windows offer | Both stopped. Receiver cleaned up in 139 ms | Both stopped. Receiver cleaned up in 714 ms |
| New transfer after cancellation | 100 MB verified | 100 MB verified |
| Two Debian namespaces, no public route | 100 MB verified in 50.37 s | 100 MB verified in 12.58 s with a direct host-to-host UDP pair |
| Outbound UDP blocked in the first namespace, 1 MB | Verified in 0.54 s | HTTPS signaling succeeded. Channel opening timed out at ICE after 20 s with 0 file bytes sent |

Each cancellation left the receiver's test directory empty. Timing runs from the receiver's cancellation request to its terminal result, including cleanup. A fresh transfer starts from byte zero. The WebRTC receiver drains outstanding ordered data while the peers confirm cancellation. The isolated tests ran both processes on one Debian computer with a virtual Ethernet pair. They establish offline operation and demonstrate a restriction on this UDP-only implementation. Their throughput is not a Wi-Fi benchmark.

**Save receipt during process termination.** A pilot reverse HTTPS run and an isolated transfer returned `ReceiptLost` after save. In the controlled Debian comparison the sender reported success but the receiver lost the final acknowledgement in both immediate-exit trials. All three alternating 1 MB trials that kept the event loop alive for one more second passed. The receiver retains the verified file at that point. In the normal measurements both processes remained alive for one second after reporting their result, outside the measured interval. This isolates a shutdown risk. It does not establish a fault during normal use of the open GUI. Test orderly shutdown and retain an explicit unconfirmed state if the final acknowledgement cannot be delivered.

### Follow-up with direct ICE-TCP

The [follow-up build](../evaluation/ice-modes.patch) changed only the candidate filter. We repeated the same restriction in the Debian namespaces. Both TCP-only and mixed TCP/UDP verified 1 MB. Mixed candidates also verified 100 MB in 12.48 s with UDP blocked. All three used a direct TCP pair. With the restriction removed the mixed build picked UDP for the 1 MB control. See the [separate results](../evaluation/results/ice-modes.jsonl). The TCP statistics included a peer-reflexive candidate (`prflx`), an address learned during the connection checks. Neither namespace had a route to a server outside the pair. See [RFC 6544, section 7.2](https://www.rfc-editor.org/rfc/rfc6544.html#section-7.2).

We also tested the two physical machines with TCP candidates required on Windows and both types allowed on Debian. Neither host had its network policy changed. These extra trials ran separately from the main series.

| Direction | Payload | Selected pair at receiver | Setup ms | MB/s | Saved s |
| --- | --- | --- | ---: | ---: | ---: |
| Windows to Debian | 100 MB | peer-reflexive to host, TCP | 7781.8 | 1.19 | 88.61 |
| Debian to Windows | 10 MB | host to peer-reflexive, TCP | 582.7 | 0.14 | 69.95 |

Both files verified. The forward setup spent 7.52 s in the signaling phase before applying the remote answer. That single slow connection cannot be attributed to ICE-TCP alone. Only the UDP-only build failed the namespace restriction. The result supports allowing both direct TCP and UDP candidates in the next prototype. It does not establish that TCP can traverse every firewall or NAT. Keep the direct-only policy, including when all available candidate pairs fail.

## Decision and follow-up

Keep the existing authenticated HTTPS route available on every LAN. Reuse file consent, progress, cancellation, staging and verification in the future WebRTC implementation. Consider an optional WebRTC bulk path only after trials on mobile devices, hotspots, faster wired links, multi-interface networks and networks with packet loss. If added, negotiate it before sending bytes and retain HTTPS when channel setup fails. Never silently restart a partial transfer or send a file twice. If neither direct path works, suggest a hotspot.

This is a transport experiment. It does not exercise the app UI, hostile senders, an actual internet connection between peers, mobile energy use, network switching or compatibility with the deployed v1 Worker. The Jeerovan website and its production configuration were untouched.

## Windows to Samsung A30 over mobile data · 28 December 2026

A separate [hardware trial](../evaluation/results/webrtc-a30-20261228.json) paired a Windows x64 release probe with the installed A30 debug app. The phone had Wi-Fi off and mobile data on. All eight transfers used a single authenticated, reliable, ordered WebRTC channel on a selected direct UDP pair. File payload totalled 28,148,128 bytes (26.84 MiB). Protocol overhead and retransmissions are additional. There was no TURN or relay. The development Worker handled signaling only.

The probe used the app's sender with timing counters and a configurable limit on bytes awaiting receiver credit. The A30 approved each synthetic file, verified the saved bytes and acknowledged completion. Time starts when Windows enters the transfer stage on acceptance and ends when it validates the receipt and queues its final confirmation. It excludes preparation, user approval, the phone's final UI transition and the separate codec tests. Speeds use decimal megabits per second.

| File, in trial order | Outstanding limit | File bytes | Receipt time | Verified Mbps |
| --- | ---: | ---: | ---: | ---: |
| Warm-up | 512 KiB | 524,288 | 0.948 s | 4.43 |
| ZIP A | 512 KiB | 5,244,598 | 4.470 s | 9.39 |
| ZIP A with Zstandard | 1 MiB | 5,244,731 | 3.405 s | 12.32 |
| ZIP B | 1 MiB | 5,244,598 | 10.800 s | 3.88 |
| ZIP B with Zstandard | 512 KiB | 5,244,731 | 10.139 s | 4.14 |
| CSV | 512 KiB | 4,400,000 | 3.848 s | 9.15 |
| CSV with Zstandard | 512 KiB | 1,068,388 | 0.967 s | 8.84 |
| CSV with Brotli | 512 KiB | 1,176,794 | 1.544 s | 6.10 |

### What limited the observed rate

The sender reported 541 and 549 KiB/s on the two slow runs. Its displayed average counts bytes before native enqueue and excludes final verification. The separate receiver credits arrive after each 256 KiB of writes. On those runs Windows spent 9.42 and 9.28 seconds waiting for credits and only 39 and 42 ms in the send calls. The native queue was nonempty in all 47 samples of each slow run. This locates the wait downstream of enqueue. These observations cannot distinguish network loss, congestion, SCTP recovery, Android scheduling and storage delays.

Aggregating bytes and receipt times for just the four ZIP trials gives 5.74 Mbps at 512 KiB and 5.91 Mbps at 1 MiB. Two trials per limit in a varying session cannot establish a gain. The ZIPs contained seeded random bytes to model poor compressibility. Each pair used the original and a Zstandard copy only 133 bytes larger. The timing spread between the ZIPs is much greater than the effect of the changed payload sizes. Individual internet speed tests measure different paths.

Keep the 512 KiB limit and 16 KiB frames. [RFC 8831](https://www.rfc-editor.org/rfc/rfc8831.html#section-6.6) recommends limiting message size when interleaving is unavailable. Multiple streams on the same association [share congestion control](https://www.rfc-editor.org/rfc/rfc8831.html#section-5). Use [buffered amount](https://developer.mozilla.org/en-US/docs/Web/API/RTCDataChannel/bufferedAmount) to bound the local queue and receiver credits to measure writes. The Windows plugin in this build exposes explicit queue queries. Depending solely on a low-water event risks a stall. A follow-up test should time receiver writes and [selected-pair statistics](https://www.w3.org/TR/webrtc-stats/#dom-rtcicecandidatepairstats) alongside arrival gaps, and repeat in both directions before tuning.

### Compression costs

The probe transferred precompressed files. An isolated ARM64 tool decoded those files on the phone and verified each restored SHA-256 against the original. Native codec timings below are medians of five in-memory runs after one warm-up on each machine. They exclude disk I/O, isolates, battery use and transfer time. The app did not negotiate compression in this experiment.

| 4.4 MB synthetic CSV | Size retained | Windows encode | A30 encode | A30 decode |
| --- | ---: | ---: | ---: | ---: |
| Zstandard level 1 | 24.3% | 11.4 ms | 52.0 ms | 16.4 ms |
| Zstandard level 3 | 28.0% | 22.1 ms | 150.4 ms | 27.2 ms |
| Brotli quality 1 | 26.7% | 19.8 ms | 91.3 ms | 56.6 ms |
| Brotli quality 4 | 24.2% | 83.7 ms | 430.3 ms | 41.1 ms |
| LZ4 | 41.6% | 6.7 ms | 28.6 ms | 5.3 ms |

LZ4 used a frame on Windows and a raw block on Android. The table shows the Windows size. Windows also tested fast gzip. All codecs expanded the random ZIPs slightly. A local-only test of the actual 269,147,024-byte debug APK with 256 KiB Zstandard level 1 blocks retained 47.9%. Three 64 KiB samples starting at byte zero, halfway through the file and 64 KiB before its end retained 95.6%, 36.8% and 39.3%. A filename filter or prefix-only sample would miss this opportunity.

### Selective compression experiment

A second Windows-only pass sampled the first and last 64 KiB and a 64 KiB range centered on the midpoint. If these samples saved more than 10% together, the test tried Zstandard level 1 on independent 256 KiB blocks and kept a compressed block only when it saved more than 10%. It checked the restored bytes and SHA-256. Sampling took 0.40–0.71 ms per file on this machine. The figures exclude a future wire header.

| Local input | Raw blocks | Compressed blocks | Bytes retained |
| --- | ---: | ---: | ---: |
| ZIP A | 21 | 0 | 5,244,598 of 5,244,598 |
| CSV | 0 | 17 | 1,080,030 of 4,400,000 |
| Debug APK | 194 | 833 | 129,014,256 of 269,147,024 |

The [native implementation](ARCHITECTURE.md#shared-file-blocks) now uses Zstandard level 1 with a 10% savings threshold and limits both the [decoder window and output size](https://www.rfc-editor.org/rfc/rfc8878.html#section-8). Mixed files can make sampling imperfect. These measurements used precompressed data and do not measure the speed of the integrated encoder and decoder. Already compressed media can still be limited by the direct network path.

### Integrated session check

The Windows Flutter test passed ZIP A and the CSV through two app sessions with in-memory message delivery. The sender read the original files after approval, and the receiver wrote and verified them. The CSV used 1,080,030 binary bytes across 17 compressed blocks, saving 75.5% of its original 4,400,000 bytes. The ZIP used all 5,244,598 original bytes and no compressed blocks. Sender control messages added 2,010 bytes for the CSV and 407 for the ZIP. These counts exclude WebRTC and network overhead. The separate A30 transfer checked interoperability on mobile data. It did not establish a sustained throughput rate.

## A30 LAN direction and disk writes

The [December 28 hardware measurements](../evaluation/results/lan-a30-20261228.json) used a Windows release build and instrumented Android builds. USB supplied the QR contents and collected counters. Synthetic file bytes went directly over pinned HTTPS on Wi-Fi. Each of six three-connection pairings sent the same bytes in both directions. Three pairings started on the A30 and three on Windows. The file picker and camera were outside this experiment.

With the A30 debug build, its median displayed rate was 6.95 MiB/s sending and 2.81 MiB/s receiving. Measuring just the middle 60% of the file at the receiver gave medians of 7.87 and 2.80 MiB/s respectively. Changing which device initiated the requests did not eliminate the gap. When the A30 received, its file writer was busy for a median 93% of transfer time, with 44% spent seeking. A single-connection 50,000,000-byte download removed seeks but still took 15,186 writes and ran at 2.53 MiB/s. A diskless TLS control also showed directional variation, so storage alone cannot explain the difference.

For the release comparison, Windows initiated both transfers of a 50,000,001-byte file to the A30. Each variant ran once without compression.

| A30 write strategy | Writes | Seeks | Transfer MiB/s | Flush, hash and rename | MiB/s through receipt |
|---|---:|---:|---:|---:|---:|
| Per HTTPS fragment | 6,107 | 6,105 | 4.80 | 2.68 s | 3.76 |
| Grouped by range up to 256 KiB | 192 | 191 | 7.10 | 2.73 s | 5.02 |

The grouped debug trial reached 2.78 MiB/s, below the comparable 3.29 MiB/s ungrouped run. These prototype results motivated grouping small writes. They do not predict a speed gain for the installed builds, WebRTC or any particular Wi-Fi link. The follow-up [loopback check](../app/test/lan_blocks_test.dart) verifies compression by counting encrypted traffic for highly compressible input in both directions. It makes no throughput claim.

## File size on the direct internet path

The [A30 size comparison](../evaluation/results/webrtc-size-a30-20261228.json) used one ordered WebRTC channel over a direct UDP pair. Windows used Wi-Fi and the A30 used mobile data. The instrumented release builds used the same transfer code as the shared file handling candidate. The development Worker provided signaling. USB passed pairing details and measurements. Both endpoints generated matching test files locally and the receiver approved the expected hash automatically.

All six transfers used a single range and verified the original bytes. The 48 MiB file contains 50,331,648 bytes, above the decimal LAN threshold. No payload block compressed. Total file data was 72 MiB, excluding overhead.

| Order | Sender | Size | Sender display KiB/s | Receiver writes KiB/s | Through verified receipt KiB/s |
|---:|---|---:|---:|---:|---:|
| 1 | Windows | 3 MiB | 950 | 623 | 577 |
| 2 | A30 | 3 MiB | 581 | 521 | 516 |
| 3 | Windows | 48 MiB | 798 | 793 | 760 |
| 4 | Windows | 3 MiB | 894 | 756 | 714 |
| 5 | A30 | 12 MiB | 781 | 764 | 759 |
| 6 | A30 | 3 MiB | 1,237 | 1,069 | 1,051 |

The 48 MiB download averaged 509 KiB/s over the first 3 MiB and 898 KiB/s over the last 3 MiB. The 12 MiB upload rose from 482 to 1,111 KiB/s over the same intervals. The largest file in each direction finished faster than its first control. The reverse direction stayed below 50 MB to respect the data cap. This session did not reproduce a consistent penalty for larger files.

The sender's last transfer-stage rate includes original bytes reserved for the native queue. It can run ahead of saved bytes, especially for a short file. Receiver rates end at the last completed write. Receipt rates include verification and the return confirmation to the sender. The receiver spent at most 1.1% of transfer time in file writes. Senders spent 68–99% of their transfer time waiting for write credits, with native send buffer data still queued in the median sample of every trial. These measurements do not establish whether the network, the transport or scheduling caused the delay. They give no evidence of three WebRTC connections.

## One versus three HTTPS connections on the A30

The [fixed-file Wi-Fi comparison](../evaluation/results/lan-size-a30-20261228.json) used the same 50,000,002-byte file in eight transfers on one paired session. Windows initiated the pinned HTTPS requests. The A30 hosted the session. Both ran instrumented release builds. The test override selected one whole range or the regular three ranges. Both endpoints measured the requested peak concurrency and verified the original bytes. Each receiver removed the synthetic save before the next trial. All file data stayed on the LAN, and the sender kept the payload raw.

| Order | Sender | Requests | A30 band | Receiver writes MiB/s | Through verified receipt MiB/s |
|---:|---|---:|---|---:|---:|
| 1 | Windows | 1 | 5 GHz | 3.56 | 2.95 |
| 2 | A30 | 3 | 5 → 2.4 GHz | 1.16 | 1.15 |
| 3 | Windows | 3 | 2.4 GHz | 1.92 | 1.74 |
| 4 | A30 | 1 | 2.4 GHz | 0.95 | 0.95 |
| 5 | Windows | 3 | 2.4 GHz | 1.80 | 1.64 |
| 6 | A30 | 1 | 2.4 GHz | 1.10 | 1.09 |
| 7 | Windows | 1 | 2.4 GHz | 1.85 | 1.66 |
| 8 | A30 | 3 | 2.4 GHz | 0.94 | 0.93 |

Windows reported 2.4 GHz throughout. The A30's sampled frequency changed from 5,300 MHz to 2,412 MHz during transfer 2. On the stable 2.4 GHz portion, one connection to the phone delivered 1.85 MiB/s. Together the two three-connection downloads delivered 1.86 MiB/s, calculated as total original bytes divided by total receiver transfer time. In reverse, one connection delivered 1.02 MiB/s across two runs and three delivered 0.94 MiB/s once. The transfer spanning the band change is excluded from these comparisons.

There is only one 5 GHz download and no corresponding three-connection run on that band. These observations cannot isolate a band effect or a distance effect. They show why comparing the fastest single-connection download with the slower split downloads would overstate the evidence against splitting. Keep the existing LAN policy pending stronger same-band results. For a small-file comparison, prefer receiver writes or verified receipt timing to sender queue progress.
