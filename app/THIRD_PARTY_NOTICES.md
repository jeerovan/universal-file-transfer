# LocalSend

LocalSend contributors, v1.19.1, revision e81861cbb444a423a86262b2731c917ba7ed2eaf
https://github.com/localsend/localsend

The reverse download workflow in lib/lan.dart adapts the prepare-download offer, session and file ID mapping, download target selection and sequential writer pattern from these sources.

- app/lib/provider/network/server/controller/send_controller.dart
- packages/core/src/http/dto_v2.rs
- packages/core/src/http/client/v2.rs

Modified for Universal File Transfer. The native Dart implementation replaces the Rust bridge and browser routes with a pinned, single-use HTTPS session, explicit receiver consent, streamed staging, SHA-256 verification and a save receipt. The protocols are distinct.

Apache License 2.0. The unmodified license is bundled in licenses/LocalSend.txt.
