import 'package:material_ui/material_ui.dart';

import '../../../data/firestore/office_directory.dart';
import '../../core/alpha_theme.dart';
import '../../core/format.dart';
import '../../core/widgets/sheets.dart';

const _week = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];

/// Asks for a date range, then saves leave or work from home.
/// Returns a short confirmation, or null when the sheet is dismissed.
Future<String?> askDayStatus(
  BuildContext context, {
  required String employeeId,
  required String name,
  String initialKind = 'leave',
}) {
  return showStudioSheet<String>(
    context,
    builder: (context) => _StatusSheet(
      employeeId: employeeId,
      name: name,
      initialKind: initialKind == 'wfh' ? 'wfh' : 'leave',
    ),
  );
}

class _StatusSheet extends StatefulWidget {
  const _StatusSheet({
    required this.employeeId,
    required this.name,
    required this.initialKind,
  });

  final String employeeId;
  final String name;
  final String initialKind;

  @override
  State<_StatusSheet> createState() => _StatusSheetState();
}

class _StatusSheetState extends State<_StatusSheet> {
  late String _kind;
  late DateTime _from;
  late DateTime _to;
  late DateTime _visible;
  bool _pickingEnd = false;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final today = dateOnly(DateTime.now());
    _kind = widget.initialKind;
    _from = today;
    _to = today;
    _visible = DateTime(today.year, today.month);
  }

  DateTime get _earliest {
    final now = DateTime.now();
    return DateTime(now.year - 1, now.month);
  }

  DateTime get _latest {
    final now = DateTime.now();
    return DateTime(now.year + 1, now.month);
  }

  void _pick(DateTime day) {
    final date = dateOnly(day);
    setState(() {
      _error = null;
      if (_pickingEnd) {
        if (date.isBefore(_from)) {
          _from = date;
        } else {
          _to = date;
        }
      } else {
        _from = date;
        if (_to.isBefore(_from)) _to = _from;
        _pickingEnd = true;
      }
    });
  }

  Future<void> _save({required bool clear}) async {
    if (_saving) return;
    final days = dateOnly(_to).difference(dateOnly(_from)).inDays + 1;
    if (days > 62) {
      setState(() => _error = 'Pick 62 days or fewer.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final saved = clear
        ? await OfficeDirectory.clearStatus(
            employeeId: widget.employeeId,
            from: _from,
            to: _to,
          )
        : await OfficeDirectory.saveStatus(
            employeeId: widget.employeeId,
            name: widget.name,
            kind: _kind,
            from: _from,
            to: _to,
          );
    if (!mounted) return;
    if (!saved) {
      setState(() {
        _saving = false;
        _error = clear
            ? 'Those days were not cleared.'
            : 'Those days were not saved.';
      });
      return;
    }
    final span = _same(_from, _to)
        ? _label(_from)
        : '${_label(_from)} – ${_label(_to)}';
    final message = clear
        ? 'Cleared $span.'
        : _kind == 'wfh'
        ? '${widget.name} is working from home, $span.'
        : '${widget.name} is on leave, $span.';
    Navigator.of(context).pop(message);
  }

  @override
  Widget build(BuildContext context) {
    final days = DateTime(_visible.year, _visible.month + 1, 0).day;
    final lead = DateTime(_visible.year, _visible.month).weekday - 1;
    final canBack = _visible.isAfter(_earliest);
    final canForward = _visible.isBefore(_latest);
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 4, 24, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SheetHandle(),
          Text(
            _kind == 'wfh' ? 'WORK FROM HOME' : 'ON LEAVE',
            style: AlphaType.mark(11, color: AlphaColors.mist, tracking: 2),
          ),
          const SizedBox(height: 8),
          Text(widget.name, style: AlphaType.display(34)),
          const SizedBox(height: 16),
          Row(
            children: [
              _KindChip(
                label: 'On leave',
                selected: _kind == 'leave',
                onTap: _saving ? null : () => setState(() => _kind = 'leave'),
              ),
              const SizedBox(width: 8),
              _KindChip(
                label: 'Work from home',
                selected: _kind == 'wfh',
                onTap: _saving ? null : () => setState(() => _kind = 'wfh'),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: _EndChip(
                  label: 'From',
                  value: _label(_from),
                  selected: !_pickingEnd,
                  onTap: _saving
                      ? null
                      : () => setState(() => _pickingEnd = false),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _EndChip(
                  label: 'To',
                  value: _label(_to),
                  selected: _pickingEnd,
                  onTap: _saving
                      ? null
                      : () => setState(() => _pickingEnd = true),
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              _Step(
                icon: Icons.chevron_left,
                onTap: !canBack || _saving
                    ? null
                    : () => setState(() {
                        _visible = DateTime(_visible.year, _visible.month - 1);
                      }),
              ),
              Expanded(
                child: Text(
                  '${monthShort(_visible)}  ${_visible.year}',
                  textAlign: TextAlign.center,
                  style: AlphaType.figures(16),
                ),
              ),
              _Step(
                icon: Icons.chevron_right,
                onTap: !canForward || _saving
                    ? null
                    : () => setState(() {
                        _visible = DateTime(_visible.year, _visible.month + 1);
                      }),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              for (final label in _week)
                Expanded(
                  child: Center(
                    child: Text(
                      label,
                      style: AlphaType.figures(11, color: AlphaColors.ghost),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 4),
          GridView.count(
            crossAxisCount: 7,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            children: [
              for (var i = 0; i < lead; i++) const SizedBox.shrink(),
              for (var day = 1; day <= days; day++)
                _DayCell(
                  date: DateTime(_visible.year, _visible.month, day),
                  from: _from,
                  to: _to,
                  onTap: _saving
                      ? null
                      : () =>
                            _pick(DateTime(_visible.year, _visible.month, day)),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'Future days can be marked.',
            style: AlphaType.body(13, color: AlphaColors.mute),
          ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(
              _error!,
              style: AlphaType.body(13, color: AlphaColors.warning),
            ),
          ],
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: Material(
              color: AlphaColors.white,
              borderRadius: BorderRadius.circular(16),
              child: InkWell(
                onTap: _saving ? null : () => _save(clear: false),
                borderRadius: BorderRadius.circular(16),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  child: Text(
                    _saving ? 'SAVING' : 'SAVE',
                    textAlign: TextAlign.center,
                    style: AlphaType.mark(
                      12,
                      color: AlphaColors.black,
                      tracking: 1.2,
                    ),
                  ),
                ),
              ),
            ),
          ),
          Align(
            alignment: Alignment.center,
            child: TextButton(
              onPressed: _saving ? null : () => _save(clear: true),
              child: Text(
                'CLEAR THESE DAYS',
                style: AlphaType.mark(
                  12,
                  color: AlphaColors.mute,
                  tracking: 1.2,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

bool _same(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

String _label(DateTime day) => '${day.day} ${monthShort(day)}';

class _KindChip extends StatelessWidget {
  const _KindChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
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
            weight: FontWeight.w700,
            color: selected ? AlphaColors.black : AlphaColors.white,
          ),
        ),
      ),
    );
  }
}

class _EndChip extends StatelessWidget {
  const _EndChip({
    required this.label,
    required this.value,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final String value;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AlphaColors.panel,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Container(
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
              Text(label, style: AlphaType.body(12, color: AlphaColors.mute)),
              const SizedBox(height: 2),
              Text(value, style: AlphaType.figures(16)),
            ],
          ),
        ),
      ),
    );
  }
}

class _Step extends StatelessWidget {
  const _Step({required this.icon, required this.onTap});

  final IconData icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      onPressed: onTap,
      icon: Icon(
        icon,
        color: onTap == null ? AlphaColors.ghost : AlphaColors.white,
      ),
    );
  }
}

class _DayCell extends StatelessWidget {
  const _DayCell({
    required this.date,
    required this.from,
    required this.to,
    required this.onTap,
  });

  final DateTime date;
  final DateTime from;
  final DateTime to;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final edge = isSameDay(date, from) || isSameDay(date, to);
    final inside =
        !dateOnly(date).isBefore(dateOnly(from)) &&
        !dateOnly(date).isAfter(dateOnly(to));
    return InkWell(
      onTap: onTap,
      customBorder: const CircleBorder(),
      child: Center(
        child: Container(
          width: 32,
          height: 32,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: edge ? AlphaColors.white : Colors.transparent,
            shape: BoxShape.circle,
            border: inside && !edge
                ? Border.all(color: AlphaColors.line)
                : null,
          ),
          child: Text(
            '${date.day}',
            style: AlphaType.figures(
              13,
              color: edge ? AlphaColors.black : AlphaColors.white,
            ),
          ),
        ),
      ),
    );
  }
}
