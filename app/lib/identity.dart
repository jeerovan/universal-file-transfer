import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:basic_utils/basic_utils.dart';
import 'package:crypto/crypto.dart';

import 'invitation.dart';

// One in-memory keypair per invitation. Never write private material to disk.
Future<(SecurityContext, List<int>)> newIdentity() async {
  final (chain, key, password, digest) = await Isolate.run(() {
    final pair = CryptoUtils.generateEcKeyPair();
    final private = pair.privateKey as ECPrivateKey;
    final csr = X509Utils.generateEccCsrPem(
      {'CN': 'UFT session'},
      private,
      pair.publicKey as ECPublicKey,
    );
    final cert = X509Utils.generateSelfSignedCertificate(
      private,
      csr,
      1,
      cA: false,
    );
    final der = base64Decode(
      cert
          .split('\n')
          .where((line) => !line.startsWith('---'))
          .join()
          .replaceAll('\r', ''),
    );
    final pem = CryptoUtils.encodeEcPrivateKeyToPem(private);
    final password = Platform.isIOS ? token(32) : null;
    final key = password == null
        ? utf8.encode(pem)
        : Pkcs12Utils.generatePkcs12(pem, [cert], password: password);
    return (utf8.encode(cert), key, password, sha256.convert(der).bytes);
  });
  final context = SecurityContext();
  // Dart 3.14 on iOS imports the PKCS12 key without installing the leaf
  // certificate. A listener can bind in that state but cannot complete TLS.
  context.useCertificateChainBytes(chain);
  context.usePrivateKeyBytes(key, password: password);
  return (context, digest);
}
