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
