#!/usr/bin/env python3
"""Test the sanitized Crapvim Neovim configuration."""

from pathlib import Path
import unittest


REPOSITORY_ROOT = Path(__file__).resolve().parents[1]


class TestCrapvimConfig(unittest.TestCase):
    """Require loopback defaults and public-safe configuration."""

    def test_public_configuration_has_required_plugins(self) -> None:
        text = (
            REPOSITORY_ROOT / "lua" / "plugins" / "ai-local.lua"
        ).read_text(encoding="utf-8")
        self.assertIn("saghen/blink.cmp", text)
        self.assertIn("milanglacier/minuet-ai.nvim", text)
        self.assertIn("olimorris/codecompanion.nvim", text)
        self.assertIn("openai_fim_compatible", text)
        self.assertIn("merge_system_messages", text)
        self.assertIn("qwen4-swift-iq4-xs", text)

    def test_public_configuration_has_no_private_addresses(self) -> None:
        text = "\n".join(
            path.read_text(encoding="utf-8")
            for path in REPOSITORY_ROOT.rglob("*")
            if path.is_file()
            and path.suffix in {".lua", ".md", ".json"}
        )
        self.assertNotIn("/home/jeff", text)
        self.assertNotIn("192.168.", text)
        self.assertNotIn("n1ywb-1@", text)
        self.assertNotIn("github.com/n1ywb-1/crapsh", text)

    def test_public_configuration_has_async_selection_menu(self) -> None:
        text = (
            REPOSITORY_ROOT / "lua" / "plugins" / "ai-local.lua"
        ).read_text(encoding="utf-8")
        self.assertIn("CrapvimMenu", text)
        self.assertIn("vim.ui.select", text)
        self.assertIn("vim.fn.jobstart", text)
        self.assertIn("vim.fn.jobstop", text)
        self.assertIn("nvim_echo", text)
        self.assertIn("nvim_put", text)
        self.assertIn("cancelled_menu_jobs", text)
        self.assertNotIn(":wait()", text)

    def test_public_configuration_reports_memory_capture_failures(self) -> None:
        text = (
            REPOSITORY_ROOT / "lua" / "plugins" / "ai-local.lua"
        ).read_text(encoding="utf-8")
        self.assertIn("start_memory_capture", text)
        self.assertIn("Crapvim memory capture failed", text)
        self.assertIn("on_stderr", text)
        self.assertIn("on_exit", text)

    def test_vibe_editor_does_not_display_three_columns(self) -> None:
        text = (
            REPOSITORY_ROOT / "lua" / "vibe-editor.lua"
        ).read_text(encoding="utf-8")
        self.assertNotIn('vim.cmd("vsplit")', text)
        self.assertIn('vim.cmd("botright vsplit")', text)


if __name__ == "__main__":
    unittest.main()
