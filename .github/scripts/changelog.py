#!/usr/bin/env python3
"""CHANGELOG extraction and preparation helper for Shiori releases."""

from __future__ import annotations

import argparse
from dataclasses import dataclass
from datetime import date
import os
from pathlib import Path
import re
import subprocess
import sys
from typing import Iterable


_H2_RE = re.compile(r"^##(?!#)\s*(.+?)\s*$")
_H1_RE = re.compile(r"^#(?!#)\s*(.+?)\s*$")
_LINK_DEF_RE = re.compile(r"^\[[^\]]+\]:\s+\S+.*$")
_DATE_SUFFIX_RE = re.compile(
    r"^(?P<title>.+?)(?:\s*[-–—]\s*\d{4}-\d{2}-\d{2}|\s*\(\d{4}-\d{2}-\d{2}\))?\s*$"
)
_CONVENTIONAL_RE = re.compile(
    r"^(?P<type>[a-zA-Z]+)(?:\((?P<scope>[^)]+)\))?(?P<breaking>!)?\s*:\s*(?P<desc>.+)$"
)

_GROUP_ORDER = [
    ("feat", "新增功能"),
    ("fix", "问题修复"),
    ("perf", "性能优化"),
    ("style", "界面与体验优化"),
    ("refactor", "代码重构"),
    ("docs", "文档更新"),
    ("test", "测试与质量"),
    ("build", "构建与依赖"),
    ("ci", "工作流配置"),
    ("chore", "维护与杂项"),
    ("other", "其他变更"),
]

_TYPE_ALIASES = {
    "feature": "feat",
    "bugfix": "fix",
    "ui": "style",
    "doc": "docs",
    "tests": "test",
}


@dataclass(frozen=True)
class ChangelogSection:
    raw_heading: str
    normalized_key: str
    body: str


@dataclass(frozen=True)
class ParsedSemver:
    core: tuple[int, ...]
    pre_release: tuple[str, ...]

    @classmethod
    def parse(cls, raw: str) -> "ParsedSemver | None":
        cleaned = raw.strip()
        if cleaned.startswith(("v", "V")):
            cleaned = cleaned[1:]
        if not cleaned or not cleaned[0].isdigit():
            return None
        if "+" in cleaned:
            cleaned = cleaned.split("+", 1)[0]
        pre_part = ""
        if "-" in cleaned:
            cleaned, pre_part = cleaned.split("-", 1)
        core_segments: list[int] = []
        for seg in cleaned.split("."):
            if not seg.isdigit():
                return None
            core_segments.append(int(seg))
        pre_segments = tuple(pre_part.split(".")) if pre_part else ()
        return cls(core=tuple(core_segments), pre_release=pre_segments)

    @property
    def is_prerelease(self) -> bool:
        return bool(self.pre_release)

    def sort_key(self) -> tuple[object, ...]:
        padded_core = self.core + (0,) * max(0, 4 - len(self.core))
        pre_key: list[tuple[int, int | str]] = []
        for seg in self.pre_release:
            if seg.isdigit():
                pre_key.append((0, int(seg)))
            else:
                pre_key.append((1, seg))
        # Stable release (no pre-release) sorts higher than any pre-release.
        return (padded_core, 1 if not self.pre_release else 0, tuple(pre_key))


def normalize_tag_key(raw_title: str) -> str:
    """Normalize heading titles like `[v1.0.3] - 2026-12-07` -> `1.0.3`."""
    match = _DATE_SUFFIX_RE.match(raw_title.strip())
    title = match.group("title").strip() if match else raw_title.strip()
    if title.startswith("[") and "]" in title:
        title = title[1 : title.index("]")].strip()
    if title.lower() in {"unreleased", "未发布"}:
        return "unreleased"
    if title.startswith(("v", "V")) and len(title) > 1 and title[1].isdigit():
        title = title[1:]
    return title.lower()


def clean_section_body(lines: Iterable[str]) -> str:
    """Trim leading/trailing blank lines and Keep-a-Changelog link definitions."""
    raw_lines = list(lines)
    while raw_lines and (
        not raw_lines[-1].strip() or _LINK_DEF_RE.match(raw_lines[-1].strip())
    ):
        raw_lines.pop()
    while raw_lines and not raw_lines[0].strip():
        raw_lines.pop(0)
    # Remove trailing horizontal rules left before link definitions.
    while raw_lines and raw_lines[-1].strip() in {"---", "***", "___"}:
        raw_lines.pop()
        while raw_lines and not raw_lines[-1].strip():
            raw_lines.pop()
    return "\n".join(raw_lines).strip()


