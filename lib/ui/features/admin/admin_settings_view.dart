import 'package:material_ui/material_ui.dart';

import '../../../app_const.dart';
import '../../../data/firestore/app_const_directory.dart';
import '../../core/alpha_theme.dart';
import '../../core/format.dart';
import '../../core/session_scope.dart';
import '../../core/widgets/sign_out_button.dart';
import '../leaves/leaves_view.dart';
import 'admin_departments.dart';
import 'admin_projects.dart';

enum _StudioTab { settings, leaves, departments, projects }

class AdminSettingsView extends StatefulWidget {
  const AdminSettingsView({super.key, required this.onSignOut});

  final VoidCallback onSignOut;

  @override
  State<AdminSettingsView> createState() => _AdminSettingsViewState();
}

class _AdminSettingsViewState extends State<AdminSettingsView> {
  _StudioTab _tab = _StudioTab.settings;
  late int _startHour;
  late int _startMinute;
  late int _endHour;
  late int _endMinute;
  late final TextEditingController _coverage;
  late final TextEditingController _password;
  late final TextEditingController _version;
  late List<String> _adminIds;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _startHour = AppConst.companyStartHour;
    _startMinute = AppConst.companyStartMinute;
    _endHour = AppConst.companyEndHour;
    _endMinute = AppConst.companyEndMinute;
    _coverage = TextEditingController(
      text: AppConst.allowedMeters.toStringAsFixed(0),
    );
    _password = TextEditingController(text: AppConst.adminPassword);
    _version = TextEditingController(text: AppConst.requiredVersion);
    _adminIds = [...AppConst.adminIds];
  }

  @override
  void dispose() {
    _coverage.dispose();
    _password.dispose();
    _version.dispose();
    super.dispose();
  }

  String _clock(int hour, int minute) {
    return formatHm(DateTime(2020, 1, 1, hour, minute));
  }

  Future<void> _pickStart() async {
    final picked = await _pickTime(_startHour, _startMinute);
    if (picked == null) return;
    setState(() {
      _startHour = picked.hour;
      _startMinute = picked.minute;
      _error = null;
    });
  }

  Future<void> _pickEnd() async {
    final picked = await _pickTime(_endHour, _endMinute);
    if (picked == null) return;
    setState(() {
      _endHour = picked.hour;
      _endMinute = picked.minute;
      _error = null;
    });
  }

  Future<TimeOfDay?> _pickTime(int hour, int minute) {
    return showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: hour, minute: minute),
    );
  }

  void _note(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: AlphaColors.ink,
        content: Text(message, style: AlphaType.body(14)),
      ),
    );
  }

  Future<bool> _persist(List<String> adminIds) async {
    final start = _startHour * 60 + _startMinute;
    final end = _endHour * 60 + _endMinute;
    if (end <= start) {
      setState(() => _error = 'End time must be after the start time.');
      return false;
    }
    final coverage = double.tryParse(_coverage.text.trim());
    if (coverage == null || coverage <= 0) {
      setState(() => _error = 'Enter the area coverage in meters.');
      return false;
    }
    final version = _version.text.trim();
    if (version.isNotEmpty && !RegExp(r'^\d+(\.\d+)+$').hasMatch(version)) {
      setState(() => _error = 'Enter the application version like 1.0.1.1.');
      return false;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await AppConstDirectory.save(
        startHour: _startHour,
        startMinute: _startMinute,
        endHour: _endHour,
        endMinute: _endMinute,
        adminPassword: _password.text,
        appVersion: version,
        adminIds: adminIds,
        areaCoverage: coverage,
      );
      if (!mounted) return false;
      SessionScope.of(context).studioSettingsSaved();
      return true;
    } on Object {
      if (mounted) setState(() => _error = 'Settings were not saved.');
      return false;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _save() async {
    final saved = await _persist(_adminIds);
    if (saved && mounted) _note('Studio settings saved.');
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 20, 24, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'STUDIO',
                style: AlphaType.mark(11, color: AlphaColors.mist, tracking: 2),
              ),
              Text('Studio', style: AlphaType.display(48)),
            ],
          ),
        ),
        SizedBox(
          height: 44,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
            children: [
              _StudioChip(
                label: 'Settings',
                selected: _tab == _StudioTab.settings,
                onTap: () => setState(() => _tab = _StudioTab.settings),
              ),
              const SizedBox(width: 8),
              _StudioChip(
                label: 'Leaves',
                selected: _tab == _StudioTab.leaves,
                onTap: () => setState(() => _tab = _StudioTab.leaves),
              ),
              const SizedBox(width: 8),
              _StudioChip(
                label: 'Department',
                selected: _tab == _StudioTab.departments,
                onTap: () => setState(() => _tab = _StudioTab.departments),
              ),
              const SizedBox(width: 8),
              _StudioChip(
                label: 'Projects',
                selected: _tab == _StudioTab.projects,
                onTap: () => setState(() => _tab = _StudioTab.projects),
              ),
            ],
          ),
        ),
        Expanded(
          child: _tab == _StudioTab.leaves
              ? const Padding(
                  padding: EdgeInsets.fromLTRB(20, 16, 20, 0),
                  child: LeavesView(embedded: true),
                )
              : _tab == _StudioTab.departments
              ? ListView(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 96),
                  children: const [AdminDepartments()],
                )
              : _tab == _StudioTab.projects
              ? ListView(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 96),
                  children: const [AdminProjects()],
                )
              : ListView(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 96),
                  children: [
                    _TimeRow(
                      label: 'Company start',
                      value: _clock(_startHour, _startMinute),
                      onTap: _pickStart,
                    ),
                    const SizedBox(height: 10),
                    _TimeRow(
                      label: 'Company end',
                      value: _clock(_endHour, _endMinute),
                      onTap: _pickEnd,
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _coverage,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      style: AlphaType.body(16),
                      decoration: const InputDecoration(
                        labelText: 'Area coverage (meters)',
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _password,
                      obscureText: true,
                      style: AlphaType.body(16),
                      decoration: const InputDecoration(
                        labelText: 'Admin password',
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _version,
                      keyboardType: TextInputType.text,
                      style: AlphaType.body(16),
                      decoration: const InputDecoration(
                        labelText: 'Application version',
                        hintText: '1.0.1.1',
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'This build is ${AppConst.installedVersion}.',
                      style: AlphaType.body(13, color: AlphaColors.mist),
                    ),
                    if (_error != null) ...[
                      const SizedBox(height: 12),
                      Text(
                        _error!,
                        style: AlphaType.body(13, color: AlphaColors.warning),
                      ),
                    ],
                    const SizedBox(height: 18),
                    SizedBox(
                      width: double.infinity,
                      child: Material(
                        color: AlphaColors.white,
                        borderRadius: BorderRadius.circular(16),
                        child: InkWell(
                          onTap: _saving ? null : _save,
                          borderRadius: BorderRadius.circular(16),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 16),
                            child: Text(
                              _saving ? 'SAVING' : 'SAVE',
                              textAlign: TextAlign.center,
                              style: AlphaType.mark(
                                12,
                                color: AlphaColors.black,
                                tracking: 1.4,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
        ),
        if (StudioSignOutButton.shown)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
            child: StudioSignOutButton(onSignOut: widget.onSignOut),
          ),
      ],
    );
  }
}

class _StudioChip extends StatelessWidget {
  const _StudioChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: AlphaMotion.press,
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        decoration: BoxDecoration(
          color: selected ? AlphaColors.white : Colors.transparent,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected ? AlphaColors.white : AlphaColors.line,
          ),
        ),
        child: Text(
          label,
          style: AlphaType.body(
            13,
            color: selected ? AlphaColors.black : AlphaColors.white,
            weight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}

class _TimeRow extends StatelessWidget {
  const _TimeRow({
    required this.label,
    required this.value,
    required this.onTap,
  });

  final String label;
  final String value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AlphaColors.panel,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(
            children: [
              Expanded(child: Text(label, style: AlphaType.body(15))),
              Text(value, style: AlphaType.body(15, weight: FontWeight.w700)),
            ],
          ),
        ),
      ),
    );
  }
}
