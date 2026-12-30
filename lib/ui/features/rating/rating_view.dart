import 'package:material_ui/material_ui.dart';

import '../../../app_const.dart';
import '../../../data/firestore/office_directory.dart';
import '../../../data/firestore/rating_directory.dart';
import '../../../domain/models/rating.dart';
import '../../core/alpha_theme.dart';
import '../../core/view_refresh.dart';
import '../../core/session_scope.dart';
import 'rating_widgets.dart';

/// Monthly 360° feedback. Each teammate can be rated once a month.
class RatingView extends StatefulWidget {
  const RatingView({super.key});

  @override
  State<RatingView> createState() => _RatingViewState();
}

class _RatingViewState extends State<RatingView> with ReloadOnRefresh {
  final _comment = TextEditingController();
  final Map<String, int> _scores = {};
  final String _month = ratingMonthKey(DateTime.now());

  List<OfficePerson> _managers = const [];
  List<OfficePerson> _admins = const [];
  List<OfficePerson> _peers = const [];
  Map<String, DateTime?> _rated = {};
  OfficePerson? _selected;
  String _query = '';
  bool _loading = true;
  bool _submitting = false;
  String? _error;
  String? _formError;

  String get _me =>
      SessionScope.of(context).account?.employeeId.trim().toUpperCase() ?? '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _comment.dispose();
    super.dispose();
  }

  @override
  Future<void> reloadView() => _load();

  Future<void> _load() async {
    final session = SessionScope.of(context);
    final me = _me;
    setState(() {
      _loading = true;
      _error = null;
    });
    final results = await Future.wait([
      OfficeDirectory.people(),
      RatingDirectory.ratedBy(me, _month),
    ]);
    if (!mounted) return;
    final people = results[0] as List<OfficePerson>?;
    final rated = results[1] as Map<String, DateTime?>?;
    if (people == null || rated == null) {
      setState(() {
        _loading = false;
        _error = 'Your team was not loaded. Check the connection and retry.';
      });
      return;
    }
    final department = session.department.trim().toLowerCase();
    final leadIds = {
      for (final item in AppConst.departments)
        if (item.name.trim().toLowerCase() == department &&
            item.leadId.trim().isNotEmpty)
          item.leadId.trim().toUpperCase(),
    };
    final managers = <OfficePerson>[];
    final admins = <OfficePerson>[];
    final peers = <OfficePerson>[];
    for (final person in people) {
      final id = person.employeeId.trim().toUpperCase();
      if (id == me || person.blocked) continue;
      if (leadIds.contains(id)) {
        managers.add(person);
      } else if (AppConst.isAdmin(id)) {
        admins.add(person);
      } else {
        peers.add(person);
      }
    }
    setState(() {
      _managers = managers;
      _admins = admins;
      _peers = peers;
      _rated = rated;
      _loading = false;
    });
  }

  bool get _dirty => _scores.isNotEmpty || _comment.text.trim().isNotEmpty;

  Future<void> _select(OfficePerson? person) async {
    if (person?.employeeId == _selected?.employeeId) return;
    if (_dirty) {
      final leave = await _confirm(
        title: 'Discard this rating?',
        body: 'Your stars and comment for ${_selected?.name} are not sent yet.',
        action: 'DISCARD',
      );
      if (leave != true || !mounted) return;
    }
    setState(() {
      _selected = person;
      _scores.clear();
      _comment.clear();
      _formError = null;
    });
  }

  Future<bool?> _confirm({
    required String title,
    required String body,
    required String action,
    Widget? extra,
  }) {
    return showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AlphaColors.black,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
          side: const BorderSide(color: AlphaColors.line),
        ),
        title: Text(title, style: AlphaType.body(19, weight: FontWeight.w800)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(body, style: AlphaType.body(14, color: AlphaColors.mist)),
            ?extra,
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(
              'GO BACK',
              style: AlphaType.mark(12, color: AlphaColors.mist, tracking: 1.2),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(action, style: AlphaType.mark(12, tracking: 1.2)),
          ),
        ],
      ),
    );
  }

  Future<void> _submit() async {
    final person = _selected;
    if (person == null || _submitting) return;
    final missing = ratingAreas.where((area) => !_scores.containsKey(area.key));
    if (missing.isNotEmpty) {
      setState(() => _formError = 'Rate ${missing.first.label} to continue.');
      return;
    }
    final comment = _comment.text.trim();
    if (comment.length < 5) {
      setState(() => _formError = 'A comment is required.');
      return;
    }
    setState(() => _formError = null);
    final average =
        _scores.values.fold<int>(0, (sum, value) => sum + value) /
        _scores.length;
    final ok = await _confirm(
      title: 'Submit feedback?',
      body:
          'You can\'t edit or delete this rating after you submit it. '
          'You can rate ${person.name} again next month.',
      action: 'SUBMIT',
      extra: Padding(
        padding: const EdgeInsets.only(top: 16),
        child: Row(
          children: [
            StarRow(value: average.round(), size: 18),
            const SizedBox(width: 10),
            Text(
              '${average.toStringAsFixed(1)} average',
              style: AlphaType.body(14, weight: FontWeight.w700),
            ),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    final session = SessionScope.of(context);
    final account = session.account;
    if (account == null) return;
    setState(() => _submitting = true);
    final result = await RatingDirectory.submit(
      raterId: account.employeeId,
      raterName: account.name,
      rateeId: person.employeeId,
      rateeName: person.name,
      month: _month,
      scores: Map.of(_scores),
      comment: comment,
    );
    if (!mounted) return;
    setState(() => _submitting = false);
    switch (result) {
      case RatingSubmit.failed:
        setState(() => _formError = 'The rating was not sent. Try again.');
      case RatingSubmit.saved || RatingSubmit.alreadyRated:
        final id = person.employeeId.trim().toUpperCase();
        setState(() {
          _rated = {..._rated, id: DateTime.now()};
          _scores.clear();
          _comment.clear();
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: AlphaColors.ink,
            content: Text(
              result == RatingSubmit.saved
                  ? 'Feedback for ${person.name} sent.'
                  : 'You already rated ${person.name} this month.',
              style: AlphaType.body(14),
            ),
          ),
        );
        await _select(_nextUnrated());
    }
  }

  OfficePerson? _nextUnrated() {
    for (final person in [..._managers, ..._admins, ..._peers]) {
      if (!_rated.containsKey(person.employeeId.trim().toUpperCase())) {
        return person;
      }
    }
    return null;
  }

  bool _isRated(OfficePerson person) =>
      _rated.containsKey(person.employeeId.trim().toUpperCase());

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AlphaColors.black,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth >= 820;
            final list = _PeopleList(
              month: _month,
              managers: _managers,
              admins: _admins,
              peers: _peers,
              query: _query,
              selectedId: _selected?.employeeId,
              isRated: _isRated,
              loading: _loading,
              error: _error,
              onRetry: _load,
              onQuery: (value) => setState(() => _query = value),
              onSelect: _select,
            );
            final person = _selected;
            final Widget form = person == null
                ? const RatingEmpty()
                : _isRated(person)
                ? RatingDone(
                    name: person.name,
                    at: _rated[person.employeeId.trim().toUpperCase()],
                    onBack: wide ? null : () => _select(null),
                  )
                : _RatingForm(
                    key: ValueKey(person.employeeId),
                    person: person,
                    scores: _scores,
                    comment: _comment,
                    submitting: _submitting,
                    error: _formError,
                    onScore: (key, value) => setState(() {
                      _scores[key] = value;
                      _formError = null;
                    }),
                    onCommentChanged: () => setState(() => _formError = null),
                    onSubmit: _submit,
                    onBack: wide ? null : () => _select(null),
                  );
            if (!wide) return person == null ? list : form;
            return Row(
              children: [
                SizedBox(width: 360, child: list),
                const VerticalDivider(width: 1, color: AlphaColors.line),
                Expanded(child: form),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _PeopleList extends StatelessWidget {
  const _PeopleList({
    required this.month,
    required this.managers,
    required this.admins,
    required this.peers,
    required this.query,
    required this.selectedId,
    required this.isRated,
    required this.loading,
    required this.error,
    required this.onRetry,
    required this.onQuery,
    required this.onSelect,
  });

  final String month;
  final List<OfficePerson> managers;
  final List<OfficePerson> admins;
  final List<OfficePerson> peers;
  final String query;
  final String? selectedId;
  final bool Function(OfficePerson person) isRated;
  final bool loading;
  final String? error;
  final VoidCallback onRetry;
  final ValueChanged<String> onQuery;
  final ValueChanged<OfficePerson> onSelect;

  @override
  Widget build(BuildContext context) {
    final needle = query.trim().toLowerCase();
    bool shown(OfficePerson person) =>
        needle.isEmpty ||
        person.name.toLowerCase().contains(needle) ||
        person.department.toLowerCase().contains(needle);
    final everyone = [...managers, ...admins, ...peers];
    final done = everyone.where(isRated).length;
    final shownManagers = managers.where(shown).toList();
    final shownAdmins = admins.where(shown).toList();
    final shownPeers = peers.where(shown).toList();
    return ColoredBox(
      color: AlphaColors.ink,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
            child: Row(
              children: [
                const Spacer(),
                Text(
                  ratingMonthLabel(month).toUpperCase(),
                  style: AlphaType.mark(
                    11,
                    color: AlphaColors.mist,
                    tracking: 1.6,
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '360° FEEDBACK',
                  style: AlphaType.mark(
                    11,
                    color: AlphaColors.mist,
                    tracking: 2,
                  ),
                ),
                Text('Rate your team', style: AlphaType.display(40)),
                const SizedBox(height: 12),
                if (!loading && everyone.isNotEmpty) ...[
                  ClipRRect(
                    borderRadius: BorderRadius.circular(999),
                    child: LinearProgressIndicator(
                      value: done / everyone.length,
                      minHeight: 6,
                      color: AlphaColors.white,
                      backgroundColor: AlphaColors.ghost,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '$done of ${everyone.length} rated this month',
                    style: AlphaType.body(12, color: AlphaColors.mist),
                  ),
                ],
                const SizedBox(height: 12),
                TextField(
                  style: AlphaType.body(14),
                  decoration: const InputDecoration(
                    hintText: 'Find a teammate',
                    prefixIcon: Icon(Icons.search, size: 18),
                    isDense: true,
                  ),
                  onChanged: onQuery,
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: loading
                ? const Center(
                    child: CircularProgressIndicator(color: AlphaColors.white),
                  )
                : error != null
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            error!,
                            textAlign: TextAlign.center,
                            style: AlphaType.body(14, color: AlphaColors.mist),
                          ),
                          TextButton(
                            onPressed: onRetry,
                            child: Text(
                              'RETRY',
                              style: AlphaType.mark(12, tracking: 1.2),
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                : ListView(
                    padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
                    children: [
                      if (shownManagers.isNotEmpty) ...[
                        const RatingSection(label: 'YOUR MANAGER'),
                        for (final person in shownManagers)
                          RatingPersonTile(
                            person: person,
                            rated: isRated(person),
                            selected: person.employeeId == selectedId,
                            onTap: () => onSelect(person),
                          ),
                        const SizedBox(height: 12),
                      ],
                      if (shownAdmins.isNotEmpty) ...[
                        const RatingSection(label: 'ADMINS'),
                        for (final person in shownAdmins)
                          RatingPersonTile(
                            person: person,
                            rated: isRated(person),
                            selected: person.employeeId == selectedId,
                            onTap: () => onSelect(person),
                          ),
                        const SizedBox(height: 12),
                      ],
                      const RatingSection(label: 'PEERS'),
                      for (final person in shownPeers)
                        RatingPersonTile(
                          person: person,
                          rated: isRated(person),
                          selected: person.employeeId == selectedId,
                          onTap: () => onSelect(person),
                        ),
                      if (shownPeers.isEmpty)
                        Padding(
                          padding: const EdgeInsets.all(12),
                          child: Text(
                            'Nobody matches.',
                            style: AlphaType.body(13, color: AlphaColors.mute),
                          ),
                        ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

class _RatingForm extends StatelessWidget {
  const _RatingForm({
    super.key,
    required this.person,
    required this.scores,
    required this.comment,
    required this.submitting,
    required this.error,
    required this.onScore,
    required this.onCommentChanged,
    required this.onSubmit,
    this.onBack,
  });

  final OfficePerson person;
  final Map<String, int> scores;
  final TextEditingController comment;
  final bool submitting;
  final String? error;
  final void Function(String key, int value) onScore;
  final VoidCallback onCommentChanged;
  final VoidCallback onSubmit;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {
    final rated = scores.length;
    final ready =
        rated == ratingAreas.length && comment.text.trim().length >= 5;
    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
            children: [
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 680),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          if (onBack != null)
                            Padding(
                              padding: const EdgeInsets.only(right: 4),
                              child: IconButton(
                                onPressed: onBack,
                                icon: const Icon(
                                  Icons.arrow_back,
                                  color: AlphaColors.white,
                                ),
                              ),
                            ),
                          RatingFace(name: person.name, size: 52),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'RATING FOR',
                                  style: AlphaType.mark(
                                    10,
                                    color: AlphaColors.mist,
                                    tracking: 1.8,
                                  ),
                                ),
                                Text(
                                  person.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: AlphaType.display(30),
                                ),
                                if (person.department.isNotEmpty)
                                  Text(
                                    person.department,
                                    style: AlphaType.body(
                                      13,
                                      color: AlphaColors.mute,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          Text(
                            '$rated/${ratingAreas.length}',
                            style: AlphaType.figures(20),
                          ),
                        ],
                      ),
                      const SizedBox(height: 20),
                      DecoratedBox(
                        decoration: alphaPanel(),
                        child: Column(
                          children: [
                            for (final area in ratingAreas) ...[
                              RatingAreaRow(
                                area: area,
                                value: scores[area.key] ?? 0,
                                onChanged: (value) => onScore(area.key, value),
                              ),
                              if (area != ratingAreas.last)
                                const Divider(
                                  height: 1,
                                  color: AlphaColors.line,
                                ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(height: 18),
                      Text(
                        'COMMENTS / SUGGESTIONS / ISSUES',
                        style: AlphaType.mark(
                          11,
                          color: AlphaColors.mist,
                          tracking: 1.4,
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: comment,
                        minLines: 4,
                        maxLines: 8,
                        maxLength: 1000,
                        style: AlphaType.body(15),
                        decoration: const InputDecoration(
                          hintText: 'Required. What went well, and what could be better?',
                        ),
                        onChanged: (_) => onCommentChanged(),
                      ),
                      if (error != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            error!,
                            style: AlphaType.body(
                              13,
                              color: AlphaColors.warning,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        Container(
          padding: const EdgeInsets.fromLTRB(24, 12, 24, 16),
          decoration: const BoxDecoration(
            border: Border(top: BorderSide(color: AlphaColors.line)),
          ),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 680),
              child: Row(
                children: [
                  const Icon(
                    Icons.lock_outline,
                    size: 16,
                    color: AlphaColors.mist,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Only admins see ratings. You can\'t edit after you submit.',
                      style: AlphaType.body(12, color: AlphaColors.mist),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Material(
                    color: ready ? AlphaColors.white : AlphaColors.ghost,
                    borderRadius: BorderRadius.circular(14),
                    child: InkWell(
                      onTap: submitting ? null : onSubmit,
                      borderRadius: BorderRadius.circular(14),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 22,
                          vertical: 14,
                        ),
                        child: Text(
                          submitting ? 'SENDING' : 'SUBMIT',
                          style: AlphaType.mark(
                            12,
                            color: ready ? AlphaColors.black : AlphaColors.mist,
                            tracking: 1.4,
                          ),
                        ),
                      ),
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
