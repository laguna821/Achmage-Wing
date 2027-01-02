"""Check that the reviewed additions are the ones used to build the bundled tools."""
import json
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]


def added(patch, path):
    """Content of a new file in a git patch, excluding diff metadata."""
    header = f"diff --git a/{path} b/{path}\n"
    body = patch.split(header, 1)[1].split("\ndiff --git ", 1)[0]
    return "".join(line[1:] for line in body.splitlines(keepends=True)
                   if line.startswith("+") and not line.startswith("+++ "))


class Backports(unittest.TestCase):
    def test_capture_source_and_public_commands(self):
        patch = (ROOT / "patches/WinRust.patch").read_text(encoding="utf-8")
        self.assertEqual(added(patch, "plugins/topbar/src/wing_capture.rs").rstrip("\n"),
                         (ROOT / "integrations/capture.rs").read_text(encoding="utf-8").rstrip("\n"))
        smooth = (ROOT / "patches/smooth.patch").read_text(encoding="utf-8")
        self.assertIn('if record { "__recordkey" } else { "shot" }', smooth)
        options = (ROOT / "integrations/smooth-options.rs").read_text(encoding="utf-8")
        self.assertIn('"record" => { child.args(["rec", "start"]); }', options)
        self.assertIn('"stop" => { child.args(["rec", "stop"]); }', options)

    def test_package_exercises_backports(self):
        package = (ROOT / "scripts/package.py").read_text(encoding="utf-8")
        for project, names in {
            "smooth": ["wing_capture_owns_exact_enabled_chords_only"],
            "WinRust": ["periods_in_grouped_decimal_comma_numbers",
                        "closing_after_a_truncated_header_preserves_the_draft",
                        "partial_restore_keeps_drafts_from_damaged_rows",
                        "missing_manifest_or_complete_row_truncation_keeps_unlisted_drafts",
                        "only_complete_records_can_supply_a_save_path",
                        "a_kept_vertical_font_uses_its_horizontal_face",
                        "fullwidth_math_keeps_operands_and_operators"],
        }.items():
            patch = (ROOT / "patches" / (project + ".patch")).read_text(encoding="utf-8")
            for name in names:
                with self.subTest(test=name):
                    self.assertIn("fn " + name + "()", patch)
                    self.assertIn('"' + name + '"', package)
        self.assertIn('"wing_capture::tests::"', package)

    def test_keyboard_details_fit_the_setup_choice(self):
        catalog = json.loads((ROOT / "installer/features.json").read_text(encoding="utf-8"))
        for name, letter in [("shot", "S"), ("record", "R")]:
            entry = next(row for row in catalog if row["key"] == "key_" + name)
            self.assertEqual(entry["needs"], name)
            self.assertEqual(entry["detail"].split("|"), [f"Win + Shift + {letter}"] * 2)
