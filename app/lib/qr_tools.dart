import 'dart:async';
import 'dart:io';
import 'dart:typed_data' show BytesBuilder;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart' show ShareParams, SharePlus;

import 'file_selection.dart';
import 'invitation.dart';
import 'qr_image.dart';
import 'transfer_model.dart';

Future<String?> pickQrFile(DateTime Function() clock) async {
  if (Platform.isAndroid) {
    final selection = await pickAndroidFiles(qr: true);
    try {
      if (selection.files.isEmpty) return null;
      return await _decodeQrFile(XFile(selection.files.single.path), clock);
    } finally {
      await selection.release();
    }
  }
  final file = await openFile(
    acceptedTypeGroups: const [
      XTypeGroup(
        label: 'QR images',
        extensions: ['png', 'jpg', 'jpeg'],
        mimeTypes: ['image/png', 'image/jpeg'],
        uniformTypeIdentifiers: ['public.png', 'public.jpeg'],
      ),
    ],
  );
  if (file == null) return null;
  return _decodeQrFile(file, clock);
}

Future<String> _decodeQrFile(XFile file, DateTime Function() clock) async {
  final length = await file.length();
  if (length <= 0 || length > maxImageBytes) throw const FormatException();
  // Bound the read even if the file grows after checking its length.
  final bytes = BytesBuilder(copy: false);
  await for (final chunk in file.openRead(0, length)) {
    bytes.add(chunk);
  }
  final code = await compute(readCode, bytes.takeBytes());
  // Reject unrelated or expired codes before retiring our own invitation.
  Invitation.parse(code, clock());
  return code;
}

const _filename = 'Transfer QR.png';

/// Keyed by the displayed image. Its timer and temporary share file have
/// the same lifetime as that image, independent of discovery updates.
class QrTools extends StatefulWidget {
  const QrTools({
    super.key,
    required this.model,
    required this.image,
    required this.run,
    required this.scanFile,
  });

  final TransferModel model;
  final Uint8List? image;
  final Future<void> Function(Future<void> Function())? run;
  final Future<void> Function() scanFile;

  @override
  State<QrTools> createState() => _QrToolsState();
}

class _QrToolsState extends State<QrTools> {
  Timer? _ticker;
  File? _shared;

  @override
  void initState() {
    super.initState();
    if (widget.image != null) {
      _ticker = Timer.periodic(
        const Duration(seconds: 1),
        (_) => setState(() {}),
      );
    }
  }

  @override
  void dispose() {
    _ticker?.cancel();
    if (_shared case final file?) unawaited(_discard(file));
    super.dispose();
  }

  Future<void> _discard(File file) async {
    try {
      await file.delete();
      await file.parent.delete();
    } on FileSystemException {
      // The system may already have reclaimed its cache.
    }
  }

  Future<File> _prepare(Uint8List png) async {
    final root = Platform.isAndroid
        ? await getTemporaryDirectory()
        : Directory.systemTemp;
    final cache = await Directory(p.join(root.path, 'uft-qr')).create();
    final folder = await cache.createTemp();
    final file = File(p.join(folder.path, _filename));
    try {
      await file.writeAsBytes(png);
      if (mounted) {
        _shared = file;
      } else {
        await _discard(file);
      }
      return file;
    } catch (_) {
      await _discard(file);
      rethrow;
    }
  }

  Future<void> _share(BuildContext button, Uint8List png) async {
    if (!mounted || !await widget.model.canShareQr(png) || !mounted) return;
    if (Platform.isLinux) {
      // Linux has no file target in share_plus. Ask where to save the image.
      final location = await getSaveLocation(
        suggestedName: _filename,
        confirmButtonText: 'Save QR to share',
        acceptedTypeGroups: const [
          XTypeGroup(label: 'PNG image', extensions: ['png']),
        ],
      );
      if (location == null ||
          !mounted ||
          !await widget.model.canShareQr(png) ||
          !mounted) {
        return;
      }
      await File(location.path).writeAsBytes(png);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'QR saved. Share it only with the device you want to pair.',
            ),
          ),
        );
      }
      return;
    }

    final file = _shared ?? await _prepare(png);
    if (!mounted || !await widget.model.canShareQr(png) || !button.mounted) {
      return;
    }
    if (Platform.isAndroid) {
      // Grant read access only to the app selected in the system chooser.
      const files = MethodChannel('com.jeerovan.uft/files');
      await files.invokeMethod<void>('shareQr', file.path);
      return;
    }
    final box = button.findRenderObject()! as RenderBox;
    await SharePlus.instance.share(
      ShareParams(
        title: 'Share pairing QR',
        sharePositionOrigin: box.localToGlobal(Offset.zero) & box.size,
        files: [XFile(file.path, mimeType: 'image/png')],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final png = widget.image;
    final run = widget.run;
    final expires = png == null ? null : widget.model.qrExpiresAt;
    final left = expires?.difference(widget.model.clock()).inMilliseconds ?? 0;
    final seconds = (left / 1000).ceil();
    return Column(
      children: [
        if (png != null && widget.model.openRoom != null)
          Text(
            !widget.model.internetReady
                ? 'Local network'
                : widget.model.internetOnly
                ? 'Internet'
                : 'Local network or internet',
            textAlign: TextAlign.center,
          ),
        if (expires != null)
          Text(
            seconds > 0
                ? 'Expires in ${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}'
                : 'Renewing QR…',
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 8,
          children: [
            if (png != null && seconds > 0)
              Builder(
                builder: (button) => TextButton.icon(
                  onPressed: run == null
                      ? null
                      : () {
                          if (mounted && identical(widget.model.qr, png)) {
                            run(() => _share(button, png));
                          }
                        },
                  icon: const Icon(Icons.share_outlined, size: 19),
                  label: const Text('Share QR'),
                ),
              ),
            TextButton.icon(
              onPressed: run == null ? null : () => run(widget.scanFile),
              icon: const Icon(Icons.image_search_rounded, size: 20),
              label: const Text(
                'Scan QR from file',
                textAlign: TextAlign.center,
              ),
            ),
          ],
        ),
      ],
    );
  }
}
