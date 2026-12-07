import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shiori/data/models/exam.dart';
import 'package:shiori/features/exam/exam_controller.dart';
import 'package:shiori/shared/widgets/frosted_app_bar.dart';
import 'package:shiori/shared/widgets/session_status_banner.dart';

/// 考试安排页面（竖向时间轴样式）。
class ExamPage extends ConsumerWidget {
  const ExamPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(examControllerProvider);
    final scheme = Theme.of(context).colorScheme;
    final nextUpcomingIndex = state.exams.indexWhere((e) => !e.isFinished);

    return Scaffold(
      appBar: AppBar(
        flexibleSpace: frostedFlexibleSpace(context),
        title: const Text('考试安排'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: '刷新考试安排',
            onPressed: () {
              unawaited(
                ref
                    .read(examControllerProvider.notifier)
                    .loadExams(forceRefresh: true),
              );
            },
          ),
        ],
        bottom: state.isLoading
            ? const PreferredSize(
                preferredSize: Size.fromHeight(2),
                child: LinearProgressIndicator(),
              )
            : null,
      ),
      body: Column(
        children: [
          SessionStatusBanner(
            hasCachedData: state.exams.isNotEmpty,
            lastSyncedAt: state.lastSyncedAt,
          ),
          Expanded(
            child: RefreshIndicator(
              onRefresh: () => ref
                  .read(examControllerProvider.notifier)
                  .loadExams(forceRefresh: true),
              child: state.exams.isEmpty && !state.isLoading
                  ? _buildEmptyView(context, scheme)
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 112),
                      itemCount: state.exams.length + 1,
                      itemBuilder: (context, index) {
                        if (index == 0) {
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 16),
                            child: _ExamSummaryHeader(state: state),
                          );
                        }
                        final examIndex = index - 1;
                        final exam = state.exams[examIndex];
                        final nextExam = examIndex + 1 < state.exams.length
                            ? state.exams[examIndex + 1]
                            : null;
                        return _ExamTimelineTile(
                          exam: exam,
                          isFirst: examIndex == 0,
                          isLast: examIndex == state.exams.length - 1,
                          isNextUpcoming: examIndex == nextUpcomingIndex,
                          nextIsFinished: nextExam?.isFinished ?? true,
                        );
                      },
                    ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyView(BuildContext context, ColorScheme scheme) {
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        child: Container(
          constraints: BoxConstraints(minHeight: constraints.maxHeight),
          alignment: Alignment.center,
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.event_available_outlined,
                size: 64,
                color: scheme.outline,
              ),
              const SizedBox(height: 16),
              Text('暂无考试安排', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 8),
              Text(
                '教务系统暂未排布近期考试，下拉可重新获取',
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: scheme.onSurfaceVariant),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ExamSummaryHeader extends StatelessWidget {
  const _ExamSummaryHeader({required this.state});

  final ExamState state;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final total = state.exams.length;
    final upcoming = state.upcomingExams.length;
    final statusLabel = upcoming > 0 ? '$upcoming 场待考' : '全部已考完';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: scheme.outlineVariant.withValues(alpha: 0.45),
          width: 0.8,
        ),
      ),
      child: Row(
        children: [
          Icon(Icons.timeline_rounded, size: 18, color: scheme.primary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '考试时间轴 · 共 $total 场',
              style: theme.textTheme.titleSmall?.copyWith(
                color: scheme.onSurface,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: upcoming > 0
                  ? scheme.secondaryContainer
                  : scheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(
              statusLabel,
              style: theme.textTheme.labelSmall?.copyWith(
                color: upcoming > 0
                    ? scheme.onSecondaryContainer
                    : scheme.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ExamTimelineTile extends StatelessWidget {
  const _ExamTimelineTile({
    required this.exam,
    required this.isFirst,
    required this.isLast,
    required this.isNextUpcoming,
    required this.nextIsFinished,
  });

  final ExamItem exam;
  final bool isFirst;
  final bool isLast;
  final bool isNextUpcoming;
  final bool nextIsFinished;

  static const _weekdays = <String>['一', '二', '三', '四', '五', '六', '日'];
  static final RegExp _datePrefixRegex = RegExp(
    r'^\d{4}[-/年]\d{1,2}[-/月]\d{1,2}[日]?\s*(.+)$',
  );

  String _formatDateLabel() {
    final dt = exam.parsedDateTime;
    if (dt != null) {
      final weekday = _weekdays[(dt.weekday - 1).clamp(0, 6)];
      return '${dt.month}月${dt.day}日 · 周$weekday';
    }
    if (exam.examDate.trim().isNotEmpty) {
      return exam.examDate.trim();
    }
    return '时间待定';
  }

  String _formatTimeRange() {
    final raw = exam.examTime.trim();
    final match = _datePrefixRegex.firstMatch(raw);
    if (match != null) {
      final rest = match.group(1)?.trim() ?? '';
      if (rest.isNotEmpty) return rest;
    }
    return raw;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final days = exam.daysRemaining;
    final isFinished = exam.isFinished;
    final isToday = !isFinished && days == 0;

    final dateColor = isToday
        ? scheme.error
        : isNextUpcoming
        ? scheme.primary
        : isFinished
        ? scheme.onSurfaceVariant
        : scheme.onSurface;

    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _TimelineAxis(
            isFirst: isFirst,
            isLast: isLast,
            isFinished: isFinished,
            isToday: isToday,
            isNextUpcoming: isNextUpcoming,
            nextIsFinished: nextIsFinished,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(bottom: isLast ? 0 : 18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          _formatDateLabel(),
                          style: theme.textTheme.titleSmall?.copyWith(
                            color: dateColor,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      _buildCountdownBadge(theme, scheme, days),
                    ],
                  ),
                  const SizedBox(height: 8),
                  _buildExamCard(
                    context,
                    theme: theme,
                    scheme: scheme,
                    isFinished: isFinished,
                    isToday: isToday,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildExamCard(
    BuildContext context, {
    required ThemeData theme,
    required ColorScheme scheme,
    required bool isFinished,
    required bool isToday,
  }) {
    final borderColor = isToday
        ? scheme.error.withValues(alpha: 0.45)
        : isNextUpcoming
        ? scheme.primary.withValues(alpha: 0.45)
        : scheme.outlineVariant.withValues(alpha: isFinished ? 0.35 : 0.48);

    final cardColor = isFinished
        ? scheme.surfaceContainerLowest
        : scheme.surfaceContainerLow;

    final titleColor = isFinished ? scheme.onSurfaceVariant : scheme.onSurface;
    final iconColor = isFinished
        ? scheme.onSurfaceVariant.withValues(alpha: 0.75)
        : scheme.primary;

    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      shadowColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      color: cardColor,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: borderColor,
          width: (isToday || isNextUpcoming) ? 1.2 : 0.8,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(
                    exam.courseName,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: titleColor,
                    ),
                  ),
                ),
                if (exam.credit != null) ...[
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      '${exam.credit} 学分',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 10),
            _buildDetailRow(
              icon: Icons.access_time_rounded,
              text: _formatTimeRange(),
              iconColor: iconColor,
              textColor: scheme.onSurfaceVariant,
            ),
            const SizedBox(height: 6),
            _buildDetailRow(
              icon: Icons.location_on_outlined,
              text: exam.location.isNotEmpty ? exam.location : '考场待定',
              iconColor: iconColor,
              textColor: scheme.onSurfaceVariant,
            ),
            if (exam.seatNumber.isNotEmpty) ...[
              const SizedBox(height: 6),
              _buildDetailRow(
                icon: Icons.event_seat_outlined,
                text: '座位号：${exam.seatNumber} 号',
                iconColor: iconColor,
                textColor: scheme.onSurfaceVariant,
              ),
            ],
            const SizedBox(height: 6),
            _buildDetailRow(
              icon: Icons.assignment_outlined,
              text: exam.examType,
              iconColor: iconColor,
              textColor: scheme.onSurfaceVariant,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCountdownBadge(ThemeData theme, ColorScheme scheme, int? days) {
    if (exam.isFinished) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          '已考完',
          style: theme.textTheme.labelSmall?.copyWith(
            color: scheme.onSurfaceVariant,
            fontWeight: FontWeight.w500,
          ),
        ),
      );
    }

    if (days != null) {
      if (days == 0) {
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
            color: scheme.errorContainer,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Text(
            '今天开考',
            style: theme.textTheme.labelSmall?.copyWith(
              fontWeight: FontWeight.w600,
              color: scheme.onErrorContainer,
            ),
          ),
        );
      } else if (days > 0) {
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
            color: scheme.primaryContainer,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Text(
            '还有 $days 天',
            style: theme.textTheme.labelSmall?.copyWith(
              fontWeight: FontWeight.w600,
              color: scheme.onPrimaryContainer,
            ),
          ),
        );
      }
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: scheme.secondaryContainer,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        exam.examType,
        style: theme.textTheme.labelSmall?.copyWith(
          color: scheme.onSecondaryContainer,
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }

  Widget _buildDetailRow({
    required IconData icon,
    required String text,
    required Color iconColor,
    required Color textColor,
  }) {
    return Row(
      children: [
        Icon(icon, size: 16, color: iconColor),
        const SizedBox(width: 8),
        Expanded(
          child: Text(text, style: TextStyle(fontSize: 13, color: textColor)),
        ),
      ],
    );
  }
}

class _TimelineAxis extends StatelessWidget {
  const _TimelineAxis({
    required this.isFirst,
    required this.isLast,
    required this.isFinished,
    required this.isToday,
    required this.isNextUpcoming,
    required this.nextIsFinished,
  });

  final bool isFirst;
  final bool isLast;
  final bool isFinished;
  final bool isToday;
  final bool isNextUpcoming;
  final bool nextIsFinished;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final finishedLineColor = scheme.outlineVariant.withValues(alpha: 0.65);
    final activeLineColor = scheme.primary.withValues(alpha: 0.45);

    final topLineColor = isFinished ? finishedLineColor : activeLineColor;
    final bottomLineDecoration = (isFinished && !nextIsFinished)
        ? BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [finishedLineColor, activeLineColor],
            ),
          )
        : BoxDecoration(
            color: isFinished ? finishedLineColor : activeLineColor,
          );

    return SizedBox(
      width: 22,
      child: Column(
        children: [
          SizedBox(
            height: 3,
            child: isFirst
                ? null
                : Center(child: Container(width: 2, color: topLineColor)),
          ),
          _buildNode(scheme),
          Expanded(
            child: isLast
                ? const SizedBox.shrink()
                : Center(
                    child: Container(
                      width: 2,
                      decoration: bottomLineDecoration,
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildNode(ColorScheme scheme) {
    if (isFinished) {
      return Container(
        width: 20,
        height: 20,
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHighest,
          shape: BoxShape.circle,
          border: Border.all(color: scheme.outlineVariant, width: 1),
        ),
        child: Icon(
          Icons.check_rounded,
          size: 12,
          color: scheme.onSurfaceVariant,
        ),
      );
    }

    if (isToday) {
      return Container(
        width: 20,
        height: 20,
        decoration: BoxDecoration(
          color: scheme.errorContainer,
          shape: BoxShape.circle,
          border: Border.all(color: scheme.error, width: 1.5),
        ),
        child: Center(
          child: Container(
            width: 9,
            height: 9,
            decoration: BoxDecoration(
              color: scheme.error,
              shape: BoxShape.circle,
            ),
          ),
        ),
      );
    }

    if (isNextUpcoming) {
      return Container(
        width: 20,
        height: 20,
        decoration: BoxDecoration(
          color: scheme.primaryContainer,
          shape: BoxShape.circle,
          border: Border.all(color: scheme.primary, width: 1.5),
        ),
        child: Center(
          child: Container(
            width: 9,
            height: 9,
            decoration: BoxDecoration(
              color: scheme.primary,
              shape: BoxShape.circle,
            ),
          ),
        ),
      );
    }

    return Container(
      width: 20,
      height: 20,
      decoration: BoxDecoration(
        color: scheme.surface,
        shape: BoxShape.circle,
        border: Border.all(color: scheme.primary, width: 2),
      ),
      child: Center(
        child: Container(
          width: 6,
          height: 6,
          decoration: BoxDecoration(
            color: scheme.primary.withValues(alpha: 0.45),
            shape: BoxShape.circle,
          ),
        ),
      ),
    );
  }
}
