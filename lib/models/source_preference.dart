/// Kinds of Mihon/Tachiyomi `ConfigurableSource` preferences exposed by the
/// Suwayomi GraphQL `source.preferences` field.
enum SourcePreferenceType {
  checkBox,
  switchToggle,
  list,
  multiSelect,
  editText,
  unknown,
}

/// One per-extension setting (mirror/domain, image quality, etc.).
///
/// [position] is the index inside the source's full preference list: the
/// Suwayomi `updateSourcePreference` mutation identifies preferences by it.
class SourcePreference {
  const SourcePreference({
    required this.position,
    required this.type,
    required this.key,
    required this.title,
    this.summary = '',
    this.visible = true,
    this.enabled = true,
    this.boolValue = false,
    this.stringValue = '',
    this.selectedValues = const {},
    this.entries = const [],
    this.entryValues = const [],
    this.dialogTitle = '',
    this.dialogMessage = '',
  });

  final int position;
  final SourcePreferenceType type;
  final String key;
  final String title;
  final String summary;
  final bool visible;
  final bool enabled;

  /// Current value for [SourcePreferenceType.checkBox] / [switchToggle].
  final bool boolValue;

  /// Current value for [SourcePreferenceType.list] / [editText].
  final String stringValue;

  /// Current values for [SourcePreferenceType.multiSelect].
  final Set<String> selectedValues;

  /// Human-readable labels, parallel to [entryValues].
  final List<String> entries;
  final List<String> entryValues;

  final String dialogTitle;
  final String dialogMessage;

  bool get isSupported => type != SourcePreferenceType.unknown;

  /// Label of the currently selected list entry (falls back to the raw value).
  String get selectedEntryLabel {
    final idx = entryValues.indexOf(stringValue);
    if (idx >= 0 && idx < entries.length) return entries[idx];
    return stringValue;
  }

  /// GraphQL fragment selecting every supported preference type. Type-specific
  /// fields are aliased because `currentValue` / `default` differ in type
  /// between preference kinds (GraphQL forbids conflicting response shapes).
  static const String graphqlSelection = '''
    __typename
    ... on CheckBoxPreference {
      key title summary visible enabled
      checkBoxValue: currentValue
      checkBoxDefault: default
    }
    ... on SwitchPreference {
      key title summary visible enabled
      switchValue: currentValue
      switchDefault: default
    }
    ... on ListPreference {
      key title summary visible enabled
      listValue: currentValue
      listDefault: default
      entries entryValues
    }
    ... on MultiSelectListPreference {
      key title summary visible enabled
      multiValue: currentValue
      multiDefault: default
      entries entryValues dialogTitle dialogMessage
    }
    ... on EditTextPreference {
      key title summary visible enabled
      editTextValue: currentValue
      editTextDefault: default
      text dialogTitle dialogMessage
    }
  ''';

  /// Parses the raw `source.preferences` list, keeping each item's index.
  static List<SourcePreference> parseList(dynamic raw) {
    if (raw is! List) return const [];
    final result = <SourcePreference>[];
    for (var i = 0; i < raw.length; i++) {
      final item = raw[i];
      if (item is! Map) {
        result.add(
          SourcePreference(
            position: i,
            type: SourcePreferenceType.unknown,
            key: '',
            title: '',
          ),
        );
        continue;
      }
      result.add(_parseOne(i, item));
    }
    return result;
  }

  static SourcePreference _parseOne(int position, Map item) {
    String str(Object? v) => v?.toString() ?? '';
    List<String> strList(Object? v) =>
        v is List ? v.map((e) => e.toString()).toList() : const [];
    bool boolOf(Object? v, Object? fallback) {
      if (v is bool) return v;
      if (fallback is bool) return fallback;
      return false;
    }

    final typename = str(item['__typename']);
    final type = switch (typename) {
      'CheckBoxPreference' => SourcePreferenceType.checkBox,
      'SwitchPreference' => SourcePreferenceType.switchToggle,
      'ListPreference' => SourcePreferenceType.list,
      'MultiSelectListPreference' => SourcePreferenceType.multiSelect,
      'EditTextPreference' => SourcePreferenceType.editText,
      _ => SourcePreferenceType.unknown,
    };

    final bool boolValue;
    var stringValue = '';
    var selected = <String>{};
    switch (type) {
      case SourcePreferenceType.checkBox:
        boolValue = boolOf(item['checkBoxValue'], item['checkBoxDefault']);
      case SourcePreferenceType.switchToggle:
        boolValue = boolOf(item['switchValue'], item['switchDefault']);
      case SourcePreferenceType.list:
        boolValue = false;
        stringValue = str(item['listValue'] ?? item['listDefault']);
      case SourcePreferenceType.multiSelect:
        boolValue = false;
        selected = strList(item['multiValue'] ?? item['multiDefault']).toSet();
      case SourcePreferenceType.editText:
        boolValue = false;
        stringValue = str(
          item['editTextValue'] ?? item['text'] ?? item['editTextDefault'],
        );
      case SourcePreferenceType.unknown:
        boolValue = false;
    }

    return SourcePreference(
      position: position,
      type: type,
      key: str(item['key']),
      title: str(item['title']).isNotEmpty
          ? str(item['title'])
          : str(item['key']),
      summary: str(item['summary']),
      visible: item['visible'] != false,
      enabled: item['enabled'] != false,
      boolValue: boolValue,
      stringValue: stringValue,
      selectedValues: selected,
      entries: strList(item['entries']),
      entryValues: strList(item['entryValues']),
      dialogTitle: str(item['dialogTitle']),
      dialogMessage: str(item['dialogMessage']),
    );
  }

  /// Builds the `change` input for `updateSourcePreference`.
  /// [value] is a `bool`, `String` or `Iterable<String>` depending on [type].
  Map<String, Object> changeFor(Object value) {
    switch (type) {
      case SourcePreferenceType.checkBox:
        return {'position': position, 'checkBoxState': value as bool};
      case SourcePreferenceType.switchToggle:
        return {'position': position, 'switchState': value as bool};
      case SourcePreferenceType.list:
        return {'position': position, 'listState': value as String};
      case SourcePreferenceType.multiSelect:
        return {
          'position': position,
          'multiSelectState': (value as Iterable<String>).toList(),
        };
      case SourcePreferenceType.editText:
        return {'position': position, 'editTextState': value as String};
      case SourcePreferenceType.unknown:
        throw UnsupportedError('Tipe preferensi tidak didukung');
    }
  }
}
