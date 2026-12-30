import 'dart:async';
import 'dart:math' show pi;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'ivory_palette.dart';
import 'transfer_model.dart';

class QrInvitation extends StatefulWidget {
  const QrInvitation({
    super.key,
    required this.model,
    required this.side,
    required this.onJoin,
    this.unavailable,
  });

  final TransferModel model;
  final double side;
  final Future<String?> Function(String)? onJoin;
  final Widget? unavailable;

  @override
  State<QrInvitation> createState() => _QrInvitationState();
}

class _QrInvitationState extends State<QrInvitation> {
  // Keep a draft across network changes, but never leave a hidden field focused.
  final _draft = TextEditingController();
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    _updateTicker();
  }

  @override
  void didUpdateWidget(QrInvitation oldWidget) {
    super.didUpdateWidget(oldWidget);
    _updateTicker();
  }

  void _updateTicker() {
    if (widget.model.qr == null) {
      _ticker?.cancel();
      _ticker = null;
    } else {
      _ticker ??= Timer.periodic(
        const Duration(seconds: 1),
        (_) => setState(() {}),
      );
    }
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _draft.dispose();
    super.dispose();
  }

  Future<void> _copyCode(String code) async {
    if (widget.model.joiningCode != code) return;
    var message = 'Joining code copied';
    try {
      await Clipboard.setData(ClipboardData(text: code));
    } on Exception {
      message = 'Couldn’t copy the joining code. Try again.';
    }
    if (!mounted || widget.model.joiningCode != code) return;
    ScaffoldMessenger.of(context)
      ..removeCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(message), duration: const Duration(seconds: 2)),
      );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.unavailable case final message?) return message;
    final model = widget.model;
    final colors = Theme.of(context).colorScheme;
    final expires = model.qrExpiresAt;
    final left = expires?.difference(model.clock()).inMilliseconds ?? 0;
    final seconds = (left / 1000).ceil();
    final png = expires != null && seconds <= 0 ? null : model.qr;
    final code = png == null ? null : model.joiningCode;
    return Column(
      children: [
        if (png != null)
          Text(
            !model.internetReady
                ? 'Local network'
                : model.internetOnly
                ? 'Internet'
                : 'Local network or internet',
            textAlign: TextAlign.center,
          ),
        if (expires != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(
              seconds > 0
                  ? 'Expires in ${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}'
                  : 'Renewing QR…',
              style: TextStyle(
                color: colors.onSurfaceVariant,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        Container(
          width: widget.side,
          height: widget.side,
          padding: const EdgeInsets.all(7),
          decoration: BoxDecoration(
            color: const Color(Ivory.paper),
            borderRadius: BorderRadius.circular(28),
          ),
          clipBehavior: Clip.antiAlias,
          foregroundDecoration: colors.brightness == Brightness.light
              ? const _Viewfinder()
              : null,
          child: png == null
              ? Center(
                  child: MediaQuery.disableAnimationsOf(context)
                      ? const Text(
                          'Preparing QR code…',
                          style: TextStyle(color: Color(Ivory.ink)),
                        )
                      : const CircularProgressIndicator(
                          semanticsLabel: 'Preparing QR code',
                          color: Color(Ivory.ink),
                        ),
                )
              : Image.memory(
                  png,
                  filterQuality: FilterQuality.none,
                  fit: BoxFit.contain,
                  semanticLabel: 'One-time invitation QR code',
                ),
        ),
        if (code != null) ...[
          Semantics(
            button: true,
            label: 'Copy joining code',
            child: InkWell(
              // Discard a press that started on a previous invitation.
              key: ObjectKey(code),
              borderRadius: BorderRadius.circular(12),
              onTap: () => _copyCode(code),
              child: Padding(
                padding: const EdgeInsets.only(top: 14, bottom: 18),
                child: Text(
                  code,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 26,
                    fontWeight: FontWeight.w600,
                    height: 1.25,
                  ),
                ),
              ),
            ),
          ),
          JoinCodeInput(controller: _draft, onJoin: widget.onJoin),
        ],
      ],
    );
  }
}

class JoinCodeInput extends StatefulWidget {
  const JoinCodeInput({
    super.key,
    required this.controller,
    required this.onJoin,
  });

  final TextEditingController controller;
  final Future<String?> Function(String)? onJoin;

  @override
  State<JoinCodeInput> createState() => _JoinCodeInputState();
}

class _JoinCodeInputState extends State<JoinCodeInput> {
  String? _error;
  bool _joining = false;
  final _focus = FocusNode();

  @override
  void didUpdateWidget(JoinCodeInput oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_focus.hasFocus || oldWidget.onJoin == widget.onJoin) return;
    // A keyboard, rotation or renewed QR can move the entire input row.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_focus.hasFocus) return;
      Scrollable.ensureVisible(
        context,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      );
    });
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!mounted || _joining) return;
    final join = widget.onJoin;
    if (join == null) return;
    setState(() {
      _joining = true;
      _error = null;
    });
    String? error;
    try {
      error = await join(widget.controller.text);
    } finally {
      if (mounted) {
        setState(() {
          _joining = false;
          _error = error;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: 520),
    child: Column(
      children: [
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: widget.controller,
                focusNode: _focus,
                enabled: widget.onJoin != null,
                readOnly: _joining,
                autocorrect: false,
                enableSuggestions: false,
                enableIMEPersonalizedLearning: false,
                textInputAction: TextInputAction.done,
                onChanged: (_) {
                  if (_error != null) setState(() => _error = null);
                },
                onSubmitted: (_) => _submit(),
                decoration: const InputDecoration(
                  hintText: 'Other device’s six words',
                  hintMaxLines: 2,
                ),
              ),
            ),
            const SizedBox(width: 10),
            FilledButton(
              onPressed: widget.onJoin == null || _joining ? null : _submit,
              child: const Text('Join'),
            ),
          ],
        ),
        if (_error case final error?) ...[
          const SizedBox(height: 6),
          Semantics(
            liveRegion: true,
            child: Text(
              error,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
              textAlign: TextAlign.center,
            ),
          ),
        ],
      ],
    ),
  );
}

class _Viewfinder extends Decoration {
  const _Viewfinder();

  @override
  BoxPainter createBoxPainter([VoidCallback? onChanged]) => _CornerPainter();
}

class _CornerPainter extends BoxPainter {
  @override
  void paint(Canvas canvas, Offset offset, ImageConfiguration configuration) {
    final side = configuration.size!.shortestSide;
    if (side < 100) return;
    final paint = Paint()
      ..color = const Color(Ivory.ink)
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 3;
    final corner = Path()
      ..moveTo(2, 40)
      ..lineTo(2, 28)
      ..arcToPoint(const Offset(28, 2), radius: const Radius.circular(26))
      ..lineTo(40, 2);
    canvas.save();
    canvas.translate(offset.dx, offset.dy);
    for (var i = 0; i < 4; i++) {
      canvas.drawPath(corner, paint);
      canvas.translate(side, 0);
      canvas.rotate(pi / 2);
    }
    canvas.restore();
  }
}
