import '../../../app_const.dart';
import '../../../data/firestore/project_directory.dart';
import '../../../data/firestore/project_task_directory.dart';
import '../../session/session_controller.dart';

/// Who can see and change projects.
class ProjectAccess {
  const ProjectAccess(this.session);

  final SessionController session;

  String get employeeId =>
      session.account?.employeeId.trim().toUpperCase() ?? '';

  String get department => session.department;

  String get employeeName {
    final name = session.account?.name.trim() ?? '';
    if (name.isNotEmpty) return name;
    final employee = session.employee.name.trim();
    return employee.isEmpty ? employeeId : employee;
  }

  bool get isAdmin => session.isAdmin;

  bool get isCreative => AppConst.isCreativeTeam(department);

  bool get isClientServicing => AppConst.isClientServicing(department);

  /// Admins, the creative team, and client servicing can add projects.
  bool get canCreate => isAdmin || isCreative || isClientServicing;

  bool handles(ProjectRecord project) {
    final id = project.handledById.trim().toUpperCase();
    return id.isNotEmpty && id == employeeId;
  }

  bool created(ProjectRecord project) {
    final id = project.createdById.trim().toUpperCase();
    return id.isNotEmpty && id == employeeId;
  }

  bool taggedOn(ProjectTask task) {
    return task.tags(employeeId: employeeId, department: department);
  }

  /// Admins and the creative team see every project.
  bool get seesEveryProject => isAdmin || isCreative;

  /// Inactive project tasks are shown only to an admin and the person
  /// handling the project.
  bool canSeeTask(ProjectRecord project, ProjectTask task) {
    if (task.active) return true;
    return isAdmin || handles(project);
  }

  bool canSeeProject(ProjectRecord project, List<ProjectTask> tasks) {
    if (seesEveryProject) return true;
    if (handles(project) || created(project)) return true;
    return tasks.any(
      (task) =>
          task.belongsTo(project) &&
          canSeeTask(project, task) &&
          taggedOn(task),
    );
  }

  /// Admins, the creative team, and the person handling the project can
  /// change it. Other tagged people can only view it.
  bool canEdit(ProjectRecord project) {
    return isAdmin || isCreative || handles(project);
  }

  /// Admins and the person handling the project can delete project tasks
  /// and task manager cards.
  bool canDeleteTask(ProjectRecord project) {
    return isAdmin || handles(project);
  }

  /// People who only view a project see the tasks they are tagged on.
  List<ProjectTask> visibleTasks(
    ProjectRecord project,
    List<ProjectTask> tasks,
  ) {
    final own = [
      for (final task in tasks)
        if (task.belongsTo(project) && canSeeTask(project, task)) task,
    ];
    if (canEdit(project) || seesEveryProject) return own;
    return [
      for (final task in own)
        if (taggedOn(task)) task,
    ];
  }
}
