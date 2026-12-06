import 'package:flutter/material.dart';

import '../config/theme.dart';

/// Free-text field that offers matching [suggestions] while typing. The list is
/// only a typing aid: any other text is accepted as-is (FR-09 keeps these
/// values free text).
class SuggestField extends StatefulWidget {
  final TextEditingController controller;
  final List<String> suggestions;
  final String hintText;
  final int? maxLength;
  final ValueChanged<String>? onSelected;
  final ValueChanged<String>? onSubmitted;

  const SuggestField({
    super.key,
    required this.controller,
    required this.suggestions,
    required this.hintText,
    this.maxLength,
    this.onSelected,
    this.onSubmitted,
  });

  @override
  State<SuggestField> createState() => _SuggestFieldState();
}

class _SuggestFieldState extends State<SuggestField> {
  final _focusNode = FocusNode();

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  Iterable<String> _matches(TextEditingValue value) {
    final query = value.text.trim().toLowerCase();
    if (query.isEmpty) return const [];
    return widget.suggestions.where((s) {
      final option = s.toLowerCase();
      return option != query && option.contains(query);
    });
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) => RawAutocomplete<String>(
        textEditingController: widget.controller,
        focusNode: _focusNode,
        optionsBuilder: _matches,
        onSelected: widget.onSelected,
        fieldViewBuilder: (context, controller, focusNode, _) => TextField(
          controller: controller,
          focusNode: focusNode,
          maxLength: widget.maxLength,
          textCapitalization: TextCapitalization.sentences,
          decoration:
              ValerionTheme.neumorphicInput(hintText: widget.hintText),
          onSubmitted: widget.onSubmitted,
        ),
        optionsViewBuilder: (context, onSelected, options) => Align(
          alignment: Alignment.topLeft,
          child: Material(
            elevation: 4,
            color: ValerionTheme.white,
            borderRadius: BorderRadius.circular(16),
            clipBehavior: Clip.antiAlias,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                  maxHeight: 220, maxWidth: constraints.maxWidth),
              child: ListView(
                padding: EdgeInsets.zero,
                shrinkWrap: true,
                children: [
                  for (final option in options)
                    ListTile(
                      title: Text(option),
                      onTap: () => onSelected(option),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
