# Reference sources

These are selected, unmodified copies from the revisions below. A `.txt` suffix keeps source files out of normal builds, test discovery and deployment. Remove that suffix mentally to find the original path. The folders are incomplete by design and cannot be used as standalone builds. Test commands refer to the complete upstream checkout.

## Jeerovan Connect

Local source at `~/Documents/GitHub/jeerovan.github.io`, commit `e6311f7e8d96dac29188e98ed2ebbd2a2e49db9e`. These selected files are for this private project handoff. Keep the website as the source of truth. The public service addresses in the client are existing endpoints. No account configuration, credentials, Wrangler state or deployment commands are included.

| Snapshot | Purpose | Git blob prefix |
|---|---|---|
| [_workers/Jeerovan/worker.mjs](jeerovan-v1/_workers/Jeerovan/worker.mjs.txt) | Pairing Worker and room lifecycle | `5e9ce3d20093` |
| [assets/js/connect/pair.js](jeerovan-v1/assets/js/connect/pair.js.txt) | QR interface and invitation handling | `43f9cd06a466` |
| [assets/js/connect/session.js](jeerovan-v1/assets/js/connect/session.js.txt) | WebRTC and verification | `2d08ad55395a` |
| [assets/js/transfer/files.js](jeerovan-v1/assets/js/transfer/files.js.txt) | File transport and backpressure | `51e51b9d6ed5` |
| [tests/connect.cjs](jeerovan-v1/tests/connect.cjs.txt) | Room tests | `f1c4af6aefd3` |
| [tests/transfer.cjs](jeerovan-v1/tests/transfer.cjs.txt) | Browser transfer tests | `813234ab9c38` |

## LocalSend v1.19.1

Original [LocalSend release](https://github.com/localsend/localsend/releases/tag/v1.19.1) at [`e81861cbb444a423a86262b2731c917ba7ed2eaf`](https://github.com/localsend/localsend/tree/e81861cbb444a423a86262b2731c917ba7ed2eaf). The snapshot includes both Flutter and Rust reference code. Retain the [upstream license](localsend/LICENSE) and applicable notices when incorporating code. Mark modified files. The separate [protocol v2.2](https://github.com/localsend/protocol/blob/62bd3406ec80d62f2ed46269cdc06c4dcc391083/README.md) describes the upload and reverse download APIs.

| Snapshot | Purpose | Git blob prefix |
|---|---|---|
| [LICENSE](localsend/LICENSE) | Apache 2.0 license | `129b09014da3` |
| [app/lib/provider/network/send_provider.dart](localsend/app/lib/provider/network/send_provider.dart.txt) | Flutter send orchestration | `b45293942b5b` |
| [app/lib/provider/network/server/controller/receive_controller.dart](localsend/app/lib/provider/network/server/controller/receive_controller.dart.txt) | Receive decisions and saved files | `cc3f4808b10d` |
| [app/lib/provider/network/server/controller/send_controller.dart](localsend/app/lib/provider/network/server/controller/send_controller.dart.txt) | Reverse download controller | `a41b3df4c21e` |
| [app/test/unit/provider/send_provider_test.dart](localsend/app/test/unit/provider/send_provider_test.dart.txt) | Send workflow tests | `c61a518473df` |
| [packages/core/src/http/server/v2.rs](localsend/packages/core/src/http/server/v2.rs.txt) | v2 HTTP server | `45557a8906d5` |
| [packages/core/src/http/client/v2.rs](localsend/packages/core/src/http/client/v2.rs.txt) | v2 HTTP client | `a92b23faf248` |
| [packages/core/src/http/dto_v2.rs](localsend/packages/core/src/http/dto_v2.rs.txt) | v2 metadata and response types | `9f9598217c2a` |

## Additional documentation

- [Cloudflare STUN service and endpoints](https://developers.cloudflare.com/realtime/turn/)
- [WebRTC offer, answer and signaling](https://webrtc.org/getting-started/peer-connections)
- [WebRTC data channels and message size](https://developer.mozilla.org/en-US/docs/Web/API/WebRTC_API/Using_data_channels)
- [Android local-only hotspot](https://developer.android.com/develop/connectivity/wifi/localonlyhotspot)
- [Apple local network privacy](https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy)
