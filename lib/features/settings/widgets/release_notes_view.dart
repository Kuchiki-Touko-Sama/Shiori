import 'package:flutter/material.dart';

/// 轻量级更新日志 Markdown 排版渲染组件（不依赖第三方解析库）。
///
/// 负责清理发版说明中的冗余头部、HTML 注释与长对比链接，并将标题、列表、
/// 引用块、加粗、行内代码与链接文本整理为适合移动端弹窗阅读的 Material 3 排版。
class ReleaseNotesView extends StatelessWidget {
  const ReleaseNotesView({
    required this.notes,
    this.latestVersion,
    super.key,
  });

  final String notes;
  final String? latestVersion;

  @override
  Widget build(BuildContext context) {
    final blocks = parseReleaseNotesBlocks(
      notes,
      latestVersion: latestVersion,
    );
    if (blocks.isEmpty) {
      return Text(
        '暂无更新日志',
        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
          color: Theme.of(context).colorScheme.onSurfaceVariant,
          height: 1.45,
        ),
      );
    }

    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final bodyStyle =
        theme.textTheme.bodyMedium?.copyWith(
          fontSize: 13.5,
          color: scheme.onSurface,
          height: 1.5,
        ) ??
        TextStyle(fontSize: 13.5, color: scheme.onSurface, height: 1.5);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < blocks.length; i++) ...[
          if (i > 0) SizedBox(height: _gapBefore(blocks[i - 1], blocks[i])),
          _buildBlock(context, blocks[i], bodyStyle),
        ],
      ],
    );
  }

  double _gapBefore(ReleaseNoteBlock previous, ReleaseNoteBlock current) {
    if (current is ReleaseNoteHeadingBlock) {
      return 12;
    }
    if (previous is ReleaseNoteHeadingBlock) {
      return 6;
    }
    if (previous is ReleaseNoteListItemBlock &&
        current is ReleaseNoteListItemBlock) {
      return 5;
    }
    return 8;
  }

  Widget _buildBlock(
    BuildContext context,
    ReleaseNoteBlock block,
    TextStyle bodyStyle,
  ) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    switch (block) {
      case ReleaseNoteHeadingBlock():
        final headingStyle = theme.textTheme.titleSmall?.copyWith(
          fontSize: block.level <= 2 ? 14.5 : 13.5,
          fontWeight: FontWeight.w700,
          color: scheme.primary,
          height: 1.35,
          letterSpacing: 0.1,
        );
        return Padding(
          padding: const EdgeInsets.only(bottom: 1),
          child: Text.rich(
            _buildInlineTextSpan(
              context,
              block.text,
              baseStyle: headingStyle ?? bodyStyle,
            ),
          ),
        );

      case ReleaseNoteListItemBlock():
        final indent = (block.indentLevel * 12.0).clamp(0.0, 24.0);
        final isOrdered = block.marker != '•';
        final markerStyle = bodyStyle.copyWith(
          color: block.indentLevel == 0
              ? scheme.primary
              : scheme.onSurfaceVariant,
          fontWeight: FontWeight.w700,
        );
        return Padding(
          padding: EdgeInsets.only(left: indent),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: isOrdered ? 22 : 14,
                child: Text(block.marker, style: markerStyle),
              ),
              Expanded(
                child: Text.rich(
                  _buildInlineTextSpan(context, block.text, baseStyle: bodyStyle),
                ),
              ),
            ],
          ),
        );

      case ReleaseNoteQuoteBlock():
        return ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(10, 6, 8, 6),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHighest.withValues(alpha: 0.5),
              border: Border(
                left: BorderSide(color: scheme.primary, width: 3),
              ),
            ),
            child: Text.rich(
              _buildInlineTextSpan(
                context,
                block.text,
                baseStyle: bodyStyle.copyWith(color: scheme.onSurfaceVariant),
              ),
            ),
          ),
        );

      case ReleaseNoteParagraphBlock():
        return Text.rich(
          _buildInlineTextSpan(context, block.text, baseStyle: bodyStyle),
        );
    }
  }
}

/// 更新日志结构化块基类。
sealed class ReleaseNoteBlock {
  const ReleaseNoteBlock();
}

final class ReleaseNoteHeadingBlock extends ReleaseNoteBlock {
  const ReleaseNoteHeadingBlock({required this.level, required this.text});

  final int level;
  final String text;
}

