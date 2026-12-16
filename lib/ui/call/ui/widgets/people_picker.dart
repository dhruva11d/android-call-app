import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../localization/language/languages.dart';
import '../../../connections/cubit/connections_cubit.dart';

/// Lets the person tick at least [atLeast] of their connections who are not in [already]. Null if they give up.
Future<List<String>?> pickPeople(
  BuildContext context, {
  required String title,
  required String action,
  Set<String> already = const {},
  int atLeast = 1,
}) {
  final people = [
    for (final p in context.read<ConnectionsCubit>().state.people)
      if (!already.contains(p.id)) p
  ];
  final picked = <String>{};
  return showDialog<List<String>>(
    context: context,
    builder: (dialog) => StatefulBuilder(
      builder: (dialog, setState) {
        final languages = Languages.of(dialog);
        return AlertDialog(
          title: Text(title),
          content: SizedBox(
            width: double.maxFinite,
            child: ListView(
              shrinkWrap: true,
              children: [
                if (people.isEmpty) Text(languages.everybodyHere),
                for (final person in people)
                  CheckboxListTile(
                    title: Text(person.displayName),
                    value: picked.contains(person.id),
                    onChanged: (on) => setState(() => on == true ? picked.add(person.id) : picked.remove(person.id)),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialog), child: Text(languages.cancel)),
            FilledButton(
              onPressed: picked.length < atLeast ? null : () => Navigator.pop(dialog, picked.toList()),
              child: Text(action),
            ),
          ],
        );
      },
    ),
  );
}
