import 'dart:io';

import 'package:excel/excel.dart' hide Border;
import 'package:excel/excel.dart' as grid show Border, BorderStyle;
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../../app_const.dart';
import '../../../data/firestore/office_directory.dart';
import '../../core/alpha_theme.dart';
import '../../core/format.dart';
import '../../core/widgets/sheets.dart';
import 'status_mark.dart';

const _monthNames = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

const _present = Color(0xFF3DDC84);
const _late = Color(0xFFE10600);

enum DayMark { present, late, absent, leave, wfh }

class AttendanceRow {
  const AttendanceRow({
    required this.employeeId,
    required this.name,
    required this.days,
  });

  final String employeeId;
  final String name;
  final List<DayMark?> days;

  String get total {
    final counts = <DayMark, int>{};
    for (final mark in days) {
      if (mark == null) continue;
      counts[mark] = (counts[mark] ?? 0) + 1;
    }
    if (counts.isEmpty) return '0';
    return [
      for (final mark in DayMark.values)
        if ((counts[mark] ?? 0) > 0) '${counts[mark]}${mark.code}',
    ].join(', ');
  }
}

extension on DayMark {
  String get code => switch (this) {
    DayMark.present => 'P',
    DayMark.late => 'L',
    DayMark.absent => 'A',
    DayMark.leave => 'LV',
    DayMark.wfh => 'W',
  };

  bool get onTimeTone =>
      this == DayMark.present || this == DayMark.leave || this == DayMark.wfh;

  Color get color => onTimeTone ? _present : _late;
}

Future<DateTime?> askAttendanceMonth(BuildContext context) {
  return showStudioSheet<DateTime>(
    context,
    builder: (context) => const _MonthPicker(),
  );
}

class AttendanceSheet extends StatefulWidget {
  const AttendanceSheet({super.key, required this.month});

  final DateTime month;

  @override
  State<AttendanceSheet> createState() => _AttendanceSheetState();
}

class _AttendanceSheetState extends State<AttendanceSheet> {
  final _names = ScrollController();
  final _grid = ScrollController();
  List<AttendanceRow> _rows = const [];
  bool _loading = true;
  bool _sharing = false;
  String? _error;
  bool _syncing = false;

  int get _dayCount =>
      DateTime(widget.month.year, widget.month.month + 1, 0).day;

  @override
  void initState() {
    super.initState();
    _names.addListener(() => _follow(_names, _grid));
    _grid.addListener(() => _follow(_grid, _names));
    _load();
  }

  @override
  void dispose() {
    _names.dispose();
    _grid.dispose();
    super.dispose();
  }

  void _follow(ScrollController from, ScrollController to) {
    if (_syncing || !from.hasClients || !to.hasClients) return;
    if ((from.offset - to.offset).abs() < 0.5) return;
    _syncing = true;
    final max = to.position.maxScrollExtent;
    to.jumpTo(from.offset.clamp(0, max));
    _syncing = false;
  }

  Future<void> _load() async {
    final start = DateTime(widget.month.year, widget.month.month);
    final end = DateTime(widget.month.year, widget.month.month + 1);
    final people = await OfficeDirectory.people();
    final marks = await OfficeDirectory.punches(start, end);
    final statuses = await OfficeDirectory.statuses(start, end);
    if (!mounted) return;
    if (people == null || marks == null) {
      setState(() {
        _loading = false;
        _error = 'Attendance was not loaded.';
      });
      return;
    }
    setState(() {
      _loading = false;
      _error = null;
      _rows = _rowsOf(people, marks, statuses, start, _dayCount);
    });
  }

  Future<void> _mark(AttendanceRow row) async {
    final message = await askDayStatus(
      context,
      employeeId: row.employeeId,
      name: row.name,
    );
    if (message == null || !mounted) return;
    _tell(message);
    await _load();
  }

