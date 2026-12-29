# LocalSend

LocalSend contributors, v1.19.1, revision e81861cbb444a423a86262b2731c917ba7ed2eaf
https://github.com/localsend/localsend

The reverse download workflow in lib/lan.dart adapts the prepare-download offer, session and file ID mapping, download target selection and sequential writer pattern from these sources.

- app/lib/provider/network/server/controller/send_controller.dart
- packages/core/src/http/dto_v2.rs
- packages/core/src/http/client/v2.rs

Modified for GlobalSend. The native Dart implementation replaces the Rust bridge and browser routes with a pinned, single-use HTTPS session, explicit receiver consent, streamed staging, SHA-256 verification and a save receipt. The protocols are distinct.

The default destination selection in lib/received_file.dart adapts app/lib/util/native/directories.dart. Mobile gallery fallback follows packages/localsend_isolates/lib/src/task/server/file_saver.dart with verified staging before publication.

Apache License 2.0. The unmodified license is bundled in licenses/LocalSend.txt.

# Zstandard

The app uses [zstd_dart](https://pub.dev/packages/zstd_dart) to build and call [Zstandard](https://github.com/facebook/zstd). The BSD license for the native library is bundled in [licenses/Zstandard.txt](licenses/Zstandard.txt).

# BIP-39 English word list

GlobalSend uses the [English vocabulary](https://github.com/bitcoin/bips/blob/master/bip-0039/english.txt) from [BIP-39](https://github.com/bitcoin/bips/blob/master/bip-0039.mediawiki) to generate one-use pairing phrases. The vocabulary is bundled in lib/join_words.dart with whitespace changes only. Original SHA-256 `2f5eed53a4727b4bf8880d8f3f199efc90e58503646d9ff8eff3a2ed3b24dbda`.

MIT License

Copyright (c) BIP-39 authors and contributors, including Marek Palatinus, Pavol Rusnak, Aaron Voisine and Sean Bowe.

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
