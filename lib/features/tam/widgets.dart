import 'package:material_ui/material_ui.dart';

import 'tam_api.dart';

class PageBody extends StatelessWidget {
  const PageBody({super.key, required this.children, this.width = 660});
  final List<Widget> children;
  final double width;

  @override
  Widget build(BuildContext context) => SafeArea(
    child: Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: width),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          children: children,
        ),
      ),
    ),
  );
}

class FeedbackText extends StatelessWidget {
  const FeedbackText(this.text, {super.key, this.error = true});
  final String text;
  final bool error;
  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Semantics(
        liveRegion: true,
        child: Text(text, style: TextStyle(color: error ? c.error : c.primary)),
      ),
    );
  }
}

class ResultList<T> extends StatelessWidget {
  const ResultList({
    super.key,
    required this.future,
    required this.retry,
    required this.empty,
    required this.item,
  });
  final Future<List<T>> future;
  final VoidCallback retry;
  final String empty;
  final Widget Function(T) item;
  @override
  Widget build(BuildContext context) => FutureBuilder<List<T>>(
    future: future,
    builder: (context, result) {
      if (result.connectionState != ConnectionState.done) {
        return const Padding(
          padding: EdgeInsets.all(52),
          child: Center(child: CircularProgressIndicator()),
        );
      }
      if (result.hasError || result.data!.isEmpty) {
        final error = result.error;
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 48, horizontal: 16),
          child: Column(
            children: [
              Icon(
                error == null
                    ? Icons.luggage_outlined
                    : Icons.cloud_off_outlined,
                size: 48,
                color: Theme.of(context).colorScheme.primary,
              ),
              const SizedBox(height: 16),
              Text(
                error is TamException
                    ? error.message
                    : error != null
                    ? 'Không thể tải dữ liệu.'
                    : empty,
                textAlign: TextAlign.center,
              ),
              if (error != null)
                TextButton(onPressed: retry, child: const Text('Thử lại')),
            ],
          ),
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: result.data!.map(item).toList(),
      );
    },
  );
}

Future<bool> confirm(
  BuildContext context,
  String title,
  String message,
  String action, {
  bool destructive = false,
}) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: Text(message),
      scrollable: true,
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Quay lại'),
        ),
        FilledButton(
          style: destructive
              ? FilledButton.styleFrom(
                  backgroundColor: Theme.of(context).colorScheme.error,
                  foregroundColor: Theme.of(context).colorScheme.onError,
                )
              : null,
          onPressed: () => Navigator.pop(context, true),
          child: Text(action),
        ),
      ],
    ),
  );
  return confirmed ?? false;
}

/// Phong cảnh dự phòng cho các tour chưa có ảnh bìa.
class Landscape extends StatelessWidget {
  const Landscape({super.key, this.url, this.variant = 0, this.height = 146});
  final String? url;
  final int variant;
  final double height;
  @override
  Widget build(BuildContext context) {
    final art = CustomPaint(painter: _LandscapePainter(variant % 3));
    final image = url == null ? null : Uri.tryParse(url!);
    return SizedBox(
      height: height,
      width: double.infinity,
      child: image != null && image.scheme == 'https' && image.hasAuthority
          ? Image.network(
              image.toString(),
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => art,
            )
          : art,
    );
  }
}

class _LandscapePainter extends CustomPainter {
  const _LandscapePainter(this.variant);
  final int variant;

  @override
  void paint(Canvas canvas, Size size) {
    const palettes = [
      [0xffa3d8e6, 0xffffe3b1, 0xff88bbc8, 0xff4a93ae, 0xff195876, 0xff103b5a],
      [0xffb6decf, 0xffffe5b0, 0xff8fbdaf, 0xff509389, 0xff206368, 0xff123f4c],
      [0xffffccab, 0xffffe7b5, 0xffe8a487, 0xffbf7e75, 0xff765677, 0xff413956],
    ];
    final colors = palettes[variant].map(Color.new).toList();
    final brush = Paint();
    final w = size.width, h = size.height;
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: colors.take(2).toList(),
        ).createShader(Offset.zero & size),
    );
    canvas.drawCircle(
      Offset(w * .71, h * .34),
      h * .19,
      brush..color = const Color(0xfffff3ca),
    );
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.scale(w / 400, h / 150);
    void hill(Path path, int color) {
      canvas.drawPath(
        path
          ..lineTo(400, 150)
          ..lineTo(0, 150)
          ..close(),
        brush..color = colors[color],
      );
    }

    hill(
      Path()
        ..moveTo(0, 55)
        ..lineTo(65, 23)
        ..lineTo(123, 64)
        ..lineTo(178, 39)
        ..lineTo(242, 80)
        ..lineTo(317, 46)
        ..lineTo(360, 61)
        ..lineTo(400, 34),
      2,
    );
    hill(
      Path()
        ..moveTo(0, 53)
        ..cubicTo(84, 35, 154, 108, 211, 85)
        ..cubicTo(255, 68, 285, 104, 400, 44),
      3,
    );
    canvas.drawRect(
      const Rect.fromLTWH(0, 98, 400, 52),
      brush..color = colors[0],
    );
    for (var i = 0; i < 8; i++) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(261 + (i % 3) * 8.0, 101 + i * 5.0, 47 - i * 3.0, 1.5),
          const Radius.circular(1),
        ),
        brush..color = colors[1],
      );
    }
    hill(
      Path()
        ..moveTo(0, 67)
        ..quadraticBezierTo(68, 60, 187, 110)
        ..quadraticBezierTo(49, 116, 0, 138)
        ..lineTo(400, 150),
      4,
    );
    hill(
      Path()
        ..moveTo(0, 114)
        ..lineTo(75, 119)
        ..lineTo(190, 150)
        ..quadraticBezierTo(339, 135, 400, 80),
      5,
    );
    for (final (x, y, height) in [
      (16.0, 120.0, 48.0),
      (38.0, 122.0, 64.0),
      (60.0, 124.0, 40.0),
      (85.0, 128.0, 26.0),
      (374.0, 117.0, 40.0),
      (395.0, 103.0, 54.0),
    ]) {
      for (var i = 0; i < 3; i++) {
        final top = y - height + i * height * .21;
        final r = height * (.13 + .03 * i);
        canvas.drawPath(
          Path()
            ..moveTo(x, top)
            ..lineTo(x + r, top + height * .55)
            ..lineTo(x - r, top + height * .55)
            ..close(),
          brush..color = colors[5],
        );
      }
    }
    for (final (x, y) in [(199.0, 24.0), (221.0, 18.0), (232.0, 32.0)]) {
      canvas.drawPath(
        Path()
          ..moveTo(x - 8, y - 2)
          ..quadraticBezierTo(x - 3, y - 3, x, y + 2)
          ..quadraticBezierTo(x + 2, y - 3, x + 8, y - 4)
          ..quadraticBezierTo(x + 2, y, x, y + 5)
          ..close(),
        brush..color = colors[5],
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_LandscapePainter oldDelegate) =>
      oldDelegate.variant != variant;
}
