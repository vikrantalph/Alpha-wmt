import 'package:material_ui/material_ui.dart';

import '../../../app_const.dart';
import '../../core/alpha_theme.dart';
import '../../core/view_refresh.dart';
import '../../../data/firestore/app_const_directory.dart';
import '../../core/session_scope.dart';

class DepartmentView extends StatefulWidget {
  const DepartmentView({super.key, required this.onChosen});

  final VoidCallback onChosen;

  @override
  State<DepartmentView> createState() => _DepartmentViewState();
}

class _DepartmentViewState extends State<DepartmentView> with ReloadOnRefresh {
  String? _saving;
  String? _error;

  @override
  Future<void> reloadView() async {
    await AppConstDirectory.ensure();
    if (mounted) setState(() {});
  }

  Future<void> _choose(String name) async {
    if (_saving != null) return;
    setState(() {
      _saving = name;
      _error = null;
    });
    final message = await SessionScope.of(context).chooseDepartment(name);
    if (!mounted) return;
    if (message != null) {
      setState(() {
        _saving = null;
        _error = message;
      });
      return;
    }
    widget.onChosen();
  }

  @override
  Widget build(BuildContext context) {
    final departments = AppConst.departments;
    return ColoredBox(
      color: AlphaColors.black,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'STUDIO',
                style: AlphaType.mark(11, color: AlphaColors.mist, tracking: 2),
              ),
              const SizedBox(height: 8),
              Text('Your department', style: AlphaType.display(40)),
              const SizedBox(height: 8),
              Text(
                'Choose the team you work with.',
                style: AlphaType.body(14, color: AlphaColors.mute),
              ),
              const SizedBox(height: 22),
              Expanded(
                child: departments.isEmpty
                    ? Text(
                        'No departments are set yet.',
                        style: AlphaType.body(14, color: AlphaColors.mist),
                      )
                    : ListView(
                        children: [
                          for (final item in departments)
                            _DepartmentChoice(
                              name: item.name,
                              busy: _saving == item.name,
                              onTap: _saving == null
                                  ? () => _choose(item.name)
                                  : null,
                            ),
                        ],
                      ),
              ),
              if (_error != null)
                Text(
                  _error!,
                  style: AlphaType.body(13, color: AlphaColors.warning),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DepartmentChoice extends StatelessWidget {
  const _DepartmentChoice({
    required this.name,
    required this.busy,
    required this.onTap,
  });

  final String name;
  final bool busy;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: AlphaColors.panel,
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(18),
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: AlphaColors.line),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    name,
                    style: AlphaType.body(16, weight: FontWeight.w700),
                  ),
                ),
                if (busy)
                  const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: AlphaColors.white,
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
