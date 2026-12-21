import 'package:flutter/material.dart';

enum MuteDurationChoice { eightHours, oneWeek, always }

/// Mute dialog styled like [showConfirmDialog]: plain AlertDialog, same buttons.
Future<MuteDurationChoice?> showMuteChatDialog(BuildContext context) {
  return showDialog<MuteDurationChoice>(
    context: context,
    builder: (dialogContext) => const _MuteChatDialog(),
  );
}

class _MuteChatDialog extends StatefulWidget {
  const _MuteChatDialog();

  @override
  State<_MuteChatDialog> createState() => _MuteChatDialogState();
}

class _MuteChatDialogState extends State<_MuteChatDialog> {
  MuteDurationChoice _selected = MuteDurationChoice.always;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Mute message notifications'),
      content: RadioGroup<MuteDurationChoice>(
        groupValue: _selected,
        onChanged: (value) {
          if (value != null) setState(() => _selected = value);
        },
        child: const Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              "They won't see that you muted this chat. You'll still get calls from them.",
            ),
            SizedBox(height: 8),
            RadioListTile<MuteDurationChoice>(
              value: MuteDurationChoice.eightHours,
              title: Text('8 hours'),
              contentPadding: EdgeInsets.zero,
              dense: true,
            ),
            RadioListTile<MuteDurationChoice>(
              value: MuteDurationChoice.oneWeek,
              title: Text('1 week'),
              contentPadding: EdgeInsets.zero,
              dense: true,
            ),
            RadioListTile<MuteDurationChoice>(
              value: MuteDurationChoice.always,
              title: Text('Always'),
              contentPadding: EdgeInsets.zero,
              dense: true,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, _selected),
          child: const Text('OK'),
        ),
      ],
    );
  }
}