  Future<void> _share() async {
    if (_sharing || _rows.isEmpty) return;
    setState(() => _sharing = true);
    try {
      final bytes = _workbook(rows: _rows, month: widget.month);
      if (bytes == null) {
        _tell('The sheet was not created.');
        return;
      }
      final dir = await getTemporaryDirectory();
      final name = _fileName(widget.month);
      final file = File('${dir.path}/$name');
      await file.writeAsBytes(bytes, flush: true);
      if (!mounted) return;
      final box = context.findRenderObject() as RenderBox?;
      final origin = box == null
          ? null
          : box.localToGlobal(Offset.zero) & box.size;
      await SharePlus.instance.share(
        ShareParams(
          files: [
            XFile(
              file.path,
              mimeType: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
              name: name,
            ),
          ],
          fileNameOverrides: [name],
          sharePositionOrigin: origin,
        ),
      );
    } on Object catch (error, stack) {
      debugPrint('Attendance sheet was not shared: $error\n$stack');
      _tell('The sheet was not shared.');
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  void _tell(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: AlphaColors.ink,
        content: Text(message, style: AlphaType.body(14)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final month = widget.month;
    return Scaffold(
      backgroundColor: AlphaColors.black,
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
              child: Row(
                children: [
                  _RoundButton(
                    icon: Icons.arrow_back,
                    onTap: () => Navigator.of(context).pop(),
                  ),
                  const Spacer(),
                  _RoundButton(
                    icon: Icons.file_download_outlined,
                    busy: _sharing,
                    onTap: _rows.isEmpty || _loading ? null : _share,
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _monthNames[month.month - 1].toUpperCase(),
                    style: AlphaType.mark(
                      11,
                      color: AlphaColors.mist,
                      tracking: 2,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text('Attendances', style: AlphaType.display(40)),
                  const SizedBox(height: 6),
                  Text(
                    '${month.year}',
                    style: AlphaType.figures(16, color: AlphaColors.mist),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Tap a name to mark leave or work from home.',
                    style: AlphaType.body(13, color: AlphaColors.mute),
                  ),
                  const SizedBox(height: 14),
                  const Wrap(
                    spacing: 14,
                    runSpacing: 6,
                    children: [
                      _Legend(code: 'P', label: 'on time', color: _present),
                      _Legend(code: 'L', label: 'late', color: _late),
                      _Legend(code: 'A', label: 'absent', color: _late),
                      _Legend(code: 'LV', label: 'leave', color: _present),
                      _Legend(code: 'W', label: 'wfh', color: _present),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            Expanded(child: _body()),
          ],
        ),
      ),
    );
  }

  Widget _body() {
    if (_loading) {
      return const Center(
        child: CircularProgressIndicator(color: AlphaColors.white),
      );
    }
    if (_error != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Text(
          _error!,
          style: AlphaType.body(14, color: AlphaColors.mist),
        ),
      );
    }
    if (_rows.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Text(
          'No one to list.',
          style: AlphaType.body(14, color: AlphaColors.mute),
        ),
      );
    }
    final days = _dayCount;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 148,
          child: Column(
            children: [
              const _NameHead(),
              Expanded(
                child: ListView.builder(
                  controller: _names,
                  padding: const EdgeInsets.only(bottom: 24),
                  itemCount: _rows.length,
                  itemBuilder: (context, index) => _NameCell(
                    name: _rows[index].name,
                    onTap: () => _mark(_rows[index]),
                  ),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SizedBox(
              width: 36.0 * days + 128,
              child: Column(
                children: [
                  _DayHead(month: widget.month, days: days),
                  Expanded(
                    child: ListView.builder(
                      controller: _grid,
                      padding: const EdgeInsets.only(bottom: 24),
                      itemCount: _rows.length,
                      itemBuilder: (context, index) {
                        return _DayRow(row: _rows[index], month: widget.month);
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _MonthPicker extends StatefulWidget {
  const _MonthPicker();

  @override
  State<_MonthPicker> createState() => _MonthPickerState();
}

class _MonthPickerState extends State<_MonthPicker> {
  late int _year;

  @override
  void initState() {
    super.initState();
    _year = DateTime.now().year;
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 4, 24, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SheetHandle(),
          Text(
            'MONTH',
            style: AlphaType.mark(11, color: AlphaColors.mist, tracking: 2),
          ),
          const SizedBox(height: 8),
          Text('Which month?', style: AlphaType.display(34)),
          const SizedBox(height: 18),
          Row(
            children: [
              _RoundButton(
                icon: Icons.chevron_left,
                onTap: _year > now.year - 4
                    ? () => setState(() => _year -= 1)
                    : null,
              ),
              Expanded(
                child: Text(
                  '$_year',
                  textAlign: TextAlign.center,
                  style: AlphaType.figures(22),
                ),
              ),
              _RoundButton(
                icon: Icons.chevron_right,
                onTap: _year < now.year
                    ? () => setState(() => _year += 1)
                    : null,
              ),
            ],
          ),
          const SizedBox(height: 18),
          LayoutBuilder(
            builder: (context, constraints) {
              final width = (constraints.maxWidth - 16) / 3;
              return Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (var month = 1; month <= 12; month++)
                    SizedBox(
                      width: width,
                      child: _MonthChoice(
                        label: _monthNames[month - 1],
                        enabled: !DateTime(
                          _year,
                          month,
                        ).isAfter(DateTime(now.year, now.month)),
                        onTap: () =>
                            Navigator.of(context).pop(DateTime(_year, month)),
                      ),
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _MonthChoice extends StatelessWidget {
  const _MonthChoice({
    required this.label,
    required this.enabled,
    required this.onTap,
  });

  final String label;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AlphaColors.panel,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        onTap: enabled ? onTap : null,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(vertical: 14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AlphaColors.line),
          ),
          child: Text(
            label,
            style: AlphaType.body(
              15,
              weight: FontWeight.w700,
              color: enabled ? AlphaColors.white : AlphaColors.ghost,
            ),
          ),
        ),
      ),
    );
  }
}

class _RoundButton extends StatelessWidget {
  const _RoundButton({
    required this.icon,
    required this.onTap,
    this.busy = false,
  });

  final IconData icon;
  final VoidCallback? onTap;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      shape: const CircleBorder(side: BorderSide(color: AlphaColors.line)),
      child: InkWell(
        onTap: busy ? null : onTap,
        customBorder: const CircleBorder(),
        child: SizedBox(
          width: 40,
          height: 40,
          child: busy
              ? const Padding(
                  padding: EdgeInsets.all(11),
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: AlphaColors.white,
                  ),
                )
              : Icon(
                  icon,
                  size: 20,
                  color: onTap == null ? AlphaColors.ghost : AlphaColors.white,
                ),
        ),
      ),
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend({required this.code, required this.label, required this.color});

  final String code;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          code,
          style: AlphaType.body(13, weight: FontWeight.w700, color: color),
        ),
        const SizedBox(width: 4),
        Text(label, style: AlphaType.body(13, color: AlphaColors.mute)),
      ],
    );
  }
}

class _NameHead extends StatelessWidget {
  const _NameHead();

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 36,
      alignment: Alignment.centerLeft,
      padding: const EdgeInsets.only(left: 20),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: AlphaColors.line)),
      ),
      child: Text(
        'Name',
        style: AlphaType.body(
          12,
          weight: FontWeight.w700,
          color: AlphaColors.mist,
        ),
      ),
    );
  }
}

class _NameCell extends StatelessWidget {
  const _NameCell({required this.name, required this.onTap});

  final String name;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Container(
        height: 44,
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.only(left: 20, right: 8),
        decoration: const BoxDecoration(
          border: Border(bottom: BorderSide(color: AlphaColors.line)),
        ),
        child: Text(
          name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AlphaType.body(14, weight: FontWeight.w700),
        ),
      ),
    );
  }
}

class _DayHead extends StatelessWidget {
  const _DayHead({required this.month, required this.days});

  final DateTime month;
  final int days;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 36,
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: AlphaColors.line)),
      ),
      child: Row(
        children: [
          for (var day = 1; day <= days; day++)
            SizedBox(
              width: 36,
              child: Center(
                child: Text(
                  day.toString().padLeft(2, '0'),
                  style: AlphaType.figures(
                    11,
                    color: _weekend(month, day)
                        ? AlphaColors.ghost
                        : AlphaColors.mist,
                  ),
                ),
              ),
            ),
          SizedBox(
            width: 128,
            child: Text(
              'Total',
              style: AlphaType.body(
                12,
                weight: FontWeight.w700,
                color: AlphaColors.mist,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DayRow extends StatelessWidget {
  const _DayRow({required this.row, required this.month});

  final AttendanceRow row;
  final DateTime month;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 44,
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: AlphaColors.line)),
      ),
      child: Row(
        children: [
          for (var day = 0; day < row.days.length; day++)
            SizedBox(
              width: 36,
              child: Center(
                child: Text(
                  row.days[day]?.code ?? '',
                  style: AlphaType.body(
                    12,
                    weight: FontWeight.w700,
                    color: row.days[day]?.color ?? AlphaColors.white,
                  ),
                ),
              ),
            ),
          SizedBox(
            width: 128,
            child: Text(
              row.total,
              style: AlphaType.figures(12, color: AlphaColors.mist),
            ),
          ),
        ],
      ),
    );
  }
}

List<AttendanceRow> _rowsOf(
  List<OfficePerson> people,
  List<PunchMark> marks,
  List<DayStatus> statuses,
  DateTime month,
  int dayCount,
) {
  final names = <String, String>{
    for (final person in people)
      if (!AppConst.isAdmin(person.employeeId))
        _key(person.employeeId): person.name,
  };
  final byPerson = <String, List<PunchMark>>{};
  for (final mark in marks) {
    final id = _key(mark.employeeId);
    if (AppConst.isAdmin(id)) continue;
    names.putIfAbsent(id, () => mark.name.isEmpty ? id : mark.name);
    byPerson.putIfAbsent(id, () => []).add(mark);
  }
  final cover = <String, Map<int, String>>{};
  for (final status in statuses) {
    final id = _key(status.employeeId);
    if (AppConst.isAdmin(id)) continue;
    if (status.day.year != month.year || status.day.month != month.month) {
      continue;
    }
    names.putIfAbsent(id, () => status.name.isEmpty ? id : status.name);
    cover.putIfAbsent(id, () => {})[status.day.day] = status.kind;
  }
  final now = DateTime.now();
  final rows = [
    for (final entry in names.entries)
      AttendanceRow(
        employeeId: entry.key,
        name: entry.value,
        days: [
          for (var day = 1; day <= dayCount; day++)
            _markOn(
              byPerson[entry.key] ?? const [],
              cover[entry.key]?[day],
              DateTime(month.year, month.month, day),
              now,
            ),
        ],
      ),
  ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  return rows;
}

DayMark? _markOn(
  List<PunchMark> marks,
  String? status,
  DateTime day,
  DateTime now,
) {
  if (status == 'wfh') return DayMark.wfh;
  if (status == 'leave') return DayMark.leave;
  final onDay = [
    for (final mark in marks)
      if (isSameDay(mark.at, day)) mark,
  ];
  if (onDay.any(_isWfh)) return DayMark.wfh;
  if (onDay.any(_isLeave)) return DayMark.leave;
  if (onDay.isNotEmpty) {
    onDay.sort((a, b) => a.at.compareTo(b.at));
    PunchMark? firstIn;
    for (final mark in onDay) {
      if (mark.type.trim().toUpperCase() == 'IN') {
        firstIn = mark;
        break;
      }
    }
    final at = firstIn?.at ?? onDay.first.at;
    if (_lateApproval(firstIn?.note ?? '')) return DayMark.present;
    return AppConst.arrivedLate(at) ? DayMark.late : DayMark.present;
  }
  final date = dateOnly(day);
  final today = dateOnly(now);
  if (date.isAfter(today) || _weekend(day, day.day)) return null;
  if (date == today) {
    final open = DateTime(
      now.year,
      now.month,
      now.day,
      AppConst.companyStartHour,
      AppConst.companyStartMinute,
    );
    if (now.isBefore(open)) return null;
  }
  return DayMark.absent;
}

bool _lateApproval(String note) => note.trim().toLowerCase() == 'late approval';

bool _isWfh(PunchMark mark) {
  final type = mark.type.trim().toLowerCase();
  final note = mark.note.trim().toLowerCase();
  return type == 'wfh' ||
      note.contains('wfh') ||
      note.contains('work from home');
}

bool _isLeave(PunchMark mark) {
  final type = mark.type.trim().toLowerCase();
  final note = mark.note.trim().toLowerCase();
  return type == 'leave' ||
      type == 'lv' ||
      note == 'leave' ||
      note == 'sick' ||
      note == 'shoot' ||
      note == 'off' ||
      note.contains('on leave');
}

bool _weekend(DateTime month, int day) {
  final date = DateTime(month.year, month.month, day);
  return date.weekday == DateTime.saturday || date.weekday == DateTime.sunday;
}

String _key(String employeeId) => employeeId.trim().toUpperCase();

const _fullMonths = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];

String _fileName(DateTime month) {
  final name = _fullMonths[month.month - 1].toLowerCase();
  return '$name-attendance-${month.year}.xlsx';
}

List<int>? _workbook({
  required List<AttendanceRow> rows,
  required DateTime month,
}) {
  final book = Excel.createExcel();
  final sheet = book['Attendance'];
  final days = rows.isEmpty
      ? DateTime(month.year, month.month + 1, 0).day
      : rows.first.days.length;
  const counts = [
    DayMark.present,
    DayMark.late,
    DayMark.absent,
    DayMark.leave,
    DayMark.wfh,
  ];
  final firstDay = 1;
  final countAt = firstDay + days;
  final totalAt = countAt + counts.length;
  final last = totalAt;

  void put(int column, int row, CellValue value, CellStyle style) {
    sheet.updateCell(
      CellIndex.indexByColumnRow(columnIndex: column, rowIndex: row),
      value,
      cellStyle: style,
    );
  }

  sheet.setRowHeight(0, 22);
  sheet.setRowHeight(1, 32);
  sheet.setRowHeight(2, 22);
  sheet.setRowHeight(4, 24);
  put(0, 0, TextCellValue('THE ALPHA AGENCY'), _plain(size: 11, bold: true));
  put(
    0,
    1,
    TextCellValue('${_fullMonths[month.month - 1]} ${month.year}'),
    _plain(size: 20, bold: true),
  );
  sheet.merge(
    CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: 1),
    CellIndex.indexByColumnRow(columnIndex: last, rowIndex: 1),
  );
  const legend = [
    'P  on time',
    'L  late',
    'A  absent',
    'LV  leave',
    'W  work from home',
  ];
  for (var i = 0; i < legend.length; i++) {
    final mark = counts[i];
    final start = i * 3;
    sheet.merge(
      CellIndex.indexByColumnRow(columnIndex: start, rowIndex: 2),
      CellIndex.indexByColumnRow(columnIndex: start + 2, rowIndex: 2),
    );
    put(
      start,
      2,
      TextCellValue(legend[i]),
      _box(
        fill: mark.onTimeTone ? 'FF1B7F46' : 'FFE10600',
        font: 'FFFFFFFF',
        bold: true,
        align: HorizontalAlign.Center,
      ),
    );
  }

  put(0, 4, TextCellValue('Name'), _head(align: HorizontalAlign.Left));
  sheet.setColumnWidth(0, 28);
  for (var day = 1; day <= days; day++) {
    final date = DateTime(month.year, month.month, day);
    final weekend =
        date.weekday == DateTime.saturday || date.weekday == DateTime.sunday;
    put(
      firstDay + day - 1,
      4,
      TextCellValue(day.toString().padLeft(2, '0')),
      _head(fill: weekend ? 'FF3A3A3A' : 'FF111111'),
    );
    sheet.setColumnWidth(firstDay + day - 1, 6.2);
  }
  for (var i = 0; i < counts.length; i++) {
    put(countAt + i, 4, TextCellValue(counts[i].code), _head());
    sheet.setColumnWidth(countAt + i, 8);
  }
  put(totalAt, 4, TextCellValue('Total'), _head(align: HorizontalAlign.Left));
  sheet.setColumnWidth(totalAt, 24);

  for (var index = 0; index < rows.length; index++) {
    final row = rows[index];
    final line = index + 5;
    sheet.setRowHeight(line, 22);
    final band = index.isEven ? 'FFFFFFFF' : 'FFF7F7F7';
    put(
      0,
      line,
      TextCellValue(row.name),
      _box(fill: band, bold: true, align: HorizontalAlign.Left),
    );
    for (var day = 0; day < row.days.length; day++) {
      final mark = row.days[day];
      final date = DateTime(month.year, month.month, day + 1);
      final weekend =
          date.weekday == DateTime.saturday || date.weekday == DateTime.sunday;
      if (mark == null) {
        put(
          firstDay + day,
          line,
          TextCellValue(''),
          _box(fill: weekend ? 'FFF0F0F0' : band),
        );
        continue;
      }
      put(
        firstDay + day,
        line,
        TextCellValue(mark.code),
        _box(
          fill: mark.onTimeTone ? 'FF1B7F46' : 'FFE10600',
          font: 'FFFFFFFF',
          bold: true,
        ),
      );
    }
    for (var i = 0; i < counts.length; i++) {
      final count = row.days.where((day) => day == counts[i]).length;
      put(
        countAt + i,
        line,
        IntCellValue(count),
        _box(fill: band, font: count == 0 ? 'FFB0B0B0' : 'FF111111'),
      );
    }
    put(
      totalAt,
      line,
      TextCellValue(row.total == '0' ? '' : row.total),
      _box(fill: band, align: HorizontalAlign.Left, bold: true),
    );
  }

  book.delete('Sheet1');
  book.setDefaultSheet('Attendance');
  return book.save();
}

CellStyle _plain({required int size, bool bold = false}) {
  return CellStyle(
    bold: bold,
    fontSize: size,
    verticalAlign: VerticalAlign.Center,
    fontColorHex: ExcelColor.fromHexString('FF111111'),
  );
}

CellStyle _head({
  String fill = 'FF111111',
  HorizontalAlign align = HorizontalAlign.Center,
}) {
  return _box(fill: fill, font: 'FFFFFFFF', bold: true, align: align);
}

CellStyle _box({
  required String fill,
  String font = 'FF111111',
  bool bold = false,
  HorizontalAlign align = HorizontalAlign.Center,
}) {
  final edge = grid.Border(
    borderStyle: grid.BorderStyle.Thin,
    borderColorHex: ExcelColor.fromHexString('FFD9D9D9'),
  );
  return CellStyle(
    bold: bold,
    fontSize: 11,
    horizontalAlign: align,
    verticalAlign: VerticalAlign.Center,
    fontColorHex: ExcelColor.fromHexString(font),
    backgroundColorHex: ExcelColor.fromHexString(fill),
    leftBorder: edge,
    rightBorder: edge,
    topBorder: edge,
    bottomBorder: edge,
  );
}
