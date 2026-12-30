import 'package:alpha_wmt/app_const.dart';
import 'package:alpha_wmt/data/api/studio_api.dart';
import 'package:alpha_wmt/data/firestore/project_directory.dart';
import 'package:alpha_wmt/data/repositories/studio_repository.dart';
import 'package:alpha_wmt/ui/features/admin/project_access.dart';
import 'package:alpha_wmt/ui/session/session_controller.dart';
import 'package:flutter_test/flutter_test.dart';

const _project = ProjectRecord(
  id: 'p1',
  name: 'Launch',
  companyId: '',
  company: '',
  client: '',
  type: '',
  description: '',
  files: [],
  handledById: 'CS1',
  handledByName: 'Asha Rao',
);

StaffAccount _account(String id) => StaffAccount(
  employeeId: id,
  token: 'token',
  username: id,
  firstName: 'Test',
  lastName: id,
  email: '',
  mobile: '',
  punchedIn: false,
  attendanceVisible: true,
  superuser: false,
);

ProjectAccess _access(String id) {
  final repository = StudioRepository()..applyAccount(_account(id));
  return ProjectAccess(SessionController(repository: repository));
}

void main() {
  setUp(() {
    AppConst.adminIds = ['ADM'];
  });

  tearDown(() {
    AppConst.adminIds = const [];
  });

  test('an admin can delete project tasks and board tasks', () {
    expect(_access('ADM').canDeleteTask(_project), isTrue);
  });

  test('the person handling the project can delete like an admin', () {
    expect(_access('CS1').canDeleteTask(_project), isTrue);
    expect(_access('cs1').canDeleteTask(_project), isTrue);
  });

  test('other people cannot delete project tasks or board tasks', () {
    expect(_access('EMP9').canDeleteTask(_project), isFalse);
  });
}
