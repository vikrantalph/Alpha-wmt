import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../../domain/models/workforce.dart';
import '../../core/alpha_theme.dart';

/// One card on the task board.
class TaskBoardItem {
  const TaskBoardItem({
    required this.key,
    required this.task,
    required this.onTap,
    this.person = '',
    this.canMove = true,
  });

  final String key;
  final WorkTask task;
  final VoidCallback onTap;
  final String person;
  final bool canMove;
}

/// Status columns. A card can be dragged from one column into another.
class TaskBoard extends StatelessWidget {
  const TaskBoard({
    super.key,
    required this.items,
    required this.onMove,
    this.height = 520,
  });

  final List<TaskBoardItem> items;
  final void Function(TaskBoardItem item, TaskStatus status) onMove;
  final double height;

  bool get _touch {
    return defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS;
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final count = TaskStatus.values.length;
          final available = (constraints.maxWidth - 10 * (count - 1)) / count;
          final width = available < 230 ? 230.0 : available;
          return ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: count,
            separatorBuilder: (_, _) => const SizedBox(width: 10),
            itemBuilder: (context, index) {
              final status = TaskStatus.values[index];
              final column = [
                for (final item in items)
                  if (item.task.boardStatus == status) item,
              ];
              return SizedBox(
                width: width,
                child: _Column(
                  status: status,
                  items: column,
                  touch: _touch,
                  onMove: onMove,
                ),
              );
            },
          );
        },
      ),
    );
  }
}

class _Column extends StatelessWidget {
  const _Column({
    required this.status,
    required this.items,
    required this.touch,
    required this.onMove,
  });

  final TaskStatus status;
  final List<TaskBoardItem> items;
  final bool touch;
  final void Function(TaskBoardItem item, TaskStatus status) onMove;

  @override
  Widget build(BuildContext context) {
    return DragTarget<TaskBoardItem>(
      onWillAcceptWithDetails: (details) =>
          details.data.canMove && details.data.task.boardStatus != status,
      onAcceptWithDetails: (details) => onMove(details.data, status),
      builder: (context, candidates, rejected) {
        final hovering = candidates.isNotEmpty;
        return AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          decoration: BoxDecoration(
            color: hovering ? AlphaColors.ink : AlphaColors.panel,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: hovering ? AlphaColors.white : AlphaColors.line,
              width: hovering ? 1.5 : 1,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
                child: Row(
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: _statusColor(status),
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        taskStatusLabel(status).toUpperCase(),
                        style: AlphaType.mark(
                          11,
                          color: AlphaColors.mist,
                          tracking: 1.4,
                        ),
                      ),
                    ),
                    Text(
                      '${items.length}',
                      style: AlphaType.figures(12, color: AlphaColors.mute),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: items.isEmpty
                    ? Center(
                        child: Text(
                          hovering ? 'Drop here' : 'No tasks',
                          style: AlphaType.body(13, color: AlphaColors.mute),
                        ),
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.fromLTRB(8, 2, 8, 10),
                        itemCount: items.length,
                        itemBuilder: (context, index) {
                          final item = items[index];
                          final card = _BoardCard(item: item);
                          if (!item.canMove) return card;
                          final feedback = Material(
                            color: Colors.transparent,
                            child: SizedBox(
                              width: 220,
                              child: Opacity(opacity: 0.92, child: card),
                            ),
                          );
                          final ghost = Opacity(opacity: 0.3, child: card);
                          if (touch) {
                            return LongPressDraggable<TaskBoardItem>(
                              data: item,
                              feedback: feedback,
                              childWhenDragging: ghost,
                              child: card,
                            );
                          }
                          return Draggable<TaskBoardItem>(
                            data: item,
                            feedback: feedback,
                            childWhenDragging: ghost,
                            child: card,
                          );
                        },
                      ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _BoardCard extends StatelessWidget {
  const _BoardCard({required this.item});

  final TaskBoardItem item;

  @override
  Widget build(BuildContext context) {
    final task = item.task;
    final project = task.project?.trim() ?? '';
    final person = item.person.trim();
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: AlphaColors.black,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(
            color: task.priority == TaskPriority.high && !task.done
                ? AlphaColors.warning.withValues(alpha: 0.5)
                : AlphaColors.line,
          ),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: item.onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 11, 12, 11),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Text(
                        task.title,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style:
                            AlphaType.body(
                              14,
                              weight: FontWeight.w700,
                              color: task.done
                                  ? AlphaColors.mute
                                  : AlphaColors.white,
                            ).copyWith(
                              decoration: task.done
                                  ? TextDecoration.lineThrough
                                  : TextDecoration.none,
                              decorationColor: AlphaColors.mute,
                            ),
                      ),
                    ),
                    if (item.canMove) ...[
                      const SizedBox(width: 6),
                      const Icon(
                        Icons.drag_indicator,
                        size: 16,
                        color: AlphaColors.ghost,
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    if (person.isNotEmpty) _Tag(label: person),
                    _Tag(
                      label: priorityLabel(task.priority),
                      dot: switch (task.priority) {
                        TaskPriority.high => AlphaColors.warning,
                        TaskPriority.normal => AlphaColors.mist,
                        TaskPriority.low => AlphaColors.ghost,
                      },
                    ),
                    if (project.isNotEmpty) _Tag(label: project),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Tag extends StatelessWidget {
  const _Tag({required this.label, this.dot});

  final String label;
  final Color? dot;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: AlphaColors.ink,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: AlphaColors.line),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (dot != null) ...[
            Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
            ),
            const SizedBox(width: 5),
          ],
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 130),
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AlphaType.body(11, color: AlphaColors.mist),
            ),
          ),
        ],
      ),
    );
  }
}

Color _statusColor(TaskStatus status) {
  return switch (status) {
    TaskStatus.open => AlphaColors.mist,
    TaskStatus.inProgress => const Color(0xFF6EA8FE),
    TaskStatus.testing => AlphaColors.warning,
    TaskStatus.product => const Color(0xFFB69CFF),
    TaskStatus.done => AlphaColors.white,
  };
}

/// Status choices for a task detail screen.
class TaskStatusPicker extends StatelessWidget {
  const TaskStatusPicker({
    super.key,
    required this.status,
    required this.onSelected,
  });

  final TaskStatus status;
  final ValueChanged<TaskStatus> onSelected;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'STATUS',
          style: AlphaType.mark(10, color: AlphaColors.mist, tracking: 1.4),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final value in TaskStatus.values)
              GestureDetector(
                onTap: () => onSelected(value),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 140),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: value == status
                        ? AlphaColors.white
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: value == status
                          ? AlphaColors.white
                          : AlphaColors.line,
                    ),
                  ),
                  child: Text(
                    taskStatusLabel(value),
                    style: AlphaType.body(
                      13,
                      weight: FontWeight.w700,
                      color: value == status
                          ? AlphaColors.black
                          : AlphaColors.mist,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}
