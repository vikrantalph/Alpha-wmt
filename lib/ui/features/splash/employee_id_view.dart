import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app_const.dart';
import '../../../data/firestore/app_const_directory.dart';
import '../../core/alpha_theme.dart';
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

/// Asks for the admin password. Returns null when the sheet is dismissed.
Future<String?> askAdminPassword(BuildContext context) {
  return showDialog<String>(
    context: context,
    barrierDismissible: false,
    builder: (context) => const _AdminPasswordDialog(),
  );
}

class _AdminPasswordDialog extends StatefulWidget {
  const _AdminPasswordDialog();

  @override
  State<_AdminPasswordDialog> createState() => _AdminPasswordDialogState();
}

class _AdminPasswordDialogState extends State<_AdminPasswordDialog> {
  final TextEditingController _password = TextEditingController();

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  void _submit() {
    final password = _password.text;
    if (password.isEmpty) return;
    Navigator.of(context).pop(password);
  }

  @override
  Widget build(BuildContext context) {
    final ready = _password.text.isNotEmpty;
    return Dialog(
      backgroundColor: AlphaColors.black,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: const BorderSide(color: AlphaColors.line),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(22, 22, 22, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('ADMIN PASSWORD', style: AlphaType.mark(12, tracking: 1.4)),
            const SizedBox(height: 14),
            TextField(
              controller: _password,
              autofocus: true,
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              textInputAction: TextInputAction.done,
              style: AlphaType.body(18, weight: FontWeight.w600),
              decoration: const InputDecoration(hintText: 'Password'),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 18),
            SizedBox(
              width: double.infinity,
              child: Material(
                color: ready ? AlphaColors.white : AlphaColors.ghost,
                borderRadius: BorderRadius.circular(16),
                child: InkWell(
                  onTap: ready ? _submit : null,
                  borderRadius: BorderRadius.circular(16),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: Text(
                      'CONTINUE',
                      textAlign: TextAlign.center,
                      style: AlphaType.mark(
                        12,
                        color: ready ? AlphaColors.black : AlphaColors.mute,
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

class _EmployeeIdViewState extends State<EmployeeIdView> {
  late final TextEditingController _code;
  bool _tooShort = false;
  bool _busy = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    _code = TextEditingController(text: widget.initialId ?? '');
    _code.addListener(() {
      setState(() {
        _tooShort = false;
        _message = null;
      });
    });
  }

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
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
    final blocked = await _adminPassword(code);
    if (!mounted) return;
    if (blocked != null) {
      setState(() {
        _busy = false;
        _message = blocked;
      });
      return;
    }
    final message = await widget.onSubmit(code);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _message = message;
    });
  }

  Future<String?> _adminPassword(String code) async {
    await AppConstDirectory.ensure();
    if (!mounted) return 'Sign in again.';
    if (!AppConst.isAdmin(code)) return null;
    if (AppConst.adminPassword.isEmpty) return 'Admin password is not set.';
    final password = await askAdminPassword(context);
    if (!mounted) return 'Sign in again.';
    if (password == null || password != AppConst.adminPassword) {
      return 'Wrong password.';
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final ready = _code.text.trim().length > 2;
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
                      'Who is punching in?',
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