final class ReleaseNoteListItemBlock extends ReleaseNoteBlock {
  const ReleaseNoteListItemBlock({
    required this.indentLevel,
    required this.marker,
    required this.text,
  });

  final int indentLevel;
  final String marker;
  final String text;
}

final class ReleaseNoteQuoteBlock extends ReleaseNoteBlock {
  const ReleaseNoteQuoteBlock({required this.text});

  final String text;
}

final class ReleaseNoteParagraphBlock extends ReleaseNoteBlock {
  const ReleaseNoteParagraphBlock({required this.text});

  final String text;
}

final RegExp _htmlCommentPattern = RegExp(r'<!--[\s\S]*?-->');
final RegExp _headingPattern = RegExp(r'^(#{1,6})\s+(.+?)\s*$');
final RegExp _unorderedListPattern = RegExp(r'^(\s*)[-*+•]\s+(.+?)\s*$');
final RegExp _orderedListPattern = RegExp(r'^(\s*)(\d+\.)\s+(.+?)\s*$');
final RegExp _quotePattern = RegExp(r'^>\s*(.*)$');
final RegExp _horizontalRulePattern = RegExp(r'^([-*_])\1{2,}\s*$');
final RegExp _linkDefPattern = RegExp(r'^\[[^\]]+\]:\s+\S+.*$');
final RegExp _compareLinePattern = RegExp(
  r'^\*{0,2}(?:Full Changelog|变更对比)\*{0,2}\s*[:：]\s*(?:\[[^\]]+\]\([^)]+\)|https?://\S+)\s*$',
  caseSensitive: false,
);
final RegExp _versionHeadingPattern = RegExp(
  r'^\[?v?(\d+\.\d+(?:\.\d+)?(?:[-+][0-9A-Za-z.-]+)?)\]?(?:\s*[-–—(].*)?$',
  caseSensitive: false,
);

/// 将原始 Release Notes Markdown 文本解析为结构化块列表。
List<ReleaseNoteBlock> parseReleaseNotesBlocks(
  String rawNotes, {
  String? latestVersion,
}) {
  final cleaned = rawNotes
      .replaceAll('\r\n', '\n')
      .replaceAll(_htmlCommentPattern, '')
      .trim();
  if (cleaned.isEmpty) {
    return const <ReleaseNoteBlock>[];
  }

  final normalizedTarget = latestVersion
      ?.trim()
      .replaceFirst(RegExp('^[vV]'), '')
      .toLowerCase();

  final blocks = <ReleaseNoteBlock>[];
  final paragraphBuffer = <String>[];

  void flushParagraph() {
    if (paragraphBuffer.isEmpty) return;
    blocks.add(ReleaseNoteParagraphBlock(text: paragraphBuffer.join('\n')));
    paragraphBuffer.clear();
  }

  final lines = cleaned.split('\n');
  for (var i = 0; i < lines.length; i++) {
    final rawLine = lines[i];
    final trimmed = rawLine.trim();

    if (trimmed.isEmpty) {
      flushParagraph();
      continue;
    }
    if (_horizontalRulePattern.hasMatch(trimmed) ||
        _linkDefPattern.hasMatch(trimmed) ||
        _compareLinePattern.hasMatch(trimmed)) {
      flushParagraph();
      continue;
    }

    final headingMatch = _headingPattern.matchAsPrefix(trimmed);
    if (headingMatch != null) {
      flushParagraph();
      final level = headingMatch.group(1)!.length;
      final title = headingMatch.group(2)!.trim();
      if (_shouldSkipLeadingVersionHeading(
        title,
        level: level,
        isFirstBlock: blocks.isEmpty,
        normalizedTarget: normalizedTarget,
      )) {
        continue;
      }
      blocks.add(ReleaseNoteHeadingBlock(level: level, text: title));
      continue;
    }

    final unorderedMatch = _unorderedListPattern.firstMatch(rawLine);
    if (unorderedMatch != null) {
      flushParagraph();
      final leadingSpaces = unorderedMatch.group(1)!.length;
      blocks.add(
        ReleaseNoteListItemBlock(
          indentLevel: leadingSpaces ~/ 2,
          marker: '•',
          text: unorderedMatch.group(2)!.trim(),
        ),
      );
      continue;
    }

    final orderedMatch = _orderedListPattern.firstMatch(rawLine);
    if (orderedMatch != null) {
      flushParagraph();
      final leadingSpaces = orderedMatch.group(1)!.length;
      blocks.add(
        ReleaseNoteListItemBlock(
          indentLevel: leadingSpaces ~/ 2,
          marker: orderedMatch.group(2)!,
          text: orderedMatch.group(3)!.trim(),
        ),
      );
      continue;
    }

    final quoteMatch = _quotePattern.matchAsPrefix(trimmed);
    if (quoteMatch != null) {
      flushParagraph();
      final quoteText = quoteMatch.group(1)!.trim();
      if (quoteText.isNotEmpty) {
        blocks.add(ReleaseNoteQuoteBlock(text: quoteText));
      }
      continue;
    }

    paragraphBuffer.add(trimmed);
  }

  flushParagraph();
  return blocks;
}

