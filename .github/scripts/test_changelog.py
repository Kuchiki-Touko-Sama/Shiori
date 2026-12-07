#!/usr/bin/env python3
"""Unit tests for .github/scripts/changelog.py."""

from __future__ import annotations

import hashlib
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

SCRIPTS_DIR = Path(__file__).resolve().parent
if str(SCRIPTS_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPTS_DIR))

import changelog  # noqa: E402


SAMPLE_CHANGELOG = """# 更新日志 (Changelog)

## [Unreleased]

### 新增功能
- **课表**：支持长按快捷复制教室名称

## [v1.0.3] - 2026-12-07

### 界面与体验优化
- **考试安排**：改版为竖向时间轴布局

## [1.0.2] (2026-12-07)

### 问题修复
- 修正关于板块布局

---

## v1.0.1

### 新增功能
- 初始自动发布版本

[Unreleased]: https://github.com/Kuchiki-Touko-Sama/Shiori/compare/v1.0.3...HEAD
[v1.0.3]: https://github.com/Kuchiki-Touko-Sama/Shiori/compare/v1.0.2...v1.0.3
"""


class ChangelogTests(unittest.TestCase):
    def test_parse_flexible_version_headings_and_strip_link_defs(self) -> None:
        sections = changelog.parse_changelog_sections(SAMPLE_CHANGELOG)
        keys = [s.normalized_key for s in sections]
        self.assertEqual(keys, ["unreleased", "1.0.3", "1.0.2", "1.0.1"])

        v101 = sections[3]
        self.assertNotIn("[Unreleased]:", v101.body)
        self.assertIn("初始自动发布版本", v101.body)

        v102 = sections[2]
        self.assertNotIn("---", v102.body)
        self.assertIn("修正关于板块布局", v102.body)

    def test_extract_matched_version_with_assets_and_compare_link(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            cl_path = root / "CHANGELOG.md"
            cl_path.write_text(SAMPLE_CHANGELOG, encoding="utf-8")

            assets = root / "release_assets"
            assets.mkdir()
            apk = assets / "Shiori-v1.0.3-arm64-v8a.apk"
            apk_bytes = b"dummy-apk-payload" * 1024
            apk.write_bytes(apk_bytes)
            digest = hashlib.sha256(apk_bytes).hexdigest()
            Path(f"{apk}.sha256").write_text(f"{digest}  {apk.name}\n", encoding="utf-8")

            with patch.object(changelog, "find_previous_tag", return_value="v1.0.2"):
                notes = changelog.extract_release_notes(
                    changelog_path=cl_path,
                    tag="v1.0.3",
                    assets_dir=assets,
                    repo="Kuchiki-Touko-Sama/Shiori",
                    cert_sha256="2A:22:21:07",
                )

            self.assertIn("### 界面与体验优化", notes)
            self.assertIn("改版为竖向时间轴布局", notes)
            self.assertNotIn("修正关于板块布局", notes)
            self.assertIn("Shiori-v1.0.3-arm64-v8a.apk", notes)
            self.assertIn(digest, notes)
            self.assertIn("2A:22:21:07", notes)
            self.assertIn(
                "https://github.com/Kuchiki-Touko-Sama/Shiori/compare/v1.0.2...v1.0.3",
                notes,
            )

    def test_extract_falls_back_to_unreleased_then_git_log(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            cl_path = root / "CHANGELOG.md"
            cl_path.write_text(SAMPLE_CHANGELOG, encoding="utf-8")

            with patch.object(changelog, "find_previous_tag", return_value="v1.0.3"):
                notes = changelog.extract_release_notes(
                    changelog_path=cl_path,
                    tag="v1.0.4",
                )
            self.assertIn("支持长按快捷复制教室名称", notes)

            # Strict mode raises when tag is missing.
            with self.assertRaises(ValueError):
                changelog.extract_release_notes(
                    changelog_path=cl_path,
                    tag="v1.0.4",
                    strict=True,
                )

            # Empty Unreleased triggers git log fallback.
            cl_path.write_text("## [Unreleased]\n\n## [v1.0.3]\n- x\n", encoding="utf-8")
            with (
                patch.object(changelog, "find_previous_tag", return_value="v1.0.3"),
                patch.object(
                    changelog,
                    "collect_commits",
                    return_value=[
                        "feat(gpa): 支持导出成绩单",
                        "fix:login_fix",
                        "fix(auth): 修复重连; style(nav): 压缩底栏高度",
                    ],
                ),
            ):
                fallback_notes = changelog.extract_release_notes(
                    changelog_path=cl_path,
                    tag="v1.0.4",
                )
            self.assertIn("### 新增功能", fallback_notes)
            self.assertIn("**gpa**：支持导出成绩单", fallback_notes)
            self.assertIn("### 问题修复", fallback_notes)
            self.assertIn("- login_fix", fallback_notes)
            self.assertIn("### 界面与体验优化", fallback_notes)
            self.assertIn("**nav**：压缩底栏高度", fallback_notes)

    def test_semver_ordering_for_prerelease_and_stable_baseline(self) -> None:
        tags = ["v1.0.1", "v1.0.2", "v1.0.3-beta.1", "v1.0.3-rc.1", "v1.0.3"]
        with patch.object(changelog, "_run_git", return_value="\n".join(tags)):
            self.assertEqual(changelog.find_previous_tag("v1.0.4"), "v1.0.3")
            self.assertEqual(changelog.find_previous_tag("v1.0.3"), "v1.0.2")
            self.assertEqual(changelog.find_previous_tag("v1.0.3-rc.2"), "v1.0.3-rc.1")

    def test_prepare_writes_new_section_and_clears_unreleased(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            cl_path = Path(tmp) / "CHANGELOG.md"
            cl_path.write_text(SAMPLE_CHANGELOG, encoding="utf-8")

            with (
                patch.object(changelog, "find_previous_tag", return_value="v1.0.3"),
                patch.object(
                    changelog,
                    "collect_commits",
                    return_value=["fix(sync): 修复会话刷新竞争"],
                ),
            ):
                draft = changelog.prepare_changelog_entry(
                    changelog_path=cl_path,
                    tag="1.0.4",
                    release_date="2026-12-08",
                    write=True,
                )

            self.assertIn("## [v1.0.4] - 2026-12-08", draft)
            updated = cl_path.read_text(encoding="utf-8")
            self.assertIn("## [v1.0.4] - 2026-12-08", updated)
            self.assertIn("支持长按快捷复制教室名称", updated)
            self.assertIn("**sync**：修复会话刷新竞争", updated)

            sections = changelog.parse_changelog_sections(updated)
            self.assertEqual(sections[0].normalized_key, "unreleased")
            self.assertEqual(sections[0].body, "")
            self.assertEqual(sections[1].normalized_key, "1.0.4")


if __name__ == "__main__":
    unittest.main()