def parse_changelog_sections(markdown_text: str) -> list[ChangelogSection]:
    """Parse level-2 (`## `) sections from CHANGELOG.md."""
    sections: list[ChangelogSection] = []
    current_heading: str | None = None
    current_lines: list[str] = []

    for line in markdown_text.splitlines():
        h2_match = _H2_RE.match(line)
        if h2_match:
            if current_heading is not None:
                sections.append(
                    ChangelogSection(
                        raw_heading=current_heading,
                        normalized_key=normalize_tag_key(current_heading),
                        body=clean_section_body(current_lines),
                    )
                )
            current_heading = h2_match.group(1).strip()
            current_lines = []
            continue

        if current_heading is not None:
            if _H1_RE.match(line):
                break
            current_lines.append(line)

    if current_heading is not None:
        sections.append(
            ChangelogSection(
                raw_heading=current_heading,
                normalized_key=normalize_tag_key(current_heading),
                body=clean_section_body(current_lines),
            )
        )
    return sections


def _run_git(args: list[str], cwd: Path | None = None) -> str:
    completed = subprocess.run(
        ["git", *args],
        cwd=str(cwd) if cwd else None,
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
        check=True,
    )
    return completed.stdout


def find_previous_tag(
    current_tag: str,
    target_ref: str = "HEAD",
    cwd: Path | None = None,
) -> str | None:
    """Find the most recent reachable SemVer tag strictly preceding current_tag."""
    try:
        output = _run_git(["tag", "--merged", target_ref], cwd=cwd)
    except subprocess.CalledProcessError:
        return None

    current_key = normalize_tag_key(current_tag)
    current_semver = ParsedSemver.parse(current_tag)
    current_is_pre = current_semver.is_prerelease if current_semver else ("-" in current_key)

    candidates: list[tuple[ParsedSemver, str]] = []
    for line in output.splitlines():
        tag = line.strip()
        if not tag:
            continue
        if normalize_tag_key(tag) == current_key:
            continue
        semver = ParsedSemver.parse(tag)
        if semver is None:
            continue
        if current_semver and semver.sort_key() > current_semver.sort_key():
            continue
        if not current_is_pre and semver.is_prerelease:
            continue
        candidates.append((semver, tag))

    if not candidates:
        return None
    candidates.sort(key=lambda item: item[0].sort_key(), reverse=True)
    return candidates[0][1]


def collect_commits(
    prev_tag: str | None,
    target_ref: str = "HEAD",
    cwd: Path | None = None,
) -> list[str]:
    """Collect commit subject lines in `<prev_tag>..<target_ref>`."""
    rev_range = f"{prev_tag}..{target_ref}" if prev_tag else target_ref
    try:
        output = _run_git(["log", rev_range, "--format=%s"], cwd=cwd)
    except subprocess.CalledProcessError:
        return []
    return [line.strip() for line in output.splitlines() if line.strip()]


def parse_commit_entries(subjects: Iterable[str]) -> dict[str, list[str]]:
    """Group commit subjects (including `;`-separated multi-commits) by category."""
    grouped: dict[str, list[str]] = {}

    for raw_subject in subjects:
        subject = raw_subject.strip()
        if not subject or "[skip release]" in subject.lower():
            continue
        if subject.startswith("Merge "):
            continue

        parts = [part.strip() for part in subject.split(";") if part.strip()]
        # Only split on `;` when additional parts also look like conventional commits.
        if len(parts) > 1 and all(_CONVENTIONAL_RE.match(p) for p in parts):
            segments = parts
        else:
            segments = [subject]

        for segment in segments:
            match = _CONVENTIONAL_RE.match(segment)
            if not match:
                grouped.setdefault("other", []).append(f"- {segment}")
                continue

            raw_type = match.group("type").lower()
            commit_type = _TYPE_ALIASES.get(raw_type, raw_type)
            if commit_type not in dict(_GROUP_ORDER):
                commit_type = "other"

            scope = (match.group("scope") or "").strip()
            desc = match.group("desc").strip()
            if scope.lower() == "release" and commit_type == "chore":
                continue

            prefix = f"**{scope}**：" if scope else ""
            breaking_tag = "[破坏性变更] " if match.group("breaking") else ""
            grouped.setdefault(commit_type, []).append(f"- {breaking_tag}{prefix}{desc}")

    return grouped


def format_grouped_commits(
    grouped: dict[str, list[str]],
    *,
    include_maintenance: bool = True,
) -> str:
    """Render grouped commit entries as Chinese Markdown subsections."""
    maintenance_types = {"docs", "test", "build", "ci", "chore"}
    has_primary = any(
        grouped.get(k) for k, _ in _GROUP_ORDER if k not in maintenance_types
    )

    sections: list[str] = []
    for key, title in _GROUP_ORDER:
        entries = grouped.get(key)
        if not entries:
            continue
        if not include_maintenance and has_primary and key in maintenance_types:
            continue
        sections.append(f"### {title}\n" + "\n".join(entries))
    return "\n\n".join(sections).strip()


