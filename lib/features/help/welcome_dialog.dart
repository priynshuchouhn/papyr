import 'package:flutter/material.dart';

import '../../app/theme/tokens.dart';

enum WelcomeChoice { newNotebook, import, explore }

class _Step {
  const _Step(this.icon, this.title, this.text, this.points);
  final IconData icon;
  final String title;
  final String text;
  final List<String> points;
}

const _steps = [
  _Step(
    Icons.auto_stories_outlined,
    'Welcome to Papyr',
    'A notebook for handwriting, typed notes and PDFs. Everything stays on this device — no account, nothing uploaded.',
    ['Notebooks for writing by hand', 'Notes for typing', 'PDFs to read and mark up'],
  ),
  _Step(
    Icons.draw_outlined,
    'Write the way you think',
    'Pen, pencil and highlighter follow your stylus pressure. Pick tools from the floating bar or by their letter.',
    [
      'Hold the pen still to snap a line or shape',
      'U shows a ruler to draw along',
      'Lasso (L) to move, recolour or copy',
    ],
  ),
  _Step(
    Icons.mic_none,
    'Bring everything in',
    'Import PDFs, pictures and Markdown files, or record a lecture while you write.',
    [
      'Ink written while recording plays back from that moment',
      'Pictures become pages; Markdown becomes notes',
      'Move pages between notebooks',
    ],
  ),
  _Step(
    Icons.search,
    'Find it, keep it',
    'Search reads titles, typed text, PDF text and your handwriting. Your work saves as you go.',
    [
      'Version History brings back earlier versions',
      'Export PDF or pictures, or print',
      'Back up the whole library to one file',
    ],
  ),
];

/// A short tour shown on first launch (and from Help › Welcome to Papyr).
Future<WelcomeChoice?> showWelcome(BuildContext context) =>
    showDialog<WelcomeChoice>(context: context, builder: (_) => const _WelcomeDialog());

class _WelcomeDialog extends StatefulWidget {
  const _WelcomeDialog();

  @override
  State<_WelcomeDialog> createState() => _WelcomeDialogState();
}

class _WelcomeDialogState extends State<_WelcomeDialog> {
  int _step = 0;

  bool get _last => _step == _steps.length - 1;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final step = _steps[_step];
    return Dialog(
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: 520,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              height: 150,
              color: c.accentSoft,
              alignment: Alignment.center,
              child: AnimatedSwitcher(
                duration: Motion.normal,
                child: Icon(step.icon, key: ValueKey(_step), size: 64, color: c.accent),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(32, 24, 32, 8),
              child: AnimatedSwitcher(
                duration: Motion.normal,
                child: Column(
                  key: ValueKey(_step),
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(step.title, style: context.text.headlineSmall),
                    const SizedBox(height: Insets.sm),
                    Text(step.text, style: context.text.bodyMedium?.copyWith(height: 1.45)),
                    const SizedBox(height: Insets.md),
                    for (final point in step.points)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Row(
                          children: [
                            Icon(Icons.check_circle_outline, size: 16, color: c.accent),
                            const SizedBox(width: 8),
                            Expanded(child: Text(point, style: context.text.bodyMedium)),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(32, 4, 24, 20),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (var i = 0; i < _steps.length; i++)
                          AnimatedContainer(
                            duration: Motion.fast,
                            width: i == _step ? 18 : 7,
                            height: 7,
                            margin: const EdgeInsets.only(right: 5),
                            decoration: BoxDecoration(
                              color: i == _step ? c.accent : c.borderStrong,
                              borderRadius: BorderRadius.circular(4),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: Insets.md),
                  Expanded(
                    child: OverflowBar(
                      alignment: MainAxisAlignment.end,
                      overflowAlignment: OverflowBarAlignment.end,
                      spacing: Insets.sm,
                      overflowSpacing: Insets.sm,
                      children: _last
                          ? [
                              TextButton(
                                onPressed: () => Navigator.of(context).pop(WelcomeChoice.explore),
                                child: const Text('Start Exploring'),
                              ),
                              OutlinedButton(
                                onPressed: () => Navigator.of(context).pop(WelcomeChoice.import),
                                child: const Text('Import…'),
                              ),
                              FilledButton(
                                onPressed: () => Navigator.of(context).pop(WelcomeChoice.newNotebook),
                                child: const Text('New Notebook'),
                              ),
                            ]
                          : [
                              TextButton(
                                onPressed: () => Navigator.of(context).pop(WelcomeChoice.explore),
                                child: const Text('Skip'),
                              ),
                              if (_step > 0)
                                OutlinedButton(onPressed: () => setState(() => _step--), child: const Text('Back')),
                              FilledButton(onPressed: () => setState(() => _step++), child: const Text('Next')),
                            ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