bool _shouldSkipLeadingVersionHeading(
  String title, {
  required int level,
  required bool isFirstBlock,
  required String? normalizedTarget,
}) {
  if (!isFirstBlock || level > 2) return false;
  final match = _versionHeadingPattern.firstMatch(title);
  if (match == null) return false;
  if (normalizedTarget == null || normalizedTarget.isEmpty) {
    return true;
  }
  return match.group(1)!.toLowerCase() == normalizedTarget;
}

TextSpan _buildInlineTextSpan(
  BuildContext context,
  String input, {
  required TextStyle baseStyle,
}) {
  final scheme = Theme.of(context).colorScheme;
  final spans = <InlineSpan>[];
  final plainBuffer = StringBuffer();

  void flushPlain() {
    if (plainBuffer.isEmpty) return;
    spans.add(TextSpan(text: plainBuffer.toString()));
    plainBuffer.clear();
  }

  var index = 0;
  while (index < input.length) {
    // 1. 转义字符 \* \_ \`
    if (input[index] == r'\' && index + 1 < input.length) {
      plainBuffer.write(input[index + 1]);
      index += 2;
      continue;
    }

    // 2. Markdown 链接 [文本](https://...)
    if (input[index] == '[') {
      final closeBracket = input.indexOf(']', index + 1);
      if (closeBracket != -1 &&
          closeBracket + 1 < input.length &&
          input[closeBracket + 1] == '(') {
        final closeParen = input.indexOf(')', closeBracket + 2);
        if (closeParen != -1) {
          final label = input.substring(index + 1, closeBracket);
          final target = input.substring(closeBracket + 2, closeParen).trim();
          if (target.startsWith('http://') || target.startsWith('https://')) {
            flushPlain();
            spans.add(
              TextSpan(
                text: label,
                style: baseStyle.copyWith(
                  color: scheme.primary,
                  fontWeight: FontWeight.w500,
                ),
              ),
            );
            index = closeParen + 1;
            continue;
          }
        }
      }
    }

    // 3. 行内代码 `code`
    if (input[index] == '`') {
      final endCode = input.indexOf('`', index + 1);
      if (endCode != -1 && endCode > index + 1) {
        flushPlain();
        final codeText = input.substring(index + 1, endCode);
        spans.add(
          TextSpan(
            text: codeText,
            style: baseStyle.copyWith(
              fontFamily: 'monospace',
              fontSize: (baseStyle.fontSize ?? 13.5) - 0.8,
              color: scheme.onSurface,
              backgroundColor: scheme.surfaceContainerHighest,
            ),
          ),
        );
        index = endCode + 1;
        continue;
      }
    }

    // 4. 加粗 **bold** 或 __bold__
    if (index + 1 < input.length &&
        ((input[index] == '*' && input[index + 1] == '*') ||
            (input[index] == '_' && input[index + 1] == '_'))) {
      final delimiter = input.substring(index, index + 2);
      final endBold = input.indexOf(delimiter, index + 2);
      if (endBold != -1 && endBold > index + 2) {
        flushPlain();
        final boldText = input.substring(index + 2, endBold);
        spans.add(
          TextSpan(
            text: boldText,
            style: baseStyle.copyWith(
              fontWeight: FontWeight.w600,
              color: scheme.onSurface,
            ),
          ),
        );
        index = endBold + 2;
        continue;
      }
    }

    plainBuffer.write(input[index]);
    index++;
  }

  flushPlain();
  if (spans.isEmpty) {
    return TextSpan(text: '', style: baseStyle);
  }
  return TextSpan(style: baseStyle, children: spans);
}