def collect_assets_summary(
    assets_dir: Path | None,
    cert_sha256: str = "",
) -> str:
    """Summarize APK file size and SHA-256 checksum from release_assets."""
    if assets_dir is None or not assets_dir.is_dir():
        return ""

    apk_files = sorted(assets_dir.glob("*.apk"))
    if not apk_files:
        return ""

    lines: list[str] = ["### 安装包与校验"]
    for apk in apk_files:
        size_mb = apk.stat().st_size / (1024 * 1024)
        lines.append(f"- 安装包：`{apk.name}`（{size_mb:.2f} MB）")

        sha_file = Path(f"{apk}.sha256")
        if sha_file.is_file():
            sha_text = sha_file.read_text(encoding="utf-8", errors="replace").strip()
            digest = sha_text.split()[0] if sha_text else ""
            if digest:
                lines.append(f"- APK SHA-256：`{digest}`")

    cleaned_cert = cert_sha256.strip()
    if cleaned_cert:
        lines.append(f"- 签名证书 SHA-256：`{cleaned_cert}`")

    return "\n".join(lines)


def _warn(message: str) -> None:
    if os.environ.get("GITHUB_ACTIONS", "").lower() == "true":
        print(f"::warning::{message}", file=sys.stderr)
    else:
        print(f"WARNING: {message}", file=sys.stderr)


def extract_release_notes(
    *,
    changelog_path: Path,
    tag: str,
    target_ref: str = "HEAD",
    assets_dir: Path | None = None,
    repo: str = "",
    cert_sha256: str = "",
    strict: bool = False,
    cwd: Path | None = None,
) -> str:
    """Extract release notes for `tag` from CHANGELOG.md with resilient fallbacks."""
    sections: list[ChangelogSection] = []
    if changelog_path.is_file():
        sections = parse_changelog_sections(
            changelog_path.read_text(encoding="utf-8", errors="replace")
        )

    target_key = normalize_tag_key(tag)
    matched = next(
        (sec for sec in sections if sec.normalized_key == target_key and sec.body),
        None,
    )

    prev_tag = find_previous_tag(tag, target_ref=target_ref, cwd=cwd)

    if matched is not None:
        notes_body = matched.body
    else:
        if strict:
            raise ValueError(
                f"Version '{tag}' was not found (or is empty) in {changelog_path}."
            )

        unreleased = next(
            (sec for sec in sections if sec.normalized_key == "unreleased" and sec.body),
            None,
        )
        if unreleased is not None:
            _warn(
                f"CHANGELOG.md 中未找到 {tag} 章节，已回退使用 [Unreleased] 内容。"
            )
            notes_body = unreleased.body
        else:
            _warn(
                f"CHANGELOG.md 中未找到 {tag} 或 [Unreleased] 内容，已回退从 git log 生成变更摘要。"
            )
            subjects = collect_commits(prev_tag, target_ref=target_ref, cwd=cwd)
            grouped = parse_commit_entries(subjects)
            notes_body = format_grouped_commits(grouped)
            if not notes_body:
                notes_body = "### 版本更新\n- 常规构建与版本发布"

    parts = [notes_body]
    assets_summary = collect_assets_summary(assets_dir, cert_sha256=cert_sha256)
    if assets_summary:
        parts.append(assets_summary)

    if repo and prev_tag:
        compare_url = f"https://github.com/{repo}/compare/{prev_tag}...{tag}"
        parts.append(f"**变更对比**：[{prev_tag}...{tag}]({compare_url})")

    return "\n\n".join(part for part in parts if part).strip() + "\n"


