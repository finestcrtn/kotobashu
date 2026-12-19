import 'package:flutter/material.dart';

/// Scrollable chat content with a permanently visible bottom control area.
///
/// The content receives at least the viewport height. Short conversations can
/// distribute their children across that height; long replies/explanations
/// grow the scroll extent without ever pushing [bottom] off screen.
class FixedBottomChatLayout extends StatelessWidget {
  const FixedBottomChatLayout({
    super.key,
    required this.content,
    required this.bottom,
    this.scrollKey,
  });

  final Widget content;
  final Widget bottom;
  final Key? scrollKey;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) => Column(
        children: [
          Expanded(
            child: SingleChildScrollView(
              key: scrollKey,
              // Clamping (no bouncing/overscroll) so the page can never be
              // dragged past the top into a blank strip above the user bubble.
              physics: const ClampingScrollPhysics(),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: constraints.maxHeight),
                child: content,
              ),
            ),
          ),
          bottom,
        ],
      ),
    );
  }
}
