import 'package:adr_core/adr_core.dart';
import 'package:material_ui/material_ui.dart';

import 'settings_form.dart';

/// "Incident detection": the N-in-M, building and campus rules, the
/// debounce, the recovery wait, and whether detection runs at all.
class DetectionSection extends SettingsFormSection {
  /// Creates the section.
  const DetectionSection({super.key, required super.config});

  @override
  State<DetectionSection> createState() => _DetectionSectionState();
}

class _DetectionSectionState
    extends SettingsFormState<DetectionSection, DetectionSettings> {
  bool _enabled = true;

  static const _fields = <(String, String, String?)>[
    ('minNewOffline', 'Devices going offline (N)', 'devices'),
    ('newOfflineWindowMinutes', 'Within (M)', 'minutes'),
    ('buildingOfflinePercent', 'Share of a building offline', 'percent'),
    ('buildingMinDevices', 'Smallest building counted', 'devices'),
    ('minBuildings', 'Buildings with offline devices', 'buildings'),
    ('confirmPolls', 'Polls in a row before suggesting', 'polls'),
    ('recoveryQuietMinutes', 'Quiet time before suggesting close', 'minutes'),
  ];

  @override
  String get title => 'Incident detection';

  @override
  DetectionSettings get defaults => const DetectionSettings();

  @override
  DetectionSettings savedFrom(AppConfig config) => config.settings.detection;

  @override
  void load(DetectionSettings value) {
    _enabled = value.enabled;
    fields
      ..set('detection.minNewOffline', '${value.minNewOffline}')
      ..set(
        'detection.newOfflineWindowMinutes',
        '${value.newOfflineWindowMinutes}',
      )
      ..set(
        'detection.buildingOfflinePercent',
        formatNumber(value.buildingOfflinePercent),
      )
      ..set('detection.buildingMinDevices', '${value.buildingMinDevices}')
      ..set('detection.minBuildings', '${value.minBuildings}')
      ..set('detection.confirmPolls', '${value.confirmPolls}')
      ..set('detection.recoveryQuietMinutes', '${value.recoveryQuietMinutes}');
  }

  @override
  DraftResult<DetectionSettings> read() {
    final r = FieldReader(fields);
    return r.result(
      DetectionSettings(
        enabled: _enabled,
        minNewOffline: r.whole('detection.minNewOffline'),
        newOfflineWindowMinutes: r.whole('detection.newOfflineWindowMinutes'),
        buildingOfflinePercent: r.decimal('detection.buildingOfflinePercent'),
        buildingMinDevices: r.whole('detection.buildingMinDevices'),
        minBuildings: r.whole('detection.minBuildings'),
        confirmPolls: r.whole('detection.confirmPolls'),
        recoveryQuietMinutes: r.whole('detection.recoveryQuietMinutes'),
      ),
    );
  }

  @override
  List<ValidationIssue> check(DetectionSettings value) => [
    for (final i in value.validate()) i.under('detection'),
  ];

  @override
  AppConfig apply(AppConfig config, DetectionSettings value) =>
      config.copyWith(settings: config.settings.copyWith(detection: value));

  /// The rules in words, from the draft when it reads, else the saved
  /// values.
  List<String> _rules(DetectionSettings d) => [
    '${d.minNewOffline} or more working devices go offline within '
        '${d.newOfflineWindowMinutes} minutes.',
    '${formatNumber(d.buildingOfflinePercent)}% or more of a building\'s '
        'devices are offline, in a building with at least '
        '${d.buildingMinDevices} devices.',
    '${d.minBuildings} or more buildings have offline devices.',
  ];

  @override
  List<Widget> buildFields(BuildContext context, Map<String, String> errors) {
    final d = read().value ?? loaded;
    final textTheme = Theme.of(context).textTheme;
    return [
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Detect incidents automatically'),
        subtitle: const Text(
          'The app suggests an incident; you confirm it. You can always '
          'declare one yourself.',
        ),
        value: _enabled,
        onChanged: (v) => setState(() => _enabled = v),
      ),
      const SizedBox(height: 8),
      if (_enabled) ...[
        Text(
          'The app suggests an incident when one of these holds for '
          '${d.confirmPolls} polls in a row:',
          style: textTheme.bodyMedium,
        ),
        const SizedBox(height: 4),
        for (final (i, rule) in _rules(d).indexed)
          Padding(
            padding: const EdgeInsets.only(left: 8, bottom: 4),
            child: Text('${i + 1}. $rule'),
          ),
        Text(
          'It suggests closing a recovering incident after '
          '${d.recoveryQuietMinutes} quiet minutes.',
        ),
      ] else
        const Text(
          'Automatic detection is off. Declare incidents from the Incident '
          'screen or the tray menu.',
        ),
      const SizedBox(height: 16),
      FieldWrap(
        children: [
          for (final (key, label, unit) in _fields)
            SettingsTextField(
              label: label,
              controller: fields.controller('detection.$key'),
              focusNode: fields.focusNode('detection.$key'),
              suffix: unit,
              error: errors['detection.$key'],
            ),
        ],
      ),
    ];
  }
}
