import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app_const.dart';
import '../../../data/firestore/app_const_directory.dart';
import '../../core/alpha_theme.dart';
import '../../core/view_refresh.dart';
import '../../core/widgets/brand_logo.dart';

class _UpperCaseTextFormatter extends TextInputFormatter {
  const _UpperCaseTextFormatter();

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    return newValue.copyWith(
      text: newValue.text.toUpperCase(),
      selection: newValue.selection,
    );
  }
}

class EmployeeIdView extends StatefulWidget {
  const EmployeeIdView({super.key, required this.onSubmit, this.initialId});

  final Future<String?> Function(String code) onSubmit;
  final String? initialId;

  @override
  State<EmployeeIdView> createState() => _EmployeeIdViewState();
}

class _EmployeeIdViewState extends State<EmployeeIdView> with ReloadOnRefresh {
  late final TextEditingController _code;
  final TextEditingController _password = TextEditingController();
  final FocusNode _passwordFocus = FocusNode();

  /// The admin ID the password field is showing for.
  String? _passwordFor;
  bool _tooShort = false;
  bool _busy = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    _code = TextEditingController(text: widget.initialId ?? '');
    _code.addListener(() {
      if (_passwordFor != null && _code.text.trim() != _passwordFor) {
        _hidePassword();
      }
      setState(() {
        _tooShort = false;
        _message = null;
      });
    });
  }

  @override
  void dispose() {
    _code.dispose();
    _password.dispose();
    _passwordFocus.dispose();
    super.dispose();
  }

  @override
  Future<void> reloadView() async {
    await AppConstDirectory.ensure();
    if (mounted) setState(() {});
  }

  void _hidePassword() {
    _passwordFor = null;
    _password.clear();
  }

  Future<void> _continue() async {
    if (_busy) return;
    final code = _code.text.trim();
    if (code.length <= 2) {
      setState(() {
        _tooShort = true;
        _message = null;
      });
      return;
    }
    setState(() {
      _busy = true;
      _tooShort = false;
      _message = null;
    });
    final allowed = await _checkAdmin(code);
    if (!mounted || !allowed) return;
    final message = await widget.onSubmit(code);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _message = message;
    });
  }

  /// True when [code] may sign in. Admins first get a password field.
  Future<bool> _checkAdmin(String code) async {
    await AppConstDirectory.ensure();
    if (!mounted) return false;
    String? problem;
    var ask = false;
    if (_code.text.trim() != code) {
      // The ID was edited while settings were loading.
      setState(() => _busy = false);
      return false;
    }
    if (!AppConst.isAdmin(code)) {
      if (_passwordFor != null) setState(_hidePassword);
      return true;
    }
    if (AppConst.adminPassword.isEmpty) {
      _hidePassword();
      problem = 'Admin password is not set.';
    } else if (_passwordFor != code) {
      _password.clear();
      _passwordFor = code;
      ask = true;
    } else if (_password.text != AppConst.adminPassword) {
      problem = 'Wrong password.';
      ask = true;
    } else {
      return true;
    }
    setState(() {
      _busy = false;
      _message = problem;
    });
    if (ask) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _passwordFor != null) _passwordFocus.requestFocus();
      });
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final asking = _passwordFor != null;
    final ready =
        _code.text.trim().length > 2 && (!asking || _password.text.isNotEmpty);
    final desktop =
        defaultTargetPlatform == TargetPlatform.macOS ||
        defaultTargetPlatform == TargetPlatform.windows;
    return Material(
      color: AlphaColors.black,
      child: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(28, 24, 28, 28),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const BrandLogo(size: 54),
                  const SizedBox(height: 28),
                  Text(
                    'EMPLOYEE ID',
                    style: AlphaType.mark(
                      11,
                      color: AlphaColors.mist,
                      tracking: 2,
                    ),
                  ),
                  const SizedBox(height: 8),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      desktop ? 'Who is signing in?' : 'Who is punching in?',
                      style: AlphaType.display(40),
                    ),
                  ),
                  const SizedBox(height: 22),
                  TextField(
                    controller: _code,
                    autofocus: true,
                    keyboardType: TextInputType.visiblePassword,
                    textCapitalization: TextCapitalization.characters,
                    autocorrect: false,
                    enableSuggestions: false,
                    inputFormatters: const [_UpperCaseTextFormatter()],
                    textInputAction: TextInputAction.done,
                    style: AlphaType.body(22, weight: FontWeight.w600),
                    decoration: const InputDecoration(hintText: 'ID'),
                  ),
                  if (asking) ...[
                    const SizedBox(height: 22),
                    Text(
                      'ADMIN PASSWORD',
                      style: AlphaType.mark(
                        11,
                        color: AlphaColors.mist,
                        tracking: 2,
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _password,
                      focusNode: _passwordFocus,
                      obscureText: true,
                      autocorrect: false,
                      enableSuggestions: false,
                      textInputAction: TextInputAction.done,
                      style: AlphaType.body(22, weight: FontWeight.w600),
                      decoration: const InputDecoration(hintText: 'Password'),
                      onChanged: (_) => setState(() => _message = null),
                      onSubmitted: (_) {
                        if (_password.text.isNotEmpty) _continue();
                      },
                    ),
                  ],
                  if (_tooShort || _message != null) ...[
                    const SizedBox(height: 10),
                    Text(
                      _tooShort
                          ? 'Employee ID must be longer than 2 characters.'
                          : _message!,
                      style: AlphaType.body(14, color: AlphaColors.mist),
                    ),
                  ],
                  const SizedBox(height: 22),
                  SizedBox(
                    width: double.infinity,
                    child: Material(
                      color: ready ? AlphaColors.white : AlphaColors.ghost,
                      borderRadius: BorderRadius.circular(16),
                      child: InkWell(
                        onTap: ready && !_busy ? _continue : null,
                        borderRadius: BorderRadius.circular(16),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 16),
                          child: Text(
                            _busy ? 'CHECKING' : 'CONTINUE',
                            textAlign: TextAlign.center,
                            style: AlphaType.mark(
                              12,
                              color: ready
                                  ? AlphaColors.black
                                  : AlphaColors.mute,
                              tracking: 1.6,
                            ),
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
      ),
    );
  }
}