def prepare_changelog_entry(
    *,
    changelog_path: Path,
    tag: str,
    release_date: str | None = None,
    target_ref: str = "HEAD",
    write: bool = False,
    cwd: Path | None = None,
) -> str:
    """Draft or insert a new version entry in CHANGELOG.md from git commits."""
    normalized_tag = tag if tag.startswith(("v", "V")) else f"v{tag}"
    date_str = release_date or date.today().isoformat()

    existing_text = (
        changelog_path.read_text(encoding="utf-8", errors="replace")
        if changelog_path.is_file()
        else "# 更新日志 (Changelog)\n\n## [Unreleased]\n"
    )
    sections = parse_changelog_sections(existing_text)
    target_key = normalize_tag_key(normalized_tag)
    if any(sec.normalized_key == target_key for sec in sections):
        raise ValueError(f"{changelog_path} 已包含 {normalized_tag} 章节。")

    unreleased = next(
        (sec for sec in sections if sec.normalized_key == "unreleased" and sec.body),
        None,
    )
    prev_tag = find_previous_tag(normalized_tag, target_ref=target_ref, cwd=cwd)
    subjects = collect_commits(prev_tag, target_ref=target_ref, cwd=cwd)
    generated_body = format_grouped_commits(
        parse_commit_entries(subjects),
        include_maintenance=True,
    )

    body_parts: list[str] = []
    if unreleased is not None:
        body_parts.append(unreleased.body)
    if generated_body and generated_body not in (unreleased.body if unreleased else ""):
        body_parts.append(generated_body)
    if not body_parts:
        body_parts.append("### 其他变更\n- 版本维护与发布")

    new_section = f"## [{normalized_tag}] - {date_str}\n\n" + "\n\n".join(body_parts)

    if write:
        lines = existing_text.splitlines()
        unreleased_idx = next(
            (
                idx
                for idx, line in enumerate(lines)
                if (m := _H2_RE.match(line)) and normalize_tag_key(m.group(1)) == "unreleased"
            ),
            None,
        )
        if unreleased_idx is not None:
            next_h2 = next(
                (
                    idx
                    for idx in range(unreleased_idx + 1, len(lines))
                    if _H2_RE.match(lines[idx]) or _H1_RE.match(lines[idx])
                ),
                len(lines),
            )
            updated_lines = (
                lines[: unreleased_idx + 1]
                + ["", new_section, ""]
                + lines[next_h2:]
            )
        else:
            first_h2 = next(
                (idx for idx, line in enumerate(lines) if _H2_RE.match(line)),
                len(lines),
            )
            updated_lines = (
                lines[:first_h2]
                + ["## [Unreleased]", "", new_section, ""]
                + lines[first_h2:]
            )
        content = "\n".join(updated_lines).rstrip() + "\n"
        changelog_path.write_text(content, encoding="utf-8")

    return new_section + "\n"


def _configure_stdio() -> None:
    for stream in (sys.stdout, sys.stderr):
        if hasattr(stream, "reconfigure"):
            stream.reconfigure(encoding="utf-8", errors="replace")


def main(argv: list[str] | None = None) -> int:
    _configure_stdio()
    parser = argparse.ArgumentParser(description="Shiori CHANGELOG helper")
    subparsers = parser.add_subparsers(dest="command", required=True)

    extract_parser = subparsers.add_parser(
        "extract",
        help="Extract release notes for a version tag from CHANGELOG.md",
    )
    extract_parser.add_argument("--changelog", default="CHANGELOG.md")
    extract_parser.add_argument("--tag", required=True)
    extract_parser.add_argument("--target-ref", default="HEAD")
    extract_parser.add_argument("--assets-dir", default="")
    extract_parser.add_argument("--repo", default="")
    extract_parser.add_argument("--cert-sha256", default="")
    extract_parser.add_argument("--output", default="")
    extract_parser.add_argument("--strict", action="store_true")

    prepare_parser = subparsers.add_parser(
        "prepare",
        help="Draft or insert a new version section in CHANGELOG.md from git commits",
    )
    prepare_parser.add_argument("--changelog", default="CHANGELOG.md")
    prepare_parser.add_argument("--tag", required=True)
    prepare_parser.add_argument("--target-ref", default="HEAD")
    prepare_parser.add_argument("--date", default="")
    prepare_parser.add_argument("--write", action="store_true")

    args = parser.parse_args(argv)

    try:
        if args.command == "extract":
            result = extract_release_notes(
                changelog_path=Path(args.changelog),
                tag=args.tag,
                target_ref=args.target_ref,
                assets_dir=Path(args.assets_dir) if args.assets_dir else None,
                repo=args.repo,
                cert_sha256=args.cert_sha256,
                strict=args.strict,
            )
            if args.output:
                out_path = Path(args.output)
                out_path.parent.mkdir(parents=True, exist_ok=True)
                out_path.write_text(result, encoding="utf-8")
            else:
                print(result, end="")
            return 0

        if args.command == "prepare":
            result = prepare_changelog_entry(
                changelog_path=Path(args.changelog),
                tag=args.tag,
                release_date=args.date or None,
                target_ref=args.target_ref,
                write=args.write,
            )
            print(result, end="")
            return 0
    except ValueError as err:
        print(f"ERROR: {err}", file=sys.stderr)
        return 1

    return 1


if __name__ == "__main__":
    raise SystemExit(main())
