import 'package:material_ui/material_ui.dart';

import '../../../app_const.dart';
import '../../../data/firestore/app_const_directory.dart';
import '../../../data/firestore/office_directory.dart';
import '../../core/alpha_theme.dart';

class AdminDepartments extends StatefulWidget {
  const AdminDepartments({super.key});

  @override
  State<AdminDepartments> createState() => _AdminDepartmentsState();
}

class _AdminDepartmentsState extends State<AdminDepartments> {
  final _name = TextEditingController();
  List<OfficePerson> _people = const [];
  late List<StudioDepartment> _departments;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _departments = [...AppConst.departments];
    _loadPeople();
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _loadPeople() async {
    final people = await OfficeDirectory.people();
    if (!mounted || people == null) return;
    setState(() => _people = people);
  }

  String _leadName(String leadId) {
    if (leadId.isEmpty) return 'No one';
    for (final person in _people) {
      if (person.employeeId == leadId) return person.name;
    }
    return leadId;
  }

  Future<void> _store(List<StudioDepartment> next) async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await AppConstDirectory.saveDepartments(next);
      if (!mounted) return;
      setState(() => _departments = [...AppConst.departments]);
    } on Object {
      if (mounted) setState(() => _error = 'Departments were not saved.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _add() async {
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Enter a department name.');
      return;
    }
    final taken = _departments.any(
      (item) => item.name.toLowerCase() == name.toLowerCase(),
    );
    if (taken) {
      setState(() => _error = 'That department is already there.');
      return;
    }
    _name.clear();
    await _store([..._departments, StudioDepartment(name: name)]);
  }

  Future<void> _pickLead(int index) async {
    final current = _departments[index];
    final leadId = await showDialog<String>(
      context: context,
      builder: (context) => _LeadDialog(
        department: current.name,
        people: _people,
        selectedId: current.leadId,
      ),
    );
    if (leadId == null || !mounted) return;
    final next = [
      for (var i = 0; i < _departments.length; i++)
        if (i == index)
          StudioDepartment(name: current.name, leadId: leadId)
        else
          _departments[i],
    ];
    await _store(next);
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'DEPARTMENTS',
          style: AlphaType.mark(11, color: AlphaColors.mist, tracking: 1.6),
        ),
        const SizedBox(height: 6),
        Text(
          'Tag the person who takes care of each department.',
          style: AlphaType.body(13, color: AlphaColors.mute),
        ),
        const SizedBox(height: 12),
        for (var index = 0; index < _departments.length; index++)
          _DepartmentRow(
            name: _departments[index].name,
            lead: _leadName(_departments[index].leadId),
            onTap: _saving ? null : () => _pickLead(index),
          ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _name,
                textCapitalization: TextCapitalization.words,
                style: AlphaType.body(16),
                decoration: const InputDecoration(labelText: 'New department'),
                onSubmitted: (_) => _add(),
              ),
            ),
            const SizedBox(width: 8),
            _AddDepartment(onPressed: _saving ? null : _add),
          ],
        ),
        if (_error != null) ...[
          const SizedBox(height: 12),
          Text(_error!, style: AlphaType.body(13, color: AlphaColors.warning)),
        ],
      ],
    );
  }
}

class _DepartmentRow extends StatelessWidget {
  const _DepartmentRow({
    required this.name,
    required this.lead,
    required this.onTap,
  });

  final String name;
  final String lead;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: AlphaColors.panel,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(16),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name,
                        style: AlphaType.body(16, weight: FontWeight.w700),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        lead,
                        style: AlphaType.body(13, color: AlphaColors.mute),
                      ),
                    ],
                  ),
                ),
                Text(
                  'TAG',
                  style: AlphaType.mark(
                    11,
                    color: AlphaColors.mist,
                    tracking: 1.2,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _AddDepartment extends StatelessWidget {
  const _AddDepartment({required this.onPressed});

  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: onPressed == null ? AlphaColors.ghost : AlphaColors.white,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
          child: Text(
            'ADD',
            style: AlphaType.mark(
              11,
              color: onPressed == null ? AlphaColors.mute : AlphaColors.black,
              tracking: 1.2,
            ),
          ),
        ),
      ),
    );
  }
}

class _LeadDialog extends StatelessWidget {
  const _LeadDialog({
    required this.department,
    required this.people,
    required this.selectedId,
  });

  final String department;
  final List<OfficePerson> people;
  final String selectedId;

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: AlphaColors.black,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: const BorderSide(color: AlphaColors.line),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(22, 22, 22, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              department,
              style: AlphaType.body(18, weight: FontWeight.w700),
            ),
            const SizedBox(height: 4),
            Text(
              'Who takes care of this?',
              style: AlphaType.body(13, color: AlphaColors.mute),
            ),
            const SizedBox(height: 16),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 320),
              child: ListView(
                shrinkWrap: true,
                children: [
                  _LeadChoice(
                    label: 'No one',
                    selected: selectedId.isEmpty,
                    onTap: () => Navigator.of(context).pop(''),
                  ),
                  for (final person in people)
                    _LeadChoice(
                      label: person.name,
                      detail: person.employeeId,
                      selected: person.employeeId == selectedId,
                      onTap: () => Navigator.of(context).pop(person.employeeId),
                    ),
                ],
              ),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text(
                  'CANCEL',
                  style: AlphaType.mark(
                    13,
                    color: AlphaColors.mute,
                    tracking: 1.2,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LeadChoice extends StatelessWidget {
  const _LeadChoice({
    required this.label,
    required this.selected,
    required this.onTap,
    this.detail,
  });

  final String label;
  final String? detail;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: selected ? AlphaColors.white : Colors.transparent,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(16),
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: selected ? AlphaColors.white : AlphaColors.line,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: AlphaType.body(
                    15,
                    weight: FontWeight.w700,
                    color: selected ? AlphaColors.black : AlphaColors.white,
                  ),
                ),
                if (detail != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    detail!,
                    style: AlphaType.body(
                      12,
                      color: selected ? AlphaColors.ink : AlphaColors.mute,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
